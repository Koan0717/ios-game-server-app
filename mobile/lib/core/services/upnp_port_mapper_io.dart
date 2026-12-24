import 'dart:async';
import 'dart:convert';
import 'dart:io';

export 'upnp_port_mapper_stub.dart' show UpnpMappingState;

import 'standalone_game_server_io.dart' show detectDeviceIpv4;
import 'upnp_port_mapper_stub.dart';

class _SoapFaultException implements Exception {
  _SoapFaultException({
    required this.action,
    required this.statusCode,
    this.errorCode,
    this.errorDescription,
  });

  final String action;
  final int statusCode;
  final String? errorCode;
  final String? errorDescription;

  @override
  String toString() {
    if (errorCode != null || errorDescription != null) {
      return '$action 失敗 (SOAP ${errorCode ?? '-'}: ${errorDescription ?? 'HTTP $statusCode'})';
    }
    return '$action 失敗 (HTTP $statusCode)';
  }
}

/// Multi-interface SSDP + SOAP UPnP IGD v1/v2 port mapper with automatic
/// permanent-lease fallback, conflict retry, TCP/UDP dual mapping, and CGNAT detection.
class UpnpPortMapper {
  final StreamController<UpnpMappingState> _controller =
      StreamController<UpnpMappingState>.broadcast();

  UpnpMappingState _state = const UpnpMappingState(isSupported: true);
  String? _controlUrl;
  String? _serviceType;
  List<String> _activeProtocols = const [];

  UpnpMappingState get currentState => _state;
  Stream<UpnpMappingState> get stateStream => _controller.stream;

  void _emit() {
    if (!_controller.isClosed) _controller.add(_state);
  }

  /// Builds a copy-pasteable `netsh` command to allow inbound traffic on Windows Defender Firewall.
  static String buildWindowsFirewallCommand(
    int port,
    String protocol, {
    String ruleName = 'GameForge',
  }) {
    final safeName = ruleName.replaceAll('"', '');
    final upper = protocol.toUpperCase();
    if (upper == 'BOTH' || upper == 'TCP+UDP' || upper == 'TCP/UDP') {
      return 'netsh advfirewall firewall add rule name="$safeName TCP $port" dir=in action=allow protocol=TCP localport=$port & '
          'netsh advfirewall firewall add rule name="$safeName UDP $port" dir=in action=allow protocol=UDP localport=$port';
    }
    final p = upper == 'UDP' ? 'UDP' : 'TCP';
    return 'netsh advfirewall firewall add rule name="$safeName $p $port" dir=in action=allow protocol=$p localport=$port';
  }

  static List<String> _expandProtocols(String protocol) {
    final upper = protocol.trim().toUpperCase();
    if (upper == 'BOTH' || upper == 'TCP+UDP' || upper == 'TCP/UDP') {
      return const ['TCP', 'UDP'];
    }
    if (upper == 'UDP') return const ['UDP'];
    return const ['TCP'];
  }

  static bool isCgnatOrPrivateIpv4(String? ip) {
    if (ip == null || ip.trim().isEmpty) return false;
    final trimmed = ip.trim();
    if (trimmed == '0.0.0.0' || trimmed == '127.0.0.1') return true;
    final parts = trimmed.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return false;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 100 && b >= 64 && b <= 127) return true; // RFC 6598 CGNAT
    return false;
  }

  Future<List<({String location, String server})>> _discoverGateways({
    Duration timeout = const Duration(seconds: 3),
    void Function(String line)? onLog,
  }) async {
    final sockets = <RawDatagramSocket>[];
    final seenLocations = <String>{};
    final found = <({String location, String server})>[];
    final group = InternetAddress('239.255.255.250');

    const searchTargets = [
      'urn:schemas-upnp-org:device:InternetGatewayDevice:2',
      'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
      'urn:schemas-upnp-org:service:WANIPConnection:2',
      'urn:schemas-upnp-org:service:WANIPConnection:1',
      'urn:schemas-upnp-org:service:WANPPPConnection:1',
    ];

    void listenSocket(RawDatagramSocket socket) {
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          Datagram? dg;
          while ((dg = socket.receive()) != null) {
            final text = utf8.decode(dg!.data, allowMalformed: true);
            String? location;
            String server = 'UPnP Device';
            for (final line in text.split(RegExp(r'\r?\n'))) {
              final lower = line.toLowerCase();
              if (lower.startsWith('location:')) {
                location = line.substring(9).trim();
              } else if (lower.startsWith('server:')) {
                server = line.substring(7).trim();
              }
            }
            if (location != null &&
                location.isNotEmpty &&
                seenLocations.add(location)) {
              found.add((location: location, server: server));
            }
          }
        },
        onError: (_) {},
      );
    }

    try {
      final bindAddrs = <InternetAddress>[InternetAddress.anyIPv4];
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLinkLocal: false,
        );
        for (final iface in interfaces) {
          for (final addr in iface.addresses) {
            if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
              bindAddrs.add(addr);
            }
          }
        }
      } catch (_) {}

      final boundKeys = <String>{};
      for (final addr in bindAddrs) {
        if (!boundKeys.add(addr.address)) continue;
        try {
          final sock = await RawDatagramSocket.bind(addr, 0);
          sock.broadcastEnabled = true;
          try {
            sock.multicastHops = 4;
          } catch (_) {}
          sockets.add(sock);
          listenSocket(sock);
        } catch (_) {}
      }

      onLog?.call('SSDP 探索を ${sockets.length} 個のネットワーク経路へ送信しました');

      for (final sock in sockets) {
        for (final st in searchTargets) {
          final msg =
              'M-SEARCH * HTTP/1.1\r\n'
              'HOST: 239.255.255.250:1900\r\n'
              'MAN: "ssdp:discover"\r\n'
              'MX: 2\r\n'
              'ST: $st\r\n\r\n';
          try {
            sock.send(utf8.encode(msg), group, 1900);
          } catch (_) {}
        }
      }

      await Future<void>.delayed(timeout);
      return found;
    } finally {
      for (final sock in sockets) {
        sock.close();
      }
    }
  }

  Future<({String controlUrl, String serviceType, String friendlyName})?>
  _fetchServiceInfo(String locationUrl) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.parse(locationUrl);
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 4));
      final xml = await utf8.decodeStream(res);

      final friendlyMatch = RegExp(
        r'<friendlyName>([^<]+)</friendlyName>',
        caseSensitive: false,
      ).firstMatch(xml);
      final friendlyName = friendlyMatch?.group(1)?.trim() ?? uri.host;

      final serviceRegex = RegExp(
        r'<service>(.*?)</service>',
        dotAll: true,
        caseSensitive: false,
      );
      for (final match in serviceRegex.allMatches(xml)) {
        final block = match.group(1) ?? '';
        final stMatch = RegExp(
          r'<serviceType>([^<]*(?:WANIPConnection|WANPPPConnection)[^<]*)</serviceType>',
          caseSensitive: false,
        ).firstMatch(block);
        final ctrlMatch = RegExp(
          r'<controlURL>([^<]+)</controlURL>',
          caseSensitive: false,
        ).firstMatch(block);
        if (stMatch != null && ctrlMatch != null) {
          final serviceType = stMatch.group(1)!.trim();
          final rawCtrl = ctrlMatch.group(1)!.trim();
          final controlUrl = uri.resolve(rawCtrl).toString();
          return (
            controlUrl: controlUrl,
            serviceType: serviceType,
            friendlyName: friendlyName,
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _soapCall({
    required String controlUrl,
    required String serviceType,
    required String action,
    required String bodyXml,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final envelope =
          '<?xml version="1.0"?>'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
          's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
          '<s:Body>'
          '<u:$action xmlns:u="$serviceType">$bodyXml</u:$action>'
          '</s:Body>'
          '</s:Envelope>';

      final req = await client.postUrl(Uri.parse(controlUrl));
      req.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      req.headers.set('SOAPAction', '"$serviceType#$action"');
      req.add(utf8.encode(envelope));
      final res = await req.close().timeout(const Duration(seconds: 5));
      final text = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final codeMatch = RegExp(
          r'<errorCode>([^<]+)</errorCode>',
          caseSensitive: false,
        ).firstMatch(text);
        final descMatch = RegExp(
          r'<errorDescription>([^<]+)</errorDescription>',
          caseSensitive: false,
        ).firstMatch(text);
        throw _SoapFaultException(
          action: action,
          statusCode: res.statusCode,
          errorCode: codeMatch?.group(1)?.trim(),
          errorDescription: descMatch?.group(1)?.trim(),
        );
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _addMappingWithFallback({
    required String controlUrl,
    required String serviceType,
    required int externalPort,
    required int internalPort,
    required String internalIp,
    required String protocol,
    required String description,
    required void Function(String line) onLog,
  }) async {
    Future<void> tryAdd(int leaseSeconds) {
      return _soapCall(
        controlUrl: controlUrl,
        serviceType: serviceType,
        action: 'AddPortMapping',
        bodyXml:
            '<NewRemoteHost></NewRemoteHost>'
            '<NewExternalPort>$externalPort</NewExternalPort>'
            '<NewProtocol>$protocol</NewProtocol>'
            '<NewInternalPort>$internalPort</NewInternalPort>'
            '<NewInternalClient>$internalIp</NewInternalClient>'
            '<NewEnabled>1</NewEnabled>'
            '<NewPortMappingDescription>$description</NewPortMappingDescription>'
            '<NewLeaseDuration>$leaseSeconds</NewLeaseDuration>',
      );
    }

    try {
      await tryAdd(3600);
      return 3600;
    } on _SoapFaultException catch (e) {
      if (e.errorCode == '718') {
        onLog('$protocol:$externalPort の既存マッピングを上書き再試行します');
        try {
          await _soapCall(
            controlUrl: controlUrl,
            serviceType: serviceType,
            action: 'DeletePortMapping',
            bodyXml:
                '<NewRemoteHost></NewRemoteHost>'
                '<NewExternalPort>$externalPort</NewExternalPort>'
                '<NewProtocol>$protocol</NewProtocol>',
          );
        } catch (_) {}
      }
      onLog('期限付きリース失敗 (${e.errorCode ?? e.statusCode}) → 無期限リース(0)で再試行します');
      await tryAdd(0);
      return 0;
    }
  }

  Future<UpnpMappingState> mapPort({
    required int internalPort,
    int? externalPort,
    String protocol = 'TCP',
    String description = 'GameForge',
  }) async {
    final normalizedProto = protocol.trim().toUpperCase();
    final protocols = _expandProtocols(normalizedProto);
    final displayProto = protocols.length == 2 ? 'BOTH' : protocols.first;
    final extPort = externalPort ?? internalPort;
    final logs = <String>[];
    void log(String msg) => logs.add(msg);

    _state = _state.copyWith(
      isWorking: true,
      protocol: displayProto,
      internalPort: internalPort,
      externalPort: extPort,
      diagnosticLogs: List.unmodifiable(logs),
      clearError: true,
    );
    _emit();

    try {
      final internalIp = await detectDeviceIpv4();
      log('端末 LAN IP: $internalIp');

      final gateways = await _discoverGateways(onLog: log);
      if (gateways.isEmpty) {
        _state = _state.copyWith(
          isWorking: false,
          isMapped: false,
          internalIp: internalIp,
          diagnosticLogs: List.unmodifiable(logs),
          error:
              'UPnP対応ルーターが見つかりませんでした。\n'
              '・ルーター管理画面で「UPnP」が有効か確認してください\n'
              '・Windowsの場合、ネットワークプロファイルを「プライベート」にしてください\n'
              '・マンション回線 / 4G・5G / v6プラス環境では「リレートンネル」または playit.gg / Tailscale をご利用ください',
        );
        _emit();
        return _state;
      }

      log('SSDP 応答: ${gateways.length} 台検出 → ルーターを特定中…');

      ({String controlUrl, String serviceType, String friendlyName})? svc;
      for (final gw in gateways) {
        final candidate = await _fetchServiceInfo(gw.location);
        if (candidate != null) {
          svc = candidate;
          log('ゲートウェイ確定: ${candidate.friendlyName} (${candidate.serviceType})');
          break;
        }
      }

      if (svc == null) {
        _state = _state.copyWith(
          isWorking: false,
          isMapped: false,
          internalIp: internalIp,
          diagnosticLogs: List.unmodifiable(logs),
          error:
              'SSDP応答は ${gateways.length} 台ありましたが、ポート開放サービス (WANIPConnection / WANPPPConnection) を持つルーターが見つかりませんでした。'
              'ルーターのUPnP設定を有効にするか、「リレートンネル」をご利用ください。',
        );
        _emit();
        return _state;
      }

      _controlUrl = svc.controlUrl;
      _serviceType = svc.serviceType;

      String? externalIp;
      try {
        final ipXml = await _soapCall(
          controlUrl: svc.controlUrl,
          serviceType: svc.serviceType,
          action: 'GetExternalIPAddress',
          bodyXml: '',
        );
        final ipMatch = RegExp(
          r'<NewExternalIPAddress>([^<]+)</NewExternalIPAddress>',
          caseSensitive: false,
        ).firstMatch(ipXml);
        externalIp = ipMatch?.group(1)?.trim();
        log('外部IP取得: ${externalIp ?? '不明'}');
      } catch (e) {
        log('外部IP取得をスキップ: $e');
      }

      final cgnat = isCgnatOrPrivateIpv4(externalIp);
      if (cgnat) {
        log('警告: 外部IP ($externalIp) はプライベート/CGNAT領域です（二重ルーターまたはv6プラス等）');
      }

      final mapped = <String>[];
      int usedLease = 3600;
      for (final proto in protocols) {
        usedLease = await _addMappingWithFallback(
          controlUrl: svc.controlUrl,
          serviceType: svc.serviceType,
          externalPort: extPort,
          internalPort: internalPort,
          internalIp: internalIp,
          protocol: proto,
          description: description,
          onLog: log,
        );
        mapped.add(proto);
        log('開放成功: $proto $extPort → $internalIp:$internalPort (lease=$usedLease)');
      }
      _activeProtocols = mapped;

      _state = UpnpMappingState(
        isSupported: true,
        isWorking: false,
        isMapped: true,
        isCgnatOrPrivate: cgnat,
        externalIp: externalIp,
        externalPort: extPort,
        internalIp: internalIp,
        internalPort: internalPort,
        protocol: displayProto,
        gatewayName: svc.friendlyName,
        serviceType: svc.serviceType,
        leaseDuration: usedLease,
        mappedProtocols: List.unmodifiable(mapped),
        diagnosticLogs: List.unmodifiable(logs),
        error: cgnat
            ? 'ルーター上の開放は成功しましたが、取得したIP ($externalIp) は CGNAT / 二重ルーター環境のため外部から直接接続できない可能性があります。playit.gg・Tailscale・リレートンネルの利用を推奨します。'
            : null,
      );
      _emit();
      return _state;
    } catch (e) {
      log('エラー: $e');
      _state = _state.copyWith(
        isWorking: false,
        isMapped: false,
        diagnosticLogs: List.unmodifiable(logs),
        error: 'UPnP開放に失敗しました: $e',
      );
      _emit();
      return _state;
    }
  }

  Future<void> unmapPort() async {
    final ctrl = _controlUrl;
    final st = _serviceType;
    final extPort = _state.externalPort;
    final protocols = _activeProtocols.isNotEmpty
        ? _activeProtocols
        : _expandProtocols(_state.protocol);

    if (ctrl != null && st != null && extPort != null) {
      for (final proto in protocols) {
        try {
          await _soapCall(
            controlUrl: ctrl,
            serviceType: st,
            action: 'DeletePortMapping',
            bodyXml:
                '<NewRemoteHost></NewRemoteHost>'
                '<NewExternalPort>$extPort</NewExternalPort>'
                '<NewProtocol>$proto</NewProtocol>',
          );
        } catch (_) {}
      }
    }

    _activeProtocols = const [];
    _state = const UpnpMappingState(isSupported: true);
    _emit();
  }

  void dispose() {
    unawaited(unmapPort());
    _controller.close();
  }
}
