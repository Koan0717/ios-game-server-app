import 'dart:async';

/// Immutable state for UPnP router port mapping and diagnostics.
class UpnpMappingState {
  const UpnpMappingState({
    required this.isSupported,
    this.isWorking = false,
    this.isMapped = false,
    this.isCgnatOrPrivate = false,
    this.externalIp,
    this.externalPort,
    this.internalIp,
    this.internalPort,
    this.protocol = 'TCP',
    this.gatewayName,
    this.serviceType,
    this.leaseDuration,
    this.mappedProtocols = const [],
    this.diagnosticLogs = const [],
    this.error,
  });

  final bool isSupported;
  final bool isWorking;
  final bool isMapped;
  final bool isCgnatOrPrivate;
  final String? externalIp;
  final int? externalPort;
  final String? internalIp;
  final int? internalPort;
  final String protocol;
  final String? gatewayName;
  final String? serviceType;
  final int? leaseDuration;
  final List<String> mappedProtocols;
  final List<String> diagnosticLogs;
  final String? error;

  String? get publicAddress =>
      (externalIp != null && externalPort != null)
          ? '$externalIp:$externalPort'
          : null;

  UpnpMappingState copyWith({
    bool? isSupported,
    bool? isWorking,
    bool? isMapped,
    bool? isCgnatOrPrivate,
    String? externalIp,
    int? externalPort,
    String? internalIp,
    int? internalPort,
    String? protocol,
    String? gatewayName,
    String? serviceType,
    int? leaseDuration,
    List<String>? mappedProtocols,
    List<String>? diagnosticLogs,
    String? error,
    bool clearError = false,
  }) {
    return UpnpMappingState(
      isSupported: isSupported ?? this.isSupported,
      isWorking: isWorking ?? this.isWorking,
      isMapped: isMapped ?? this.isMapped,
      isCgnatOrPrivate: isCgnatOrPrivate ?? this.isCgnatOrPrivate,
      externalIp: externalIp ?? this.externalIp,
      externalPort: externalPort ?? this.externalPort,
      internalIp: internalIp ?? this.internalIp,
      internalPort: internalPort ?? this.internalPort,
      protocol: protocol ?? this.protocol,
      gatewayName: gatewayName ?? this.gatewayName,
      serviceType: serviceType ?? this.serviceType,
      leaseDuration: leaseDuration ?? this.leaseDuration,
      mappedProtocols: mappedProtocols ?? this.mappedProtocols,
      diagnosticLogs: diagnosticLogs ?? this.diagnosticLogs,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Web stub for [UpnpPortMapper].
class UpnpPortMapper {
  final StreamController<UpnpMappingState> _controller =
      StreamController<UpnpMappingState>.broadcast();

  UpnpMappingState _state = const UpnpMappingState(isSupported: false);

  UpnpMappingState get currentState => _state;
  Stream<UpnpMappingState> get stateStream => _controller.stream;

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

  Future<UpnpMappingState> mapPort({
    required int internalPort,
    int? externalPort,
    String protocol = 'TCP',
    String description = 'GameForge',
  }) async {
    _state = _state.copyWith(
      error: 'Webブラウザ環境ではUPnPポート開放を利用できません。',
    );
    if (!_controller.isClosed) _controller.add(_state);
    return _state;
  }

  Future<void> unmapPort() async {}

  void dispose() {
    _controller.close();
  }
}
