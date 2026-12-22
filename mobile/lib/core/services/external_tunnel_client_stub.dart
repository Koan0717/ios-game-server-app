import 'dart:async';

/// Immutable state snapshot for an outbound reverse tunnel connection.
class ExternalTunnelState {
  const ExternalTunnelState({
    required this.isSupported,
    this.isConnecting = false,
    this.isConnected = false,
    this.relayBaseUrl = '',
    this.tunnelId,
    this.publicWsUrl,
    this.publicHttpUrl,
    this.publicTcpAddr,
    this.publicTcpPort,
    this.connectedClients = 0,
    this.bytesTransferred = 0,
    this.error,
  });

  final bool isSupported;
  final bool isConnecting;
  final bool isConnected;
  final String relayBaseUrl;
  final String? tunnelId;
  final String? publicWsUrl;
  final String? publicHttpUrl;
  final String? publicTcpAddr;
  final int? publicTcpPort;
  final int connectedClients;
  final int bytesTransferred;
  final String? error;

  String? get primaryPublicAddress {
    if (publicTcpAddr != null && publicTcpAddr!.isNotEmpty) {
      return publicTcpAddr;
    }
    if (publicWsUrl != null && publicWsUrl!.isNotEmpty) {
      return publicWsUrl;
    }
    return publicHttpUrl;
  }

  ExternalTunnelState copyWith({
    bool? isSupported,
    bool? isConnecting,
    bool? isConnected,
    String? relayBaseUrl,
    String? tunnelId,
    String? publicWsUrl,
    String? publicHttpUrl,
    String? publicTcpAddr,
    int? publicTcpPort,
    int? connectedClients,
    int? bytesTransferred,
    String? error,
    bool clearError = false,
  }) {
    return ExternalTunnelState(
      isSupported: isSupported ?? this.isSupported,
      isConnecting: isConnecting ?? this.isConnecting,
      isConnected: isConnected ?? this.isConnected,
      relayBaseUrl: relayBaseUrl ?? this.relayBaseUrl,
      tunnelId: tunnelId ?? this.tunnelId,
      publicWsUrl: publicWsUrl ?? this.publicWsUrl,
      publicHttpUrl: publicHttpUrl ?? this.publicHttpUrl,
      publicTcpAddr: publicTcpAddr ?? this.publicTcpAddr,
      publicTcpPort: publicTcpPort ?? this.publicTcpPort,
      connectedClients: connectedClients ?? this.connectedClients,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Web stub for [ExternalTunnelClient].
class ExternalTunnelClient {
  final StreamController<ExternalTunnelState> _controller =
      StreamController<ExternalTunnelState>.broadcast();

  ExternalTunnelState _state = const ExternalTunnelState(isSupported: false);

  ExternalTunnelState get currentState => _state;
  Stream<ExternalTunnelState> get stateStream => _controller.stream;

  Future<ExternalTunnelState> connect({
    required String relayBaseUrl,
    required String serverName,
    required String protocol,
    required int localPort,
    String roomCode = '',
    bool enableTcp = false,
  }) async {
    _state = _state.copyWith(
      relayBaseUrl: relayBaseUrl,
      isConnected: false,
      isConnecting: false,
      error: 'Webブラウザ環境では端末ローカルサーバーのリレートンネルを開始できません。',
    );
    if (!_controller.isClosed) _controller.add(_state);
    return _state;
  }

  Future<void> disconnect() async {}

  void dispose() {
    _controller.close();
  }
}
