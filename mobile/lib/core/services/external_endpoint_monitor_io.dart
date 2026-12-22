import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

export 'external_endpoint_monitor_stub.dart'
    show
        ExternalEndpoint,
        ExternalEndpointStatus,
        ExternalProviderType;

import 'external_endpoint_monitor_stub.dart';
import 'standalone_game_server_io.dart';

/// IO implementation of [ExternalEndpointMonitor] supporting live Tailscale
/// VPN detection and real TCP/SLP/UDP-RakNet/HTTP probes.
class ExternalEndpointMonitor {
  /// Scans network interfaces for an active Tailscale IPv4 (`100.64.0.0/10`).
  Future<String?> detectTailscaleIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        final nameLower = iface.name.toLowerCase();
        for (final addr in iface.addresses) {
          final ip = addr.address;
          final parts = ip.split('.');
          if (parts.length == 4) {
            final a = int.tryParse(parts[0]) ?? 0;
            final b = int.tryParse(parts[1]) ?? 0;
            if (a == 100 && b >= 64 && b <= 127) {
              return ip;
            }
          }
          if (nameLower.contains('tailscale') && !addr.isLoopback) {
            return ip;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  String _offlineHint(ExternalProviderType provider) {
    switch (provider) {
      case ExternalProviderType.playit:
        return '接続できませんでした。playit エージェントの稼働と転送先ローカルポートを確認してください';
      case ExternalProviderType.tailscale:
        return '接続できませんでした。端末と相手の両方で Tailscale VPN が ON か確認してください';
      case ExternalProviderType.cloudflare:
        return '接続できませんでした。cloudflared トンネルの状態と公開 URL を確認してください';
      case ExternalProviderType.custom:
        return '接続できませんでした。ホスト名・ポート・ファイアウォール設定を確認してください';
    }
  }

  Future<ExternalEndpoint> probe(ExternalEndpoint ep) async {
    final now = DateTime.now().toUtc();
    final proto = ep.protocol.toLowerCase();
    final parsed = ep.parseHostPort();

    if (parsed.host.isEmpty) {
      return ep.copyWith(
        status: ExternalEndpointStatus.offline,
        clearLatency: true,
        clearDetail: true,
        error: 'アドレスが正しくありません',
        lastCheckedAt: now,
      );
    }

    if (proto == 'http' || proto == 'ws') {
      return _probeHttp(ep, parsed.host, parsed.port, parsed.scheme, now);
    }
    if (proto == 'mc-bedrock' || proto == 'udp') {
      return _probeBedrockUdp(ep, parsed.host, parsed.port, now);
    }
    if (proto == 'mc-java') {
      return _probeMinecraftJava(ep, parsed.host, parsed.port, now);
    }
    return _probeTcp(ep, parsed.host, parsed.port, now);
  }

  Future<ExternalEndpoint> _probeTcp(
    ExternalEndpoint ep,
    String host,
    int port,
    DateTime now,
  ) async {
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 4),
      );
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.online,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'TCP $port 応答あり',
        clearError: true,
        lastCheckedAt: now,
      );
    } catch (_) {
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.offline,
        clearLatency: true,
        clearDetail: true,
        error: _offlineHint(ep.provider),
        lastCheckedAt: now,
      );
    } finally {
      socket?.destroy();
    }
  }

  Future<ExternalEndpoint> _probeMinecraftJava(
    ExternalEndpoint ep,
    String host,
    int port,
    DateTime now,
  ) async {
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 4),
      );
      final tcpRtt = sw.elapsedMilliseconds;

      // Attempt real Minecraft Java SLP Status handshake
      final completer = Completer<String?>();
      final buf = <int>[];
      final timer = Timer(const Duration(seconds: 3), () {
        if (!completer.isCompleted) completer.complete(null);
      });

      socket.listen(
        (chunk) {
          buf.addAll(chunk);
          final text = utf8.decode(buf, allowMalformed: true);
          final jsonStart = text.indexOf('{');
          if (jsonStart >= 0 && text.contains('}')) {
            final maybeJson = text.substring(jsonStart);
            try {
              final decoded = _tryDecodeFirstJson(maybeJson);
              if (decoded != null) {
                timer.cancel();
                final ver = (decoded['version'] as Map?)?['name'] as String?;
                final desc = decoded['description'];
                final motd = desc is Map
                    ? (desc['text'] as String?)
                    : (desc is String ? desc : null);
                final parts = <String>[
                  if (ver != null && ver.isNotEmpty) ver,
                  if (motd != null && motd.isNotEmpty)
                    motd.replaceAll(RegExp(r'§.'), ''),
                ];
                if (!completer.isCompleted) {
                  completer.complete(parts.isEmpty ? null : parts.join(' • '));
                }
              }
            } catch (_) {}
          }
        },
        onError: (_) {
          timer.cancel();
          if (!completer.isCompleted) completer.complete(null);
        },
        onDone: () {
          timer.cancel();
          if (!completer.isCompleted) completer.complete(null);
        },
      );

      socket.add(
        MinecraftJavaMiniServer.buildHandshakePacket(
          protocolVersion: 769,
          host: host,
          port: port,
          nextState: 1,
        ),
      );
      socket.add(MinecraftJavaMiniServer.buildPacket(0x00, Uint8List(0)));
      await socket.flush();

      final slpDetail = await completer.future;
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.online,
        latencyMs: tcpRtt,
        detail: slpDetail ?? 'TCP $port 応答あり',
        clearError: true,
        lastCheckedAt: now,
      );
    } catch (_) {
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.offline,
        clearLatency: true,
        clearDetail: true,
        error: _offlineHint(ep.provider),
        lastCheckedAt: now,
      );
    } finally {
      socket?.destroy();
    }
  }

  Map<String, dynamic>? _tryDecodeFirstJson(String raw) {
    var depth = 0;
    var inStr = false;
    var escaped = false;
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == '\\' && inStr) {
        escaped = true;
        continue;
      }
      if (ch == '"') {
        inStr = !inStr;
        continue;
      }
      if (!inStr) {
        if (ch == '{') depth++;
        if (ch == '}') {
          depth--;
          if (depth == 0) {
            final slice = raw.substring(0, i + 1);
            final decoded = jsonDecode(slice);
            if (decoded is Map) {
              return decoded.cast<String, dynamic>();
            }
            return null;
          }
        }
      }
    }
    return null;
  }

  Future<ExternalEndpoint> _probeBedrockUdp(
    ExternalEndpoint ep,
    String host,
    int port,
    DateTime now,
  ) async {
    RawDatagramSocket? socket;
    final sw = Stopwatch()..start();
    try {
      final addrs = await InternetAddress.lookup(host).timeout(
        const Duration(seconds: 3),
      );
      if (addrs.isEmpty) {
        throw const SocketException('host lookup failed');
      }
      final target = addrs.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => addrs.first,
      );

      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final completer = Completer<String?>();
      final timer = Timer(const Duration(seconds: 3), () {
        if (!completer.isCompleted) completer.complete(null);
      });

      socket.listen((event) {
        if (event != RawSocketEvent.read || completer.isCompleted) return;
        final dg = socket?.receive();
        if (dg == null || dg.data.isEmpty) return;
        if (dg.data[0] == 0x1C && dg.data.length > 35) {
          final text = utf8.decode(dg.data.sublist(35), allowMalformed: true);
          final fields = text.split(';');
          final motd = fields.length > 1 ? fields[1] : '';
          final ver = fields.length > 3 ? fields[3] : '';
          final online = fields.length > 4 ? fields[4] : '0';
          final max = fields.length > 5 ? fields[5] : '?';
          timer.cancel();
          completer.complete(
            'v$ver • $motd ($online/$max)'.trim(),
          );
        }
      });

      final ping = MinecraftBedrockMiniServer.buildUnconnectedPing(
        DateTime.now().millisecondsSinceEpoch,
      );
      socket.send(ping, target, port);

      final detail = await completer.future;
      sw.stop();
      if (detail == null) {
        return ep.copyWith(
          status: ExternalEndpointStatus.offline,
          clearLatency: true,
          clearDetail: true,
          error: _offlineHint(ep.provider),
          lastCheckedAt: now,
        );
      }
      return ep.copyWith(
        status: ExternalEndpointStatus.online,
        latencyMs: sw.elapsedMilliseconds,
        detail: detail,
        clearError: true,
        lastCheckedAt: now,
      );
    } catch (_) {
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.offline,
        clearLatency: true,
        clearDetail: true,
        error: _offlineHint(ep.provider),
        lastCheckedAt: now,
      );
    } finally {
      socket?.close();
    }
  }

  Future<ExternalEndpoint> _probeHttp(
    ExternalEndpoint ep,
    String host,
    int port,
    String scheme,
    DateTime now,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    final sw = Stopwatch()..start();
    try {
      final raw = ep.address.trim();
      final httpUrl = raw.startsWith('wss://')
          ? 'https://${raw.substring(6)}'
          : raw.startsWith('ws://')
              ? 'http://${raw.substring(5)}'
              : (raw.startsWith('http://') || raw.startsWith('https://'))
                  ? raw
                  : '${(scheme == 'https' || port == 443) ? 'https' : 'http'}://$host:$port';
      final req = await client.getUrl(Uri.parse(httpUrl));
      final res = await req.close().timeout(const Duration(seconds: 4));
      await res.drain<void>();
      sw.stop();
      final ok = res.statusCode < 500;
      return ep.copyWith(
        status: ok
            ? ExternalEndpointStatus.online
            : ExternalEndpointStatus.offline,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'HTTP ${res.statusCode}',
        clearError: ok,
        error: ok ? null : 'HTTP ${res.statusCode} エラー応答',
        lastCheckedAt: now,
      );
    } catch (_) {
      sw.stop();
      return ep.copyWith(
        status: ExternalEndpointStatus.offline,
        clearLatency: true,
        clearDetail: true,
        error: _offlineHint(ep.provider),
        lastCheckedAt: now,
      );
    } finally {
      client.close(force: true);
    }
  }
}
