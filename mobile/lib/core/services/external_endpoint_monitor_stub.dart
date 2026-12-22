import 'dart:async';

import 'package:http/http.dart' as http;

/// External tunneling / VPN provider types tracked by GameForge.
enum ExternalProviderType {
  playit,
  tailscale,
  cloudflare,
  custom;

  String get storageValue => name;

  String get label {
    switch (this) {
      case ExternalProviderType.playit:
        return 'playit.gg';
      case ExternalProviderType.tailscale:
        return 'Tailscale';
      case ExternalProviderType.cloudflare:
        return 'Cloudflare Tunnel';
      case ExternalProviderType.custom:
        return 'ngrok / カスタム';
    }
  }

  String get shortHint {
    switch (this) {
      case ExternalProviderType.playit:
        return '無料・ポート開放不要（4G/5G・CGNAT対応）';
      case ExternalProviderType.tailscale:
        return 'フレンド限定VPN（100.x.y.z）';
      case ExternalProviderType.cloudflare:
        return 'HTTPS / WebSocket 公開向け';
      case ExternalProviderType.custom:
        return '任意の公開ホスト・ngrok等';
    }
  }

  static ExternalProviderType fromString(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'playit':
        return ExternalProviderType.playit;
      case 'tailscale':
        return ExternalProviderType.tailscale;
      case 'cloudflare':
        return ExternalProviderType.cloudflare;
      default:
        return ExternalProviderType.custom;
    }
  }
}

/// Live reachability status for an [ExternalEndpoint].
enum ExternalEndpointStatus {
  unknown,
  checking,
  online,
  offline,
  unsupported;

  String get storageValue => name;

  String get label {
    switch (this) {
      case ExternalEndpointStatus.unknown:
        return '未確認';
      case ExternalEndpointStatus.checking:
        return '確認中';
      case ExternalEndpointStatus.online:
        return '接続OK';
      case ExternalEndpointStatus.offline:
        return '未接続';
      case ExternalEndpointStatus.unsupported:
        return 'Web非対応';
    }
  }

  static ExternalEndpointStatus fromString(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'checking':
        return ExternalEndpointStatus.checking;
      case 'online':
        return ExternalEndpointStatus.online;
      case 'offline':
        return ExternalEndpointStatus.offline;
      case 'unsupported':
        return ExternalEndpointStatus.unsupported;
      default:
        return ExternalEndpointStatus.unknown;
    }
  }
}

/// Registered external endpoint (e.g., playit.gg tunnel, Tailscale VPN IP, Cloudflare URL).
class ExternalEndpoint {
  const ExternalEndpoint({
    required this.id,
    required this.provider,
    required this.label,
    required this.address,
    required this.protocol,
    this.status = ExternalEndpointStatus.unknown,
    this.latencyMs,
    this.detail,
    this.error,
    this.lastCheckedAt,
  });

  final String id;
  final ExternalProviderType provider;
  final String label;
  final String address;
  final String protocol; // 'mc-java' | 'mc-bedrock' | 'tcp' | 'udp' | 'http' | 'ws'
  final ExternalEndpointStatus status;
  final int? latencyMs;
  final String? detail;
  final String? error;
  final DateTime? lastCheckedAt;

  /// Parses `host:port`, `https://host/path`, `ws://host:port/path`, or bare host.
  ({String host, int port, String scheme}) parseHostPort() {
    final trimmed = address.trim();
    final proto = protocol.toLowerCase();
    int defaultPortFor(String scheme) {
      if (proto == 'mc-java') return 25565;
      if (proto == 'mc-bedrock') return 19132;
      if (scheme == 'https' || scheme == 'wss') return 443;
      if (scheme == 'http' || scheme == 'ws') return 80;
      return 25565;
    }

    if (trimmed.contains('://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.host.isNotEmpty) {
        final scheme = uri.scheme.toLowerCase();
        return (
          host: uri.host,
          port: uri.hasPort ? uri.port : defaultPortFor(scheme),
          scheme: scheme,
        );
      }
    }

    // Handle IPv6 `[::1]:25565` or IPv4/domain `host:port`
    final ipv6Match = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(trimmed);
    if (ipv6Match != null) {
      final host = ipv6Match.group(1)!;
      final port = int.tryParse(ipv6Match.group(2) ?? '') ??
          defaultPortFor(proto == 'http' ? 'http' : 'tcp');
      return (host: host, port: port, scheme: proto);
    }

    final colonIdx = trimmed.lastIndexOf(':');
    if (colonIdx > 0 && colonIdx == trimmed.indexOf(':')) {
      final host = trimmed.substring(0, colonIdx).trim();
      final portStr = trimmed.substring(colonIdx + 1).trim();
      final port = int.tryParse(portStr);
      if (host.isNotEmpty && port != null && port > 0 && port <= 65535) {
        return (host: host, port: port, scheme: proto);
      }
    }

    final cleanHost = trimmed.split('/').first.trim();
    return (
      host: cleanHost,
      port: defaultPortFor(proto == 'http' ? 'http' : 'tcp'),
      scheme: proto,
    );
  }

  String get protocolLabel {
    switch (protocol.toLowerCase()) {
      case 'mc-java':
        return 'MC Java';
      case 'mc-bedrock':
        return 'MC 統合版';
      case 'tcp':
        return 'TCP';
      case 'udp':
        return 'UDP';
      case 'http':
        return 'HTTP/S';
      case 'ws':
        return 'WS/S';
      default:
        return protocol.toUpperCase();
    }
  }

  ExternalEndpoint copyWith({
    String? id,
    ExternalProviderType? provider,
    String? label,
    String? address,
    String? protocol,
    ExternalEndpointStatus? status,
    int? latencyMs,
    String? detail,
    String? error,
    DateTime? lastCheckedAt,
    bool clearError = false,
    bool clearLatency = false,
    bool clearDetail = false,
  }) {
    return ExternalEndpoint(
      id: id ?? this.id,
      provider: provider ?? this.provider,
      label: label ?? this.label,
      address: address ?? this.address,
      protocol: protocol ?? this.protocol,
      status: status ?? this.status,
      latencyMs: clearLatency ? null : (latencyMs ?? this.latencyMs),
      detail: clearDetail ? null : (detail ?? this.detail),
      error: clearError ? null : (error ?? this.error),
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider': provider.storageValue,
        'label': label,
        'address': address,
        'protocol': protocol,
        'status': status.storageValue,
        'latencyMs': latencyMs,
        'detail': detail,
        'error': error,
        'lastCheckedAt': lastCheckedAt?.toIso8601String(),
      };

  factory ExternalEndpoint.fromJson(Map<String, dynamic> json) {
    final ts = json['lastCheckedAt'] as String?;
    return ExternalEndpoint(
      id: (json['id'] as String?) ?? '',
      provider: ExternalProviderType.fromString(json['provider'] as String?),
      label: (json['label'] as String?) ?? '',
      address: (json['address'] as String?) ?? '',
      protocol: (json['protocol'] as String?) ?? 'tcp',
      status: ExternalEndpointStatus.fromString(json['status'] as String?),
      latencyMs: (json['latencyMs'] as num?)?.toInt(),
      detail: json['detail'] as String?,
      error: json['error'] as String?,
      lastCheckedAt: ts != null ? DateTime.tryParse(ts) : null,
    );
  }
}

/// Web stub implementation of [ExternalEndpointMonitor].
class ExternalEndpointMonitor {
  Future<String?> detectTailscaleIp() async => null;

  Future<ExternalEndpoint> probe(ExternalEndpoint ep) async {
    final proto = ep.protocol.toLowerCase();
    final now = DateTime.now().toUtc();
    if (proto == 'http' || proto == 'ws') {
      final raw = ep.address.trim();
      final httpUrl = raw.startsWith('wss://')
          ? 'https://${raw.substring(6)}'
          : raw.startsWith('ws://')
              ? 'http://${raw.substring(5)}'
              : (raw.startsWith('http://') || raw.startsWith('https://'))
                  ? raw
                  : 'https://$raw';
      final sw = Stopwatch()..start();
      try {
        final res = await http
            .get(Uri.parse(httpUrl))
            .timeout(const Duration(seconds: 4));
        sw.stop();
        return ep.copyWith(
          status: res.statusCode < 500
              ? ExternalEndpointStatus.online
              : ExternalEndpointStatus.offline,
          latencyMs: sw.elapsedMilliseconds,
          detail: 'HTTP ${res.statusCode}',
          clearError: true,
          lastCheckedAt: now,
        );
      } catch (e) {
        sw.stop();
        return ep.copyWith(
          status: ExternalEndpointStatus.offline,
          clearLatency: true,
          clearDetail: true,
          error: 'Webブラウザから到達できませんでした（CORSまたはオフライン）',
          lastCheckedAt: now,
        );
      }
    }

    return ep.copyWith(
      status: ExternalEndpointStatus.unsupported,
      clearLatency: true,
      clearDetail: true,
      error:
          'Webブラウザ版ではTCP/UDPの直接疎通確認は制限されています（Android/iOSアプリではリアルタイム監視に対応）',
      lastCheckedAt: now,
    );
  }
}
