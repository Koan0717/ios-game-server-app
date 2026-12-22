import 'dart:async';
import 'dart:convert';
import 'dart:io';

export 'external_tunnel_client_stub.dart' show ExternalTunnelState;

import 'external_tunnel_client_stub.dart';

/// Outbound WebSocket reverse tunnel agent connecting a local game server to the
/// GameForge Go Relay (`GET /api/v1/tunnel/register`) so it is reachable over
/// 4G/5G/CGNAT or apartment Wi-Fi without router port forwarding.
class ExternalTunnelClient {
  final StreamController<ExternalTunnelState> _controller =
      StreamController<ExternalTunnelState>.broadcast();

  ExternalTunnelState _state = const ExternalTunnelState(isSupported: true);
  WebSocket? _controlSocket;
  StreamSubscription<dynamic>? _controlSub;
  Timer? _pingTimer;

  final Map<String, WebSocket> _wsBridges = {};
  final Map<String, Socket> _tcpBridges = {};
  int _localPort = 0;

  ExternalTunnelState get currentState => _state;
  Stream<ExternalTunnelState> get stateStream => _controller.stream;

  void _emit() {
    if (!_controller.isClosed) _controller.add(_state);
  }

  static Uri buildRegisterUri(String relayBaseUrl) {
    var trimmed = relayBaseUrl.trim();
    if (!trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://') &&
        !trimmed.startsWith('ws://') &&
        !trimmed.startsWith('wss://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    final uri = Uri.parse(trimmed);
    final wsScheme =
        (uri.scheme == 'https' || uri.scheme == 'wss') ? 'wss' : 'ws';
    final basePath = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    return uri.replace(
      scheme: wsScheme,
      path: '$basePath/api/v1/tunnel/register',
    );
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _controlSocket?.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _addBytes(int n) {
    _state = _state.copyWith(bytesTransferred: _state.bytesTransferred + n);
    _emit();
  }

  void _updateClientCount() {
    _state = _state.copyWith(
      connectedClients: _wsBridges.length + _tcpBridges.length,
    );
    _emit();
  }

  Future<ExternalTunnelState> connect({
    required String relayBaseUrl,
    required String serverName,
    required String protocol,
    required int localPort,
    String roomCode = '',
    bool enableTcp = false,
  }) async {
    await disconnect();
    _localPort = localPort;

    _state = ExternalTunnelState(
      isSupported: true,
      isConnecting: true,
      isConnected: false,
      relayBaseUrl: relayBaseUrl.trim(),
    );
    _emit();

    final registeredCompleter = Completer<ExternalTunnelState>();

    try {
      final wsUri = buildRegisterUri(relayBaseUrl);
      final socket = await WebSocket.connect(wsUri.toString()).timeout(
        const Duration(seconds: 10),
      );
      _controlSocket = socket;

      _controlSub = socket.listen(
        (raw) {
          final text = raw is String ? raw : utf8.decode(raw as List<int>);
          Map<String, dynamic> frame;
          try {
            final decoded = jsonDecode(text);
            if (decoded is! Map) return;
            frame = decoded.cast<String, dynamic>();
          } catch (_) {
            return;
          }

          final type = (frame['type'] as String? ?? '').toLowerCase();
          switch (type) {
            case 'registered':
              final tun = (frame['tunnel'] as Map?)?.cast<String, dynamic>() ??
                  const <String, dynamic>{};
              _state = _state.copyWith(
                isConnecting: false,
                isConnected: true,
                tunnelId: tun['tunnelId'] as String?,
                publicWsUrl: tun['publicWsUrl'] as String?,
                publicHttpUrl: tun['publicHttpUrl'] as String?,
                publicTcpAddr: tun['publicTcpAddr'] as String?,
                publicTcpPort: (tun['publicTcpPort'] as num?)?.toInt(),
                clearError: true,
              );
              _emit();
              if (!registeredCompleter.isCompleted) {
                registeredCompleter.complete(_state);
              }
              break;
            case 'error':
              final err = frame['error'] as String? ?? 'トンネル登録に失敗しました';
              _state = _state.copyWith(
                isConnecting: false,
                isConnected: false,
                error: err,
              );
              _emit();
              if (!registeredCompleter.isCompleted) {
                registeredCompleter.complete(_state);
              }
              break;
            case 'http_req':
              unawaited(_handleHttpReq(frame));
              break;
            case 'ws_open':
              unawaited(_handleWsOpen(frame));
              break;
            case 'ws_data':
              final cid = frame['clientId'] as String?;
              final data = frame['data'] as String? ?? '';
              if (cid != null) {
                final target = _wsBridges[cid];
                if (target != null) {
                  _addBytes(data.length);
                  try {
                    target.add(data);
                  } catch (_) {}
                }
              }
              break;
            case 'ws_close':
              final cid = frame['clientId'] as String?;
              if (cid != null) {
                final target = _wsBridges.remove(cid);
                _updateClientCount();
                if (target != null) unawaited(target.close());
              }
              break;
            case 'tcp_open':
              unawaited(_handleTcpOpen(frame));
              break;
            case 'tcp_data':
              final sid = frame['streamId'] as String?;
              final b64 = frame['data'] as String? ?? '';
              if (sid != null && b64.isNotEmpty) {
                final target = _tcpBridges[sid];
                if (target != null) {
                  try {
                    final bytes = base64Decode(b64);
                    _addBytes(bytes.length);
                    target.add(bytes);
                  } catch (_) {}
                }
              }
              break;
            case 'tcp_close':
              final sid = frame['streamId'] as String?;
              if (sid != null) {
                final target = _tcpBridges.remove(sid);
                _updateClientCount();
                target?.destroy();
              }
              break;
            case 'pong':
              break;
          }
        },
        onDone: () {
          if (!registeredCompleter.isCompleted) {
            _state = _state.copyWith(
              isConnecting: false,
              isConnected: false,
              error: 'リレーサーバーから切断されました',
            );
            _emit();
            registeredCompleter.complete(_state);
          } else {
            unawaited(_cleanup(markDisconnected: true));
          }
        },
        onError: (Object err) {
          if (!registeredCompleter.isCompleted) {
            _state = _state.copyWith(
              isConnecting: false,
              isConnected: false,
              error: 'リレー接続エラー: $err',
            );
            _emit();
            registeredCompleter.complete(_state);
          } else {
            _state = _state.copyWith(error: 'リレー接続エラー: $err');
            unawaited(_cleanup(markDisconnected: true));
          }
        },
      );

      _sendJson({
        'type': 'register',
        'serverName': serverName,
        'protocol': protocol,
        'localPort': localPort,
        'roomCode': roomCode,
        'enableTcp': enableTcp,
      });

      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        _sendJson({'type': 'ping'});
      });

      return await registeredCompleter.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          _state = _state.copyWith(
            isConnecting: false,
            isConnected: false,
            error: 'トンネル登録がタイムアウトしました',
          );
          _emit();
          unawaited(disconnect());
          return _state;
        },
      );
    } catch (e) {
      _state = _state.copyWith(
        isConnecting: false,
        isConnected: false,
        error: 'リレー接続に失敗しました: $e',
      );
      _emit();
      await _cleanup(markDisconnected: false);
      return _state;
    }
  }

  Future<void> _handleHttpReq(Map<String, dynamic> frame) async {
    final reqId = frame['reqId'] as String?;
    final path = frame['path'] as String? ?? '/info';
    if (reqId == null) return;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final cleanPath = path.startsWith('/') ? path : '/$path';
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:$_localPort$cleanPath'),
      );
      final res = await req.close().timeout(const Duration(seconds: 4));
      final body = await utf8.decodeStream(res);
      _addBytes(body.length);
      _sendJson({
        'type': 'http_res',
        'reqId': reqId,
        'status': res.statusCode,
        'contentType':
            res.headers.contentType?.toString() ?? 'application/json',
        'body': body,
      });
    } catch (e) {
      _sendJson({
        'type': 'http_res',
        'reqId': reqId,
        'status': 502,
        'contentType': 'application/json',
        'body': jsonEncode({'error': 'local server unreachable: $e'}),
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handleWsOpen(Map<String, dynamic> frame) async {
    final clientId = frame['clientId'] as String?;
    final player = frame['player'] as String? ?? 'Guest';
    if (clientId == null) return;

    try {
      final encodedPlayer = Uri.encodeQueryComponent(player);
      final localWs = await WebSocket.connect(
        'ws://127.0.0.1:$_localPort/ws?player=$encodedPlayer',
      ).timeout(const Duration(seconds: 5));
      _wsBridges[clientId] = localWs;
      _updateClientCount();

      localWs.listen(
        (raw) {
          final text = raw is String ? raw : utf8.decode(raw as List<int>);
          _addBytes(text.length);
          _sendJson({
            'type': 'ws_data',
            'clientId': clientId,
            'data': text,
          });
        },
        onDone: () {
          _wsBridges.remove(clientId);
          _updateClientCount();
          _sendJson({'type': 'ws_close', 'clientId': clientId});
        },
        onError: (_) {
          _wsBridges.remove(clientId);
          _updateClientCount();
          _sendJson({'type': 'ws_close', 'clientId': clientId});
        },
      );
    } catch (_) {
      _sendJson({'type': 'ws_close', 'clientId': clientId});
    }
  }

  Future<void> _handleTcpOpen(Map<String, dynamic> frame) async {
    final streamId = frame['streamId'] as String?;
    if (streamId == null) return;

    try {
      final localSock = await Socket.connect(
        '127.0.0.1',
        _localPort,
        timeout: const Duration(seconds: 5),
      );
      _tcpBridges[streamId] = localSock;
      _updateClientCount();

      localSock.listen(
        (bytes) {
          _addBytes(bytes.length);
          _sendJson({
            'type': 'tcp_data',
            'streamId': streamId,
            'data': base64Encode(bytes),
          });
        },
        onDone: () {
          _tcpBridges.remove(streamId);
          _updateClientCount();
          _sendJson({'type': 'tcp_close', 'streamId': streamId});
        },
        onError: (_) {
          _tcpBridges.remove(streamId);
          _updateClientCount();
          _sendJson({'type': 'tcp_close', 'streamId': streamId});
        },
      );
    } catch (_) {
      _sendJson({'type': 'tcp_close', 'streamId': streamId});
    }
  }

  Future<void> _cleanup({required bool markDisconnected}) async {
    _pingTimer?.cancel();
    _pingTimer = null;

    await _controlSub?.cancel();
    _controlSub = null;

    final wsList = _wsBridges.values.toList();
    _wsBridges.clear();
    for (final ws in wsList) {
      try {
        await ws.close();
      } catch (_) {}
    }

    final tcpList = _tcpBridges.values.toList();
    _tcpBridges.clear();
    for (final sock in tcpList) {
      sock.destroy();
    }

    final ctrl = _controlSocket;
    _controlSocket = null;
    if (ctrl != null) {
      try {
        await ctrl.close();
      } catch (_) {}
    }

    if (markDisconnected) {
      _state = _state.copyWith(
        isConnecting: false,
        isConnected: false,
        connectedClients: 0,
      );
      _emit();
    }
  }

  Future<void> disconnect() async {
    await _cleanup(markDisconnected: true);
  }

  void dispose() {
    unawaited(_cleanup(markDisconnected: false));
    _controller.close();
  }
}
