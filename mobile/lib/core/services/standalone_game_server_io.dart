import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

export 'standalone_game_server_stub.dart'
    show StandaloneEngineType, StandaloneServerState;

import 'standalone_game_server_stub.dart';

/// Shared helper to detect the device's preferred LAN IPv4 address.
Future<String> detectDeviceIpv4() async {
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
      if (ip.startsWith('192.168.') || ip.startsWith('10.')) return ip;
    }
    for (final ip in candidates) {
      if (ip.startsWith('172.')) {
        final parts = ip.split('.');
        final second = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
        if (second >= 16 && second <= 31) return ip;
      }
    }
    if (candidates.isNotEmpty) return candidates.first;
  } catch (_) {}
  return '127.0.0.1';
}

/// Real Minecraft Java Server List Ping (SLP) TCP responder (protocol 769 / 1.21.4).
class MinecraftJavaMiniServer {
  MinecraftJavaMiniServer({
    required this.motd,
    required this.maxPlayers,
    this.mcVersion = '1.21.4',
    this.modLoader = 'VANILLA',
    this.javaVersion = '21',
    this.onLog,
    this.onStatsChanged,
  });

  String motd;
  int maxPlayers;
  String mcVersion;
  String modLoader;
  String javaVersion;
  final void Function(String line)? onLog;
  final void Function(int pingCount, int activeConnections)? onStatsChanged;

  ServerSocket? _socket;
  int _pingCount = 0;
  int _activeConnections = 0;

  int get port => _socket?.port ?? 0;
  bool get isRunning => _socket != null;

  void updateMotd(String value) {
    motd = value;
    onLog?.call('[MC-Java] MOTD を更新しました: $value');
  }

  void updateMaxPlayers(int value) {
    maxPlayers = value.clamp(1, 500);
    onLog?.call('[MC-Java] 最大プレイヤー数を更新しました: $maxPlayers');
  }

  static Uint8List encodeVarInt(int value) {
    final out = BytesBuilder(copy: false);
    var v = value & 0xFFFFFFFF;
    while (true) {
      if ((v & ~0x7F) == 0) {
        out.addByte(v);
        break;
      }
      out.addByte((v & 0x7F) | 0x80);
      v = (v >>> 7);
    }
    return out.toBytes();
  }

  static (int value, int nextOffset)? decodeVarInt(
    Uint8List bytes,
    int offset,
  ) {
    var result = 0;
    var numRead = 0;
    while (offset + numRead < bytes.length) {
      final read = bytes[offset + numRead];
      final val = read & 0x7F;
      result |= (val << (7 * numRead));
      numRead += 1;
      if (numRead > 5) return null;
      if ((read & 0x80) == 0) {
        return (result, offset + numRead);
      }
    }
    return null;
  }

  static Uint8List buildPacket(int packetId, Uint8List payload) {
    final idBytes = encodeVarInt(packetId);
    final bodyLen = idBytes.length + payload.length;
    final out = BytesBuilder(copy: false)
      ..add(encodeVarInt(bodyLen))
      ..add(idBytes)
      ..add(payload);
    return out.toBytes();
  }

  static Uint8List buildString(String text) {
    final utf8Bytes = utf8.encode(text);
    final out = BytesBuilder(copy: false)
      ..add(encodeVarInt(utf8Bytes.length))
      ..add(utf8Bytes);
    return out.toBytes();
  }

  static Uint8List buildHandshakePacket({
    required int protocolVersion,
    required String host,
    required int port,
    required int nextState,
  }) {
    final payload = BytesBuilder(copy: false)
      ..add(encodeVarInt(protocolVersion))
      ..add(buildString(host))
      ..addByte((port >> 8) & 0xFF)
      ..addByte(port & 0xFF)
      ..add(encodeVarInt(nextState));
    return buildPacket(0x00, payload.toBytes());
  }

  Future<void> start({int port = 25565}) async {
    await stop();
    _socket = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    _socket!.listen(
      _handleClient,
      onError: (Object e) => onLog?.call('[ERR] TCP socket error: $e'),
    );
    onLog?.call('[MC-Java] TCP リッスン開始 (ポート ${_socket!.port})');
  }

  void _handleClient(Socket client) {
    _activeConnections += 1;
    onStatsChanged?.call(_pingCount, _activeConnections);
    final buffer = <int>[];
    var state = 0; // 0 = handshake, 1 = status, 2 = login
    var closed = false;

    void finish() {
      if (closed) return;
      closed = true;
      _activeConnections = max(0, _activeConnections - 1);
      onStatsChanged?.call(_pingCount, _activeConnections);
      client.destroy();
    }

    final remote = '${client.remoteAddress.address}:${client.remotePort}';
    client.listen(
      (chunk) {
        buffer.addAll(chunk);
        while (true) {
          final bytes = Uint8List.fromList(buffer);
          final lenRes = decodeVarInt(bytes, 0);
          if (lenRes == null) return;
          final (packetLen, headerEnd) = lenRes;
          if (packetLen < 0 || packetLen > 65536) {
            finish();
            return;
          }
          if (bytes.length < headerEnd + packetLen) return;
          final packetBytes = bytes.sublist(headerEnd, headerEnd + packetLen);
          buffer.removeRange(0, headerEnd + packetLen);

          final idRes = decodeVarInt(packetBytes, 0);
          if (idRes == null) {
            finish();
            return;
          }
          final (packetId, payloadStart) = idRes;

          if (state == 0 && packetId == 0x00) {
            // Handshake packet
            final protoRes = decodeVarInt(packetBytes, payloadStart);
            if (protoRes == null) {
              finish();
              return;
            }
            final (_, afterProto) = protoRes;
            final addrLenRes = decodeVarInt(packetBytes, afterProto);
            if (addrLenRes == null) {
              finish();
              return;
            }
            final (addrLen, afterAddrLen) = addrLenRes;
            final afterAddr = afterAddrLen + addrLen + 2; // +2 bytes port
            if (afterAddr >= packetBytes.length) {
              finish();
              return;
            }
            final nextStateRes = decodeVarInt(packetBytes, afterAddr);
            if (nextStateRes == null) {
              finish();
              return;
            }
            state = nextStateRes.$1;
            if (state == 2) {
              // Clean login disconnect message explaining mini-server mode
              final reason = jsonEncode({
                'text':
                    'GameForge Android 端末サーバーはステータス応答モードで稼働中です。\n本格的なワールドプレイは Termux (PaperMC) または PC/VPS バックエンドを利用してください。',
              });
              client.add(buildPacket(0x00, buildString(reason)));
              onLog?.call('[MC-Java] ログイン試行を受信 ($remote) -> 案内メッセージ返却');
              client.flush().whenComplete(finish);
              return;
            }
          } else if (state == 1 && packetId == 0x00) {
            // Status Request -> Status Response JSON
            _pingCount += 1;
            onStatsChanged?.call(_pingCount, _activeConnections);
            final versionLabel = modLoader.toUpperCase() == 'VANILLA'
                ? '$mcVersion (GameForge)'
                : '$mcVersion $modLoader • Java $javaVersion';
            final statusJson = jsonEncode({
              'version': {'name': versionLabel, 'protocol': 769},
              'players': {
                'max': maxPlayers,
                'online': 0,
                'sample': const [],
              },
              'description': {'text': motd},
            });
            client.add(buildPacket(0x00, buildString(statusJson)));
            onLog?.call('[MC-Java] SLP Status 応答 (#$_pingCount) <- $remote');
          } else if (state == 1 && packetId == 0x01) {
            // Ping -> Pong (echo 8-byte payload)
            final payload = packetBytes.sublist(payloadStart);
            client.add(buildPacket(0x01, payload));
            client.flush().whenComplete(finish);
            return;
          }
        }
      },
      onDone: finish,
      onError: (_) => finish(),
    );
  }

  Future<void> stop() async {
    final s = _socket;
    _socket = null;
    if (s != null) {
      await s.close();
      onLog?.call('[MC-Java] TCP サーバーを停止しました');
    }
  }
}

/// Real Minecraft Bedrock RakNet UDP discovery responder (Unconnected Ping -> Pong 0x1C).
class MinecraftBedrockMiniServer {
  MinecraftBedrockMiniServer({
    required this.motd,
    required this.maxPlayers,
    this.onLog,
    this.onStatsChanged,
  });

  static const List<int> rakNetMagic = [
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
  ];

  String motd;
  int maxPlayers;
  final void Function(String line)? onLog;
  final void Function(int pingCount)? onStatsChanged;

  RawDatagramSocket? _socket;
  int _pingCount = 0;
  final int _serverGuid = 0x13579BDF2468ACE;

  int get port => _socket?.port ?? 0;
  bool get isRunning => _socket != null;

  void updateMotd(String value) {
    motd = value;
    onLog?.call('[MC-Bedrock] MOTD を更新しました: $value');
  }

  void updateMaxPlayers(int value) {
    maxPlayers = value.clamp(1, 500);
    onLog?.call('[MC-Bedrock] 最大プレイヤー数を更新しました: $maxPlayers');
  }

  static Uint8List buildUnconnectedPing(int timestampMs) {
    final bd = ByteData(33);
    bd.setUint8(0, 0x01); // ID_UNCONNECTED_PING
    bd.setInt64(1, timestampMs);
    for (var i = 0; i < rakNetMagic.length; i++) {
      bd.setUint8(9 + i, rakNetMagic[i]);
    }
    bd.setInt64(25, 0x0102030405060708); // client GUID
    return bd.buffer.asUint8List();
  }

  Uint8List _buildUnconnectedPong(Uint8List pingTimeBytes) {
    final cleanMotd = motd.replaceAll(';', ' ');
    final idString =
        'MCPE;$cleanMotd;748;1.21.50;0;$maxPlayers;$_serverGuid;GameForge Android;Survival;1;$port;$port;';
    final strBytes = utf8.encode(idString);
    final totalLen = 1 + 8 + 8 + 16 + 2 + strBytes.length;
    final bd = ByteData(totalLen);
    var offset = 0;
    bd.setUint8(offset++, 0x1C); // ID_UNCONNECTED_PONG
    for (var i = 0; i < 8; i++) {
      bd.setUint8(offset++, i < pingTimeBytes.length ? pingTimeBytes[i] : 0);
    }
    bd.setInt64(offset, _serverGuid);
    offset += 8;
    for (var i = 0; i < rakNetMagic.length; i++) {
      bd.setUint8(offset++, rakNetMagic[i]);
    }
    bd.setUint16(offset, strBytes.length);
    offset += 2;
    for (final b in strBytes) {
      bd.setUint8(offset++, b);
    }
    return bd.buffer.asUint8List();
  }

  Future<void> start({int port = 19132}) async {
    await stop();
    _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port);
    _socket!.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = _socket?.receive();
      if (dg == null || dg.data.length < 25) return;
      final pktId = dg.data[0];
      if (pktId == 0x01 || pktId == 0x02) {
        final pingTime = dg.data.sublist(1, 9);
        final pong = _buildUnconnectedPong(pingTime);
        _socket?.send(pong, dg.address, dg.port);
        _pingCount += 1;
        onStatsChanged?.call(_pingCount);
        onLog?.call(
          '[MC-Bedrock] RakNet Pong (#$_pingCount) -> ${dg.address.address}:${dg.port}',
        );
      }
    });
    onLog?.call('[MC-Bedrock] UDP リッスン開始 (ポート ${_socket!.port})');
  }

  Future<void> stop() async {
    final s = _socket;
    _socket = null;
    if (s != null) {
      s.close();
      onLog?.call('[MC-Bedrock] UDP サーバーを停止しました');
    }
  }
}

/// Manages real on-device standalone Minecraft Java / Bedrock server responders.
class StandaloneGameServer {
  final StreamController<StandaloneServerState> _controller =
      StreamController<StandaloneServerState>.broadcast();

  MinecraftJavaMiniServer? _javaServer;
  MinecraftBedrockMiniServer? _bedrockServer;

  StandaloneServerState _state = const StandaloneServerState(
    isSupported: true,
    isRunning: false,
  );

  bool get isSupported => true;
  StandaloneServerState get currentState => _state;
  Stream<StandaloneServerState> get stateStream => _controller.stream;

  void _emit() {
    if (!_controller.isClosed) _controller.add(_state);
  }

  void _appendLog(String line) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final next = [..._state.logs, '[$ts] $line'];
    if (next.length > 120) {
      next.removeRange(0, next.length - 120);
    }
    _state = _state.copyWith(logs: next);
    _emit();
  }

  Future<StandaloneServerState> start({
    required StandaloneEngineType engineType,
    required String serverName,
    required String motd,
    required int port,
    int maxPlayers = 10,
    String mcVersion = '1.21.4',
    String modLoader = 'VANILLA',
    String javaVersion = '21',
  }) async {
    await stop();
    if (engineType == StandaloneEngineType.lanRoom) {
      _state = _state.copyWith(
        engineType: engineType,
        isRunning: false,
        clearError: true,
      );
      _emit();
      return _state;
    }

    try {
      final ip = await detectDeviceIpv4();
      final isJava = engineType == StandaloneEngineType.minecraftJava;
      final protocol = isJava ? 'tcp' : 'udp';
      _state = StandaloneServerState(
        isSupported: true,
        isRunning: true,
        engineType: engineType,
        serverName: serverName,
        motd: motd,
        localIp: ip,
        port: port,
        protocol: protocol,
        maxPlayers: maxPlayers,
        mcVersion: mcVersion,
        modLoader: modLoader,
        javaVersion: javaVersion,
        pingCount: 0,
        activeConnections: 0,
        logs: const [],
      );
      _emit();

      if (isJava) {
        final server = MinecraftJavaMiniServer(
          motd: motd,
          maxPlayers: maxPlayers,
          mcVersion: mcVersion,
          modLoader: modLoader,
          javaVersion: javaVersion,
          onLog: _appendLog,
          onStatsChanged: (pings, conns) {
            _state = _state.copyWith(
              pingCount: pings,
              activeConnections: conns,
            );
            _emit();
          },
        );
        await server.start(port: port);
        _javaServer = server;
        _state = _state.copyWith(port: server.port);
      } else {
        final server = MinecraftBedrockMiniServer(
          motd: motd,
          maxPlayers: maxPlayers,
          onLog: _appendLog,
          onStatsChanged: (pings) {
            _state = _state.copyWith(pingCount: pings);
            _emit();
          },
        );
        await server.start(port: port);
        _bedrockServer = server;
        _state = _state.copyWith(port: server.port);
      }

      _appendLog('接続先: ${_state.localIp}:${_state.port} (${protocol.toUpperCase()})');
      return _state;
    } catch (e) {
      _state = _state.copyWith(
        isRunning: false,
        error: '起動失敗: $e',
      );
      _appendLog('[ERR] 起動失敗: $e');
      return _state;
    }
  }

  Future<void> stop() async {
    final j = _javaServer;
    _javaServer = null;
    if (j != null) await j.stop();

    final b = _bedrockServer;
    _bedrockServer = null;
    if (b != null) await b.stop();

    if (_state.isRunning) {
      _state = _state.copyWith(
        isRunning: false,
        activeConnections: 0,
        clearError: true,
      );
      _emit();
    }
  }

  void updateMotd(String motd) {
    _javaServer?.updateMotd(motd);
    _bedrockServer?.updateMotd(motd);
    _state = _state.copyWith(motd: motd);
    _emit();
  }

  void updateMaxPlayers(int maxPlayers) {
    final clamped = maxPlayers.clamp(1, 500);
    _javaServer?.updateMaxPlayers(clamped);
    _bedrockServer?.updateMaxPlayers(clamped);
    _state = _state.copyWith(maxPlayers: clamped);
    _emit();
  }

  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}
