import 'dart:async';

/// Supported built-in on-device server engines.
enum StandaloneEngineType {
  lanRoom,
  minecraftJava,
  minecraftBedrock,
}

/// Immutable state snapshot for standalone Minecraft Java/Bedrock servers.
class StandaloneServerState {
  const StandaloneServerState({
    required this.isSupported,
    required this.isRunning,
    this.engineType = StandaloneEngineType.minecraftJava,
    this.serverName = 'GameForge Mobile Server',
    this.motd = 'GameForge Android Server',
    this.localIp = '127.0.0.1',
    this.port = 25565,
    this.protocol = 'tcp',
    this.maxPlayers = 10,
    this.mcVersion = '1.21.4',
    this.modLoader = 'VANILLA',
    this.javaVersion = '21',
    this.pingCount = 0,
    this.activeConnections = 0,
    this.logs = const [],
    this.error,
  });

  final bool isSupported;
  final bool isRunning;
  final StandaloneEngineType engineType;
  final String serverName;
  final String motd;
  final String localIp;
  final int port;
  final String protocol;
  final int maxPlayers;
  final String mcVersion;
  final String modLoader;
  final String javaVersion;
  final int pingCount;
  final int activeConnections;
  final List<String> logs;
  final String? error;

  String get connectAddress => '$localIp:$port';

  StandaloneServerState copyWith({
    bool? isSupported,
    bool? isRunning,
    StandaloneEngineType? engineType,
    String? serverName,
    String? motd,
    String? localIp,
    int? port,
    String? protocol,
    int? maxPlayers,
    String? mcVersion,
    String? modLoader,
    String? javaVersion,
    int? pingCount,
    int? activeConnections,
    List<String>? logs,
    String? error,
    bool clearError = false,
  }) {
    return StandaloneServerState(
      isSupported: isSupported ?? this.isSupported,
      isRunning: isRunning ?? this.isRunning,
      engineType: engineType ?? this.engineType,
      serverName: serverName ?? this.serverName,
      motd: motd ?? this.motd,
      localIp: localIp ?? this.localIp,
      port: port ?? this.port,
      protocol: protocol ?? this.protocol,
      maxPlayers: maxPlayers ?? this.maxPlayers,
      mcVersion: mcVersion ?? this.mcVersion,
      modLoader: modLoader ?? this.modLoader,
      javaVersion: javaVersion ?? this.javaVersion,
      pingCount: pingCount ?? this.pingCount,
      activeConnections: activeConnections ?? this.activeConnections,
      logs: logs ?? this.logs,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Web stub for [StandaloneGameServer] where raw TCP/UDP sockets are unavailable.
class StandaloneGameServer {
  final StreamController<StandaloneServerState> _controller =
      StreamController<StandaloneServerState>.broadcast();

  StandaloneServerState _state = const StandaloneServerState(
    isSupported: false,
    isRunning: false,
  );

  bool get isSupported => false;
  StandaloneServerState get currentState => _state;
  Stream<StandaloneServerState> get stateStream => _controller.stream;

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
    _state = _state.copyWith(
      engineType: engineType,
      serverName: serverName,
      motd: motd,
      port: port,
      maxPlayers: maxPlayers,
      mcVersion: mcVersion,
      modLoader: modLoader,
      javaVersion: javaVersion,
      isRunning: false,
      error: 'Webブラウザ環境ではTCP/UDPゲームサーバーを直接起動できません。',
    );
    if (!_controller.isClosed) _controller.add(_state);
    return _state;
  }

  Future<void> stop() async {
    _state = _state.copyWith(isRunning: false, clearError: true);
    if (!_controller.isClosed) _controller.add(_state);
  }

  void updateMotd(String motd) {
    _state = _state.copyWith(motd: motd);
    if (!_controller.isClosed) _controller.add(_state);
  }

  void updateMaxPlayers(int maxPlayers) {
    _state = _state.copyWith(maxPlayers: maxPlayers);
    if (!_controller.isClosed) _controller.add(_state);
  }

  void dispose() {
    _controller.close();
  }
}
