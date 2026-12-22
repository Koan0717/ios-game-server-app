import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/models.dart';

/// Real WebSocket client connected via loopback (`127.0.0.1`) for self-testing.
class LanLoopbackPlayer {
  LanLoopbackPlayer._(this._socket) {
    _sub = _socket.listen(
      (raw) {
        if (_messagesController.isClosed) return;
        try {
          final text = raw is String ? raw : utf8.decode(raw as List<int>);
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            _messagesController.add(decoded.cast<String, dynamic>());
          }
        } catch (_) {}
      },
      onDone: () {
        if (!_messagesController.isClosed) {
          _messagesController.close();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_messagesController.isClosed) {
          _messagesController.addError(error, stackTrace);
        }
      },
    );
  }

  final WebSocket _socket;
  final StreamController<Map<String, dynamic>> _messagesController =
      StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription<dynamic>? _sub;

  Stream<Map<String, dynamic>> get messages => _messagesController.stream;

  Future<void> sendChat(String text) async {
    _socket.add(jsonEncode({'type': 'chat', 'text': text}));
  }

  Future<void> toggleReady({bool? isReady}) async {
    _socket.add(
      jsonEncode({
        'type': 'ready',
        'isReady': ?isReady,
      }),
    );
  }

  Future<void> startGame() async {
    _socket.add(jsonEncode({'type': 'start'}));
  }

  Future<void> resetGame() async {
    _socket.add(jsonEncode({'type': 'reset'}));
  }

  Future<void> close() async {
    await _sub?.cancel();
    try {
      await _socket.close();
    } catch (_) {}
    if (!_messagesController.isClosed) {
      await _messagesController.close();
    }
  }
}

/// Real on-device HTTP + WebSocket LAN Room Server for IO platforms (iOS/Android/Desktop).
class LocalLanServer {
  final StreamController<LanRoomState> _stateController =
      StreamController<LanRoomState>.broadcast();
  final Map<String, WebSocket> _clients = {};
  final Random _random = Random();

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _requestSub;
  int _seq = 0;
  bool _whitelistEnabled = false;
  final Set<String> _whitelist = <String>{};

  LanRoomState _state = const LanRoomState(
    isSupported: true,
    isRunning: false,
    state: 'idle',
  );

  bool get isSupported => true;

  bool get isRunning => _server != null && _state.isRunning;

  LanRoomState get currentState => _state;

  Stream<LanRoomState> get stateStream => _stateController.stream;

  bool get whitelistEnabled => _whitelistEnabled;

  List<String> get whitelist => List.unmodifiable(_whitelist.toList()..sort());

  String _nextId(String prefix) {
    _seq += 1;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_seq';
  }

  String _generateRoomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(
      6,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
  }

  Future<String> _detectLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      final candidates = <String>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
            candidates.add(addr.address);
          }
        }
      }
      for (final ip in candidates) {
        if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
          return ip;
        }
      }
      for (final ip in candidates) {
        if (ip.startsWith('172.')) {
          final parts = ip.split('.');
          final second = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
          if (second >= 16 && second <= 31) {
            return ip;
          }
        }
      }
      if (candidates.isNotEmpty) {
        return candidates.first;
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  void _emitState() {
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }
  }

  Map<String, dynamic> _roomInfoPayload() => {
    'roomCode': _state.roomCode,
    'serverName': _state.serverName,
    'hostAddress': _state.hostAddress,
    'localIp': _state.localIp,
    'port': _state.port,
    'wsUrl': _state.wsUrl,
    'infoUrl': _state.infoUrl,
    'state': _state.state,
    'players': _state.players.map((e) => e.toJson()).toList(),
    'messages': _state.messages.map((e) => e.toJson()).toList(),
  };

  void _broadcast(Map<String, dynamic> frame) {
    final encoded = jsonEncode(frame);
    final dead = <String>[];
    for (final entry in _clients.entries) {
      try {
        entry.value.add(encoded);
      } catch (_) {
        dead.add(entry.key);
      }
    }
    for (final id in dead) {
      _clients.remove(id);
    }
  }

  void _broadcastState() {
    _emitState();
    _broadcast({'type': 'state', ..._roomInfoPayload()});
  }

  void _appendMessage({
    required String sender,
    required String text,
    required String type,
  }) {
    final message = RoomMessage(
      id: _nextId('msg'),
      sender: sender,
      text: text,
      timestamp: DateTime.now().toUtc(),
      type: type,
    );
    final nextMessages = [..._state.messages, message];
    if (nextMessages.length > 200) {
      nextMessages.removeRange(0, nextMessages.length - 200);
    }
    _state = _state.copyWith(messages: nextMessages);
    _emitState();
    _broadcast({'type': 'message', 'message': message.toJson()});
  }

  Future<LanRoomState> start({
    required String serverName,
    String hostName = 'Host',
    int port = 0,
  }) async {
    await stop();

    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      _server = server;
      final localIp = await _detectLocalIpv4();
      final actualPort = server.port;
      final roomCode = _generateRoomCode();
      final hostAddress = '$localIp:$actualPort';
      final wsUrl = 'ws://$hostAddress/ws';
      final infoUrl = 'http://$hostAddress/info';

      final hostPlayer = RoomPlayer(
        id: 'host',
        name: hostName.trim().isEmpty ? 'Host' : hostName.trim(),
        isHost: true,
        isReady: true,
        joinedAt: DateTime.now().toUtc(),
      );

      final initMsg = RoomMessage(
        id: _nextId('msg'),
        sender: 'system',
        text: 'LANルーム「$serverName」(コード: $roomCode) を開設しました。',
        timestamp: DateTime.now().toUtc(),
        type: 'system',
      );

      _state = LanRoomState(
        isSupported: true,
        isRunning: true,
        roomCode: roomCode,
        serverName: serverName,
        hostAddress: hostAddress,
        localIp: localIp,
        port: actualPort,
        wsUrl: wsUrl,
        infoUrl: infoUrl,
        state: 'waiting',
        players: [hostPlayer],
        messages: [initMsg],
      );

      _requestSub = server.listen(_handleRequest);
      _emitState();
      return _state;
    } catch (e) {
      _state = LanRoomState(
        isSupported: true,
        isRunning: false,
        serverName: serverName,
        state: 'error',
        error: 'LANルームサーバー起動失敗: $e',
      );
      _emitState();
      rethrow;
    }
  }

  void _addCorsHeaders(HttpResponse response) {
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Access-Control-Allow-Methods', 'GET, OPTIONS');
    response.headers.set('Access-Control-Allow-Headers', 'Content-Type');
  }

  Future<void> _handleRequest(HttpRequest request) async {
    _addCorsHeaders(request.response);
    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
      return;
    }

    final path = request.uri.path;
    if (path == '/info') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(_roomInfoPayload()));
      await request.response.close();
      return;
    }

    if (path == '/health') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'status': 'ok', 'roomCode': _state.roomCode}));
      await request.response.close();
      return;
    }

    if (path == '/ws') {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('WebSocket upgrade required');
        await request.response.close();
        return;
      }
      final rawPlayerName = request.uri.queryParameters['player']?.trim() ?? '';
      final playerName = rawPlayerName.isEmpty
          ? 'Player${_state.players.length + 1}'
          : rawPlayerName;
      if (_whitelistEnabled && !_whitelist.contains(playerName)) {
        request.response.statusCode = HttpStatus.forbidden;
        request.response.write('Player "$playerName" is not whitelisted');
        await request.response.close();
        _appendMessage(
          sender: 'system',
          text: '$playerName の参加を拒否しました（ホワイトリスト未登録）',
          type: 'system',
        );
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      _attachClient(socket, playerName);
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    request.response.write('Not Found');
    await request.response.close();
  }

  void _attachClient(WebSocket socket, String playerName) {
    final playerId = _nextId('p');
    final player = RoomPlayer(
      id: playerId,
      name: playerName,
      isHost: false,
      isReady: false,
      joinedAt: DateTime.now().toUtc(),
    );

    _clients[playerId] = socket;
    _state = _state.copyWith(players: [..._state.players, player]);

    socket.add(
      jsonEncode({
        'type': 'welcome',
        'playerId': playerId,
        ..._roomInfoPayload(),
      }),
    );

    _appendMessage(
      sender: 'system',
      text: '$playerName がルームに参加しました。',
      type: 'system',
    );
    _broadcastState();

    socket.listen(
      (raw) {
        try {
          final text = raw is String ? raw : utf8.decode(raw as List<int>);
          final decoded = jsonDecode(text);
          if (decoded is! Map) return;
          final msg = decoded.cast<String, dynamic>();
          final type = msg['type']?.toString() ?? '';

          switch (type) {
            case 'chat':
              final chatText = msg['text']?.toString().trim() ?? '';
              if (chatText.isNotEmpty) {
                _appendMessage(sender: playerName, text: chatText, type: 'chat');
              }
              break;
            case 'ready':
              final explicit = msg['isReady'];
              _setPlayerReady(
                playerId,
                explicit is bool ? explicit : null,
              );
              break;
            case 'start':
              startGame();
              break;
            case 'reset':
              resetGame();
              break;
            case 'ping':
              socket.add(
                jsonEncode({
                  'type': 'pong',
                  'timestamp': DateTime.now().toUtc().toIso8601String(),
                }),
              );
              break;
          }
        } catch (_) {}
      },
      onDone: () => _detachClient(playerId, playerName),
      onError: (_) => _detachClient(playerId, playerName),
    );
  }

  void _detachClient(String playerId, String playerName) {
    if (_clients.remove(playerId) == null) return;
    final remaining = _state.players.where((p) => p.id != playerId).toList();
    _state = _state.copyWith(players: remaining);
    if (_state.isRunning) {
      _appendMessage(
        sender: 'system',
        text: '$playerName が退出しました。',
        type: 'system',
      );
      _broadcastState();
    }
  }

  void _setPlayerReady(String playerId, bool? explicitReady) {
    final updated = _state.players.map((p) {
      if (p.id != playerId) return p;
      return p.copyWith(isReady: explicitReady ?? !p.isReady);
    }).toList();
    _state = _state.copyWith(players: updated);
    _broadcastState();
  }

  Future<void> sendChat(String sender, String text) async {
    if (!isRunning || text.trim().isEmpty) return;
    _appendMessage(sender: sender, text: text.trim(), type: 'chat');
  }

  Future<void> toggleReady(String playerId) async {
    if (!isRunning) return;
    _setPlayerReady(playerId, null);
  }

  Future<void> startGame() async {
    if (!isRunning) return;
    _state = _state.copyWith(state: 'in_game');
    _appendMessage(
      sender: 'event',
      text: 'ゲーム開始！全員の画面に開始イベントを送信しました。',
      type: 'event',
    );
    _broadcast({'type': 'event', 'event': 'start', 'state': 'in_game'});
    _broadcastState();
  }

  Future<void> resetGame() async {
    if (!isRunning) return;
    final resetPlayers = _state.players
        .map((p) => p.copyWith(isReady: p.isHost))
        .toList();
    _state = _state.copyWith(state: 'waiting', players: resetPlayers);
    _appendMessage(
      sender: 'event',
      text: 'ロビーを待機状態にリセットしました。',
      type: 'event',
    );
    _broadcast({'type': 'event', 'event': 'reset', 'state': 'waiting'});
    _broadcastState();
  }

  void setWhitelistEnabled(bool enabled) {
    _whitelistEnabled = enabled;
    if (isRunning) {
      _appendMessage(
        sender: 'system',
        text: 'ホワイトリストを${enabled ? '有効' : '無効'}にしました。',
        type: 'system',
      );
    }
  }

  void addWhitelist(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _whitelist.add(trimmed);
  }

  void removeWhitelist(String name) {
    _whitelist.remove(name.trim());
  }

  void renameRoom(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _state = _state.copyWith(serverName: trimmed);
    if (isRunning) {
      _broadcastState();
    } else {
      _emitState();
    }
  }

  Future<bool> kickPlayer(String name) async {
    final targetName = name.trim().toLowerCase();
    final match = _state.players
        .where((p) => !p.isHost && p.name.toLowerCase() == targetName)
        .toList();
    if (match.isEmpty) return false;
    final player = match.first;
    final sock = _clients.remove(player.id);
    final remaining = _state.players.where((p) => p.id != player.id).toList();
    _state = _state.copyWith(players: remaining);
    if (sock != null) {
      try {
        await sock.close(WebSocketStatus.normalClosure, 'Kicked by host');
      } catch (_) {}
    }
    _appendMessage(
      sender: 'system',
      text: '${player.name} をキックしました。',
      type: 'system',
    );
    _broadcastState();
    return true;
  }

  /// Opens a real loopback WebSocket client to `ws://127.0.0.1:<port>/ws?player=<name>`.
  Future<LanLoopbackPlayer> connectLoopbackTestPlayer(String name) async {
    final server = _server;
    if (server == null) {
      throw StateError('LANルームサーバーが起動していません。');
    }
    final uri = Uri(
      scheme: 'ws',
      host: '127.0.0.1',
      port: server.port,
      path: '/ws',
      queryParameters: {'player': name},
    );
    final socket = await WebSocket.connect(uri.toString());
    return LanLoopbackPlayer._(socket);
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await _requestSub?.cancel();
    _requestSub = null;

    for (final socket in _clients.values.toList()) {
      try {
        await socket.close();
      } catch (_) {}
    }
    _clients.clear();

    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }

    _state = const LanRoomState(
      isSupported: true,
      isRunning: false,
      state: 'idle',
    );
    _emitState();
  }

  Future<void> dispose() async {
    await stop();
    await _stateController.close();
  }
}
