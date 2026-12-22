import 'dart:convert';

/// Pure-Dart encoder/decoder for pairing a Windows/PC GameForge host with iOS/Android.
class HostPairingPayload {
  const HostPairingPayload({
    required this.name,
    required this.baseUrl,
    this.region = 'home-lan',
    this.tags = const [],
    this.mode = 'native',
  });

  final String name;
  final String baseUrl;
  final String region;
  final List<String> tags;
  final String mode;

  /// Encodes this pairing payload as a compact `gameforge://pair?...` URI suitable for QR codes.
  String toPairingUri() {
    final cleanUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final params = <String, String>{
      'name': name.trim().isEmpty ? '自宅 Windows PC' : name.trim(),
      'url': cleanUrl,
      'region': region.trim().isEmpty ? 'custom' : region.trim(),
      'mode': mode.trim().isEmpty ? 'native' : mode.trim(),
    };
    if (tags.isNotEmpty) {
      params['tags'] = tags.map((e) => e.trim()).where((e) => e.isNotEmpty).join(',');
    }
    return Uri(
      scheme: 'gameforge',
      host: 'pair',
      queryParameters: params,
    ).toString();
  }

  /// Parses `gameforge://pair?...`, a JSON object, or a plain URL / Tailscale IP into a [HostPairingPayload].
  static HostPairingPayload? tryParse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    // 1. gameforge://pair?... URI
    if (text.toLowerCase().startsWith('gameforge://')) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.host.toLowerCase() != 'pair') return null;
      final url = _normalizeBaseUrl(uri.queryParameters['url'] ?? '');
      if (url == null) return null;
      final name = (uri.queryParameters['name'] ?? '').trim();
      final region = (uri.queryParameters['region'] ?? '').trim();
      final mode = (uri.queryParameters['mode'] ?? 'native').trim();
      final tagsRaw = uri.queryParameters['tags'] ?? '';
      final tags = tagsRaw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return HostPairingPayload(
        name: name.isEmpty ? '自宅 Windows PC' : name,
        baseUrl: url,
        region: region.isEmpty ? _inferRegion(url) : region,
        tags: tags,
        mode: mode.isEmpty ? 'native' : mode,
      );
    }

    // 2. JSON object
    if (text.startsWith('{') && text.endsWith('}')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          final url = _normalizeBaseUrl(
            (decoded['baseUrl'] ?? decoded['url'] ?? '').toString(),
          );
          if (url == null) return null;
          final name = (decoded['name'] ?? '').toString().trim();
          final region = (decoded['region'] ?? '').toString().trim();
          final mode = (decoded['mode'] ?? 'native').toString().trim();
          final rawTags = decoded['tags'];
          final tags = rawTags is List
              ? rawTags.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
              : <String>[];
          return HostPairingPayload(
            name: name.isEmpty ? '自宅 Windows PC' : name,
            baseUrl: url,
            region: region.isEmpty ? _inferRegion(url) : region,
            tags: tags,
            mode: mode.isEmpty ? 'native' : mode,
          );
        }
      } catch (_) {
        return null;
      }
    }

    // 3. Plain http(s):// URL or bare IP / host:port
    final url = _normalizeBaseUrl(text);
    if (url == null) return null;
    final region = _inferRegion(url);
    final label = switch (region) {
      'tailscale' => '自宅 Windows PC (Tailscale)',
      'home-lan' => '自宅 Windows PC (LAN)',
      _ => '自宅 Windows PC',
    };
    return HostPairingPayload(
      name: label,
      baseUrl: url,
      region: region,
      tags: region == 'tailscale' ? const ['windows', 'tailscale'] : const ['windows'],
      mode: 'native',
    );
  }

  static String? _normalizeBaseUrl(String raw) {
    var trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return null;

    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      // Bare IPv4, hostname, or host:port
      if (RegExp(r'\s').hasMatch(trimmed)) return null;
      final hasPort = RegExp(r':\d+$').hasMatch(trimmed);
      trimmed = hasPort ? 'http://$trimmed' : 'http://$trimmed:8080';
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return trimmed;
  }

  static String _inferRegion(String baseUrl) {
    final host = Uri.tryParse(baseUrl)?.host ?? '';
    if (isTailscaleIpv4(host)) return 'tailscale';
    if (isPrivateIpv4(host)) return 'home-lan';
    return 'remote';
  }

  static bool isTailscaleIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final o0 = int.tryParse(parts[0]);
    final o1 = int.tryParse(parts[1]);
    return o0 == 100 && o1 != null && o1 >= 64 && o1 <= 127;
  }

  static bool isPrivateIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final o0 = int.tryParse(parts[0]);
    final o1 = int.tryParse(parts[1]);
    if (o0 == null || o1 == null) return false;
    if (o0 == 10) return true;
    if (o0 == 172 && o1 >= 16 && o1 <= 31) return true;
    if (o0 == 192 && o1 == 168) return true;
    return false;
  }
}
