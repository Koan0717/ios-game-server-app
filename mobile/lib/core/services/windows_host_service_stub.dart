import 'dart:async';

import '../models/minecraft_presets.dart';

/// Detected PC hardware specs and Java runtimes for Windows Server Studio.
class WindowsSystemInfo {
  const WindowsSystemInfo({
    required this.osName,
    required this.cpuCores,
    required this.totalMemoryMb,
    required this.freeMemoryMb,
    this.detectedJavas = const [],
    this.hostname = '',
    this.lanIps = const [],
    this.tailscaleIp = '',
    required this.defaultServerRoot,
    required this.isWindows,
    required this.supportsLocalFiles,
  });

  final String osName;
  final int cpuCores;
  final int totalMemoryMb;
  final int freeMemoryMb;
  final List<String> detectedJavas;
  final String hostname;
  final List<String> lanIps;
  final String tailscaleIp;
  final String defaultServerRoot;
  final bool isWindows;
  final bool supportsLocalFiles;

  int get usedMemoryMb =>
      (totalMemoryMb - freeMemoryMb).clamp(0, totalMemoryMb);

  double get memoryUsageRatio =>
      totalMemoryMb > 0 ? (usedMemoryMb / totalMemoryMb).clamp(0.0, 1.0) : 0.0;
}

/// Configuration for building and launching a local Windows Java/MOD game server.
class WindowsLocalServerConfig {
  const WindowsLocalServerConfig({
    this.serverName = 'GameForge Windows Server',
    this.serverDir = r'C:\GameForgeServers\survival',
    this.modLoader = MinecraftModLoader.neoforge,
    this.mcVersion = '1.21.1',
    this.javaVersion = JavaRuntimeVersion.java21,
    this.loaderVersion = '',
    this.modrinthSlugs = '',
    this.javaPath = 'java',
    this.port = 25565,
    this.maxPlayers = 16,
    this.memoryMinMb = 2048,
    this.memoryMaxMb = 4096,
    this.cpuCoresLimit = 4,
    this.useAikarFlags = true,
  });

  final String serverName;
  final String serverDir;
  final MinecraftModLoader modLoader;
  final String mcVersion;
  final JavaRuntimeVersion javaVersion;
  final String loaderVersion;
  final String modrinthSlugs;
  final String javaPath;
  final int port;
  final int maxPlayers;
  final int memoryMinMb;
  final int memoryMaxMb;
  final int cpuCoresLimit;
  final bool useAikarFlags;

  WindowsLocalServerConfig copyWith({
    String? serverName,
    String? serverDir,
    MinecraftModLoader? modLoader,
    String? mcVersion,
    JavaRuntimeVersion? javaVersion,
    String? loaderVersion,
    String? modrinthSlugs,
    String? javaPath,
    int? port,
    int? maxPlayers,
    int? memoryMinMb,
    int? memoryMaxMb,
    int? cpuCoresLimit,
    bool? useAikarFlags,
  }) {
    return WindowsLocalServerConfig(
      serverName: serverName ?? this.serverName,
      serverDir: serverDir ?? this.serverDir,
      modLoader: modLoader ?? this.modLoader,
      mcVersion: mcVersion ?? this.mcVersion,
      javaVersion: javaVersion ?? this.javaVersion,
      loaderVersion: loaderVersion ?? this.loaderVersion,
      modrinthSlugs: modrinthSlugs ?? this.modrinthSlugs,
      javaPath: javaPath ?? this.javaPath,
      port: port ?? this.port,
      maxPlayers: maxPlayers ?? this.maxPlayers,
      memoryMinMb: memoryMinMb ?? this.memoryMinMb,
      memoryMaxMb: memoryMaxMb ?? this.memoryMaxMb,
      cpuCoresLimit: cpuCoresLimit ?? this.cpuCoresLimit,
      useAikarFlags: useAikarFlags ?? this.useAikarFlags,
    );
  }
}

/// Live state snapshot for the Windows local server builder & runner.
class WindowsLocalServerState {
  const WindowsLocalServerState({
    required this.systemInfo,
    required this.config,
    this.isRunning = false,
    this.configGenerated = false,
    this.workspacePath = '',
    this.pid,
    this.logs = const [],
    this.error,
    this.syncedServerId,
    this.syncedServerName,
  });

  final WindowsSystemInfo systemInfo;
  final WindowsLocalServerConfig config;
  final bool isRunning;
  final bool configGenerated;
  final String workspacePath;
  final int? pid;
  final List<String> logs;
  final String? error;
  final String? syncedServerId;
  final String? syncedServerName;

  WindowsLocalServerState copyWith({
    WindowsSystemInfo? systemInfo,
    WindowsLocalServerConfig? config,
    bool? isRunning,
    bool? configGenerated,
    String? workspacePath,
    int? pid,
    bool clearPid = false,
    List<String>? logs,
    String? error,
    bool clearError = false,
    String? syncedServerId,
    String? syncedServerName,
  }) {
    return WindowsLocalServerState(
      systemInfo: systemInfo ?? this.systemInfo,
      config: config ?? this.config,
      isRunning: isRunning ?? this.isRunning,
      configGenerated: configGenerated ?? this.configGenerated,
      workspacePath: workspacePath ?? this.workspacePath,
      pid: clearPid ? null : (pid ?? this.pid),
      logs: logs ?? this.logs,
      error: clearError ? null : (error ?? this.error),
      syncedServerId: syncedServerId ?? this.syncedServerId,
      syncedServerName: syncedServerName ?? this.syncedServerName,
    );
  }
}

/// Web stub implementation of [WindowsHostService].
class WindowsHostService {
  final StreamController<String> _logController =
      StreamController<String>.broadcast();

  Stream<String> get logs => _logController.stream;
  bool get isRunning => false;
  int? get pid => null;

  Future<WindowsSystemInfo> inspectSystem() async {
    return const WindowsSystemInfo(
      osName: 'Web ブラウザ (プレビュー)',
      cpuCores: 8,
      totalMemoryMb: 16384,
      freeMemoryMb: 10240,
      detectedJavas: [],
      defaultServerRoot: r'C:\GameForgeServers',
      isWindows: false,
      supportsLocalFiles: false,
    );
  }

  Future<String> prepareWorkspace(WindowsLocalServerConfig cfg) async {
    _logController.add(
      '[プレビュー] start.bat / user_jvm_args.txt を生成できます（Web版ではディスク書き込み不可）',
    );
    return cfg.serverDir;
  }

  Future<bool> startLocalServer(WindowsLocalServerConfig cfg) async {
    _logController.add(
      '[プレビュー] ローカル起動は Windows 版 GameForge (.exe) で利用できます。',
    );
    return false;
  }

  Future<void> sendCommand(String command) async {
    _logController.add('> $command (プレビュー環境のため送信スキップ)');
  }

  Future<void> stopLocalServer() async {}

  Future<void> dispose() async {
    await _logController.close();
  }
}
