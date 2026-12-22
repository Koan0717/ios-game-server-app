import 'dart:async';
import 'dart:convert';
import 'dart:io';

export 'upnp_port_mapper_stub.dart' show UpnpMappingState;

import 'standalone_game_server_io.dart' show detectDeviceIpv4;
import 'upnp_port_mapper_stub.dart';

/// Pure-Dart SSDP + SOAP UPnP IGD port mapper for home Wi-Fi routers.
class UpnpPortMapper {
  final StreamController<UpnpMappingState> _controller =
      StreamController<UpnpMappingState>.broadcast();

  UpnpMappingState _state = const UpnpMappingState(isSupported: true);
  String? _controlUrl;
  String? _serviceType;

  UpnpMappingState get currentState => _state;
  Stream<UpnpMappingState> get stateStream => _controller.stream;

  void _emit() {
    if (!_controller.isClosed) _controller.add(_state);
  }

  Future<({String location, String server})?> _discoverGateway({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final group = InternetAddress('239.255.255.250');

      const searchTargets = [
        'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
        'urn:schemas-upnp-org:service:WANIPConnection:1',
        'urn:schemas-upnp-org:service:WANPPPConnection:1',
      ];

      final completer = Completer<({String location, String server})?>();
      final timer = Timer(timeout, () {
        if (!completer.isCompleted) completer.complete(null);
      });

      socket.listen((event) {
        if (event != RawSocketEvent.read || completer.isCompleted) return;
        final dg = socket?.receive();
        if (dg == null) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        String? location;
        String server = 'UPnP Gateway';
        for (final line in text.split(RegExp(r'\r?\n'))) {
          final lower = line.toLowerCase();
          if (lower.startsWith('location:')) {
            location = line.substring(9).trim();
          } else if (lower.startsWith('server:')) {
            server = line.substring(7).trim();
          }
        }
        if (location != null && location.isNotEmpty) {
          timer.cancel();
          completer.complete((location: location, server: server));
        }
      });

      for (final st in searchTargets) {
        final msg =
            'M-SEARCH * HTTP/1.1\r\n'
            'HOST: 239.255.255.250:1900\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 2\r\n'
            'ST: $st\r\n\r\n';
        socket.send(utf8.encode(msg), group, 1900);
      }

      return await completer.future;
    } finally {
      socket?.close();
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
        throw HttpException('SOAP $action failed: HTTP ${res.statusCode}');
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  Future<UpnpMappingState> mapPort({
    required int internalPort,
    int? externalPort,
    String protocol = 'TCP',
    String description = 'GameForge',
  }) async {
    final proto = protocol.toUpperCase() == 'UDP' ? 'UDP' : 'TCP';
    final extPort = externalPort ?? internalPort;
    _state = _state.copyWith(
      isWorking: true,
      protocol: proto,
      internalPort: internalPort,
      externalPort: extPort,
      clearError: true,
    );
    _emit();

    try {
      final gw = await _discoverGateway();
      if (gw == null) {
        _state = _state.copyWith(
          isWorking: false,
          isMapped: false,
          error:
              'UPnP対応ルーターが見つかりませんでした。ルーターのUPnP設定が無効か、モバイル回線(4G/5G・CGNAT)の可能性があります。「リレートンネル」をご利用ください。',
        );
        _emit();
        return _state;
      }

      final svc = await _fetchServiceInfo(gw.location);
      if (svc == null) {
        _state = _state.copyWith(
          isWorking: false,
          isMapped: false,
          error: 'ルーターのWAN接続サービスを検出できませんでした。「リレートンネル」をご利用ください。',
        );
        _emit();
        return _state;
      }

      _controlUrl = svc.controlUrl;
      _serviceType = svc.serviceType;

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
      final externalIp = ipMatch?.group(1)?.trim();
      final internalIp = await detectDeviceIpv4();

      await _soapCall(
        controlUrl: svc.controlUrl,
        serviceType: svc.serviceType,
        action: 'AddPortMapping',
        bodyXml:
            '<NewRemoteHost></NewRemoteHost>'
            '<NewExternalPort>$extPort</NewExternalPort>'
            '<NewProtocol>$proto</NewProtocol>'
            '<NewInternalPort>$internalPort</NewInternalPort>'
            '<NewInternalClient>$internalIp</NewInternalClient>'
            '<NewEnabled>1</NewEnabled>'
            '<NewPortMappingDescription>$description</NewPortMappingDescription>'
            '<NewLeaseDuration>3600</NewLeaseDuration>',
      );

      _state = UpnpMappingState(
        isSupported: true,
        isWorking: false,
        isMapped: true,
        externalIp: externalIp,
        externalPort: extPort,
        internalIp: internalIp,
        internalPort: internalPort,
        protocol: proto,
        gatewayName: svc.friendlyName,
      );
      _emit();
      return _state;
    } catch (e) {
      _state = _state.copyWith(
        isWorking: false,
        isMapped: false,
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
    final proto = _state.protocol;

    if (ctrl != null && st != null && extPort != null) {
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

    _state = const UpnpMappingState(isSupported: true);
    _emit();
  }

  void dispose() {
    unawaited(unmapPort());
    _controller.close();
  }
}
