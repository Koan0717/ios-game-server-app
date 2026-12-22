import 'dart:async';

/// Immutable state for UPnP router port mapping.
class UpnpMappingState {
  const UpnpMappingState({
    required this.isSupported,
    this.isWorking = false,
    this.isMapped = false,
    this.externalIp,
    this.externalPort,
    this.internalIp,
    this.internalPort,
    this.protocol = 'TCP',
    this.gatewayName,
    this.error,
  });

  final bool isSupported;
  final bool isWorking;
  final bool isMapped;
  final String? externalIp;
  final int? externalPort;
  final String? internalIp;
  final int? internalPort;
  final String protocol;
  final String? gatewayName;
  final String? error;

  String? get publicAddress =>
      (externalIp != null && externalPort != null)
          ? '$externalIp:$externalPort'
          : null;

  UpnpMappingState copyWith({
    bool? isSupported,
    bool? isWorking,
    bool? isMapped,
    String? externalIp,
    int? externalPort,
    String? internalIp,
    int? internalPort,
    String? protocol,
    String? gatewayName,
    String? error,
    bool clearError = false,
  }) {
    return UpnpMappingState(
      isSupported: isSupported ?? this.isSupported,
      isWorking: isWorking ?? this.isWorking,
      isMapped: isMapped ?? this.isMapped,
      externalIp: externalIp ?? this.externalIp,
      externalPort: externalPort ?? this.externalPort,
      internalIp: internalIp ?? this.internalIp,
      internalPort: internalPort ?? this.internalPort,
      protocol: protocol ?? this.protocol,
      gatewayName: gatewayName ?? this.gatewayName,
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
