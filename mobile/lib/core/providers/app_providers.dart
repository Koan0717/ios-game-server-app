import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../services/android_background_bridge.dart';
import '../services/api_client.dart';
import '../services/demo_backend_service.dart';
import '../services/external_endpoint_monitor.dart';
import '../services/external_tunnel_client.dart';
import '../services/game_server_repository.dart';
import '../services/local_lan_server.dart';
import '../services/standalone_game_server.dart';
import '../services/storage_service.dart';
import '../services/upnp_port_mapper.dart';

/// SharedPreferences-backed persistence provider.
/// Overridden in `main.dart` with an initialized [StorageService].
final storageServiceProvider = Provider<StorageService>((ref) {
  return StorageService.inMemory();
});

/// Current app mode (`demo` or `remote`), persisted via [StorageService].
final appModeProvider = NotifierProvider<AppModeNotifier, AppMode>(
  AppModeNotifier.new,
);

class AppModeNotifier extends Notifier<AppMode> {
  @override
  AppMode build() {
    return ref.watch(storageServiceProvider).getAppMode();
  }

  Future<void> setMode(AppMode mode) async {
    state = mode;
    await ref.read(storageServiceProvider).setAppMode(mode);
  }
}

/// Persisted JWT token kept independent from [repositoryProvider] to avoid rebuild loops on login.
final authTokenProvider = NotifierProvider<AuthTokenNotifier, String?>(
  AuthTokenNotifier.new,
);

class AuthTokenNotifier extends Notifier<String?> {
  @override
  String? build() {
    return ref.watch(storageServiceProvider).getToken();
  }

  Future<void> setToken(String? token) async {
    final normalized = (token != null && token.isNotEmpty) ? token : null;
    state = normalized;
    await ref.read(storageServiceProvider).setToken(normalized);
  }
}

/// Selected host ID, persisted via [StorageService].
final activeHostIdProvider = NotifierProvider<ActiveHostIdNotifier, String?>(
  ActiveHostIdNotifier.new,
);

class ActiveHostIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    return ref.watch(storageServiceProvider).getActiveHostId();
  }

  Future<void> setActiveHostId(String? hostId) async {
    state = (hostId != null && hostId.isNotEmpty) ? hostId : null;
    await ref.read(storageServiceProvider).setActiveHostId(state);
  }
}

/// Active remote backend base URL, persisted via [StorageService].
final activeBaseUrlProvider = NotifierProvider<ActiveBaseUrlNotifier, String>(
  ActiveBaseUrlNotifier.new,
);

class ActiveBaseUrlNotifier extends Notifier<String> {
  @override
  String build() {
    return ref.watch(storageServiceProvider).getActiveBaseUrl();
  }

  Future<void> setBaseUrl(String baseUrl) async {
    final normalized = RemoteGameServerRepository.normalizeBaseUrl(baseUrl);
    state = normalized;
    await ref.read(storageServiceProvider).setActiveBaseUrl(normalized);
  }
}

/// Default Auto-Sleep configuration persisted in [StorageService].
final defaultAutoSleepProvider =
    NotifierProvider<DefaultAutoSleepNotifier, AutoSleepConfig>(
      DefaultAutoSleepNotifier.new,
    );

class DefaultAutoSleepNotifier extends Notifier<AutoSleepConfig> {
  @override
  AutoSleepConfig build() {
    return ref.watch(storageServiceProvider).getDefaultAutoSleep();
  }

  Future<void> update(AutoSleepConfig config) async {
    state = config;
    await ref.read(storageServiceProvider).setDefaultAutoSleep(config);
  }
}

/// Active [GameServerRepository] switching cleanly between Demo and Remote backends.
final repositoryProvider = Provider<GameServerRepository>((ref) {
  final mode = ref.watch(appModeProvider);
  final baseUrl = ref.watch(activeBaseUrlProvider);
  final initialToken = ref.read(authTokenProvider);

  final GameServerRepository repo = mode == AppMode.demo
      ? DemoGameServerRepository(token: initialToken)
      : RemoteGameServerRepository(baseUrl: baseUrl, token: initialToken);

  ref.listen<String?>(authTokenProvider, (_, next) {
    repo.setToken(next);
  });

  ref.onDispose(repo.dispose);
  return repo;
});

/// Current backend health snapshot.
final healthProvider = FutureProvider<HealthStatus>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.getHealth();
});

/// Authentication state (`UserProfile?`) with login, register, logout, and refresh actions.
final authProvider = AsyncNotifierProvider<AuthNotifier, UserProfile?>(
  AuthNotifier.new,
);

class AuthNotifier extends AsyncNotifier<UserProfile?> {
  @override
  Future<UserProfile?> build() async {
    final mode = ref.watch(appModeProvider);
    final repo = ref.watch(repositoryProvider);
    if (mode == AppMode.demo) {
      return repo.getMe();
    }
    final token = ref.read(authTokenProvider);
    if (token == null || token.isEmpty) {
      return null;
    }
    try {
      return await repo.getMe();
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        return null;
      }
      rethrow;
    }
  }

  Future<UserProfile> login(String email, String password) async {
    state = const AsyncLoading();
    try {
      final repo = ref.read(repositoryProvider);
      final session = await repo.login(email: email, password: password);
      await ref.read(authTokenProvider.notifier).setToken(session.token);
      await ref.read(storageServiceProvider).setUserProfile(session.user);
      state = AsyncData(session.user);
      ref.invalidate(hostsProvider);
      ref.invalidate(serversProvider);
      return session.user;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<UserProfile> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    state = const AsyncLoading();
    try {
      final repo = ref.read(repositoryProvider);
      final session = await repo.register(
        email: email,
        password: password,
        displayName: displayName,
      );
      await ref.read(authTokenProvider.notifier).setToken(session.token);
      await ref.read(storageServiceProvider).setUserProfile(session.user);
      state = AsyncData(session.user);
      ref.invalidate(hostsProvider);
      ref.invalidate(serversProvider);
      return session.user;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<void> logout() async {
    ref.read(repositoryProvider).setToken(null);
    await ref.read(authTokenProvider.notifier).setToken(null);
    await ref.read(storageServiceProvider).clearAuth();
    state = const AsyncData(null);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(build);
  }
}

/// Managed host nodes with CRUD and ping actions.
final hostsProvider = AsyncNotifierProvider<HostsNotifier, List<HostNode>>(
  HostsNotifier.new,
);

class HostsNotifier extends AsyncNotifier<List<HostNode>> {
  @override
  Future<List<HostNode>> build() async {
    final repo = ref.watch(repositoryProvider);
    final mode = ref.watch(appModeProvider);
    final token = ref.watch(authTokenProvider);
    if (mode == AppMode.remote && (token == null || token.isEmpty)) {
      return ref.read(storageServiceProvider).getCustomHosts();
    }
    return repo.listHosts();
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listHosts(),
    );
  }

  Future<HostNode> addHost({
    required String name,
    required String baseUrl,
    String apiKey = '',
    String region = '',
    List<String> tags = const [],
  }) async {
    final host = await ref.read(repositoryProvider).createHost(
      name: name,
      baseUrl: baseUrl,
      apiKey: apiKey,
      region: region,
      tags: tags,
    );
    final current = state.value ?? const <HostNode>[];
    final next = [...current, host];
    state = AsyncData(next);
    await ref.read(storageServiceProvider).setCustomHosts(next);
    return host;
  }

  Future<HostNode> updateHost(
    String id, {
    String? name,
    String? baseUrl,
    String? apiKey,
    String? region,
    List<String>? tags,
  }) async {
    final updated = await ref.read(repositoryProvider).updateHost(
      id,
      name: name,
      baseUrl: baseUrl,
      apiKey: apiKey,
      region: region,
      tags: tags,
    );
    final current = state.value ?? const <HostNode>[];
    final next = current.map((h) => h.id == id ? updated : h).toList();
    state = AsyncData(next);
    await ref.read(storageServiceProvider).setCustomHosts(next);
    return updated;
  }

  Future<void> deleteHost(String id) async {
    await ref.read(repositoryProvider).deleteHost(id);
    final current = state.value ?? const <HostNode>[];
    final next = current.where((h) => h.id != id).toList();
    state = AsyncData(next);
    await ref.read(storageServiceProvider).setCustomHosts(next);
    if (ref.read(activeHostIdProvider) == id) {
      await ref
          .read(activeHostIdProvider.notifier)
          .setActiveHostId(next.isNotEmpty ? next.first.id : null);
    }
  }

  Future<HostPingResult> pingHost(String id) async {
    final result = await ref.read(repositoryProvider).pingHost(id);
    final current = state.value ?? const <HostNode>[];
    final next = current.map((h) {
      if (h.id != id) return h;
      return h.copyWith(
        status: result.reachable ? 'online' : 'offline',
        latencyMs: result.latencyMs,
        dockerAvailable: result.dockerAvailable,
      );
    }).toList();
    state = AsyncData(next);
    return result;
  }

  Future<void> pingAll() async {
    final current = state.value ?? const <HostNode>[];
    for (final host in current) {
      try {
        await pingHost(host.id);
      } catch (_) {}
    }
  }
}

/// Currently selected [HostNode], falling back to the first available host.
final activeHostProvider = Provider<HostNode?>((ref) {
  final hosts = ref.watch(hostsProvider).value ?? const <HostNode>[];
  if (hosts.isEmpty) return null;
  final activeId = ref.watch(activeHostIdProvider);
  if (activeId != null) {
    for (final host in hosts) {
      if (host.id == activeId) return host;
    }
  }
  return hosts.first;
});

/// Available game server templates (all 8 canonical templates).
final templatesProvider = FutureProvider<List<GameTemplate>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.listTemplates();
});

/// Managed game servers list with lifecycle actions.
final serversProvider =
    AsyncNotifierProvider<ServersNotifier, List<GameServer>>(
      ServersNotifier.new,
    );

class ServersNotifier extends AsyncNotifier<List<GameServer>> {
  @override
  Future<List<GameServer>> build() async {
    final repo = ref.watch(repositoryProvider);
    final mode = ref.watch(appModeProvider);
    final token = ref.watch(authTokenProvider);
    if (mode == AppMode.remote && (token == null || token.isEmpty)) {
      return const [];
    }
    return repo.listServers();
  }

  Future<void> refresh({
    String? hostId,
    String? status,
    String? templateId,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listServers(
        hostId: hostId,
        status: status,
        templateId: templateId,
      ),
    );
  }

  void applyUpdatedServer(GameServer updated) {
    final current = state.value;
    if (current == null) return;
    final exists = current.any((s) => s.id == updated.id);
    if (exists) {
      state = AsyncData(
        current.map((s) => s.id == updated.id ? updated : s).toList(),
      );
    } else {
      state = AsyncData([updated, ...current]);
    }
  }

  Future<GameServer> createServer(CreateServerRequest request) async {
    final created = await ref.read(repositoryProvider).createServer(request);
    applyUpdatedServer(created);
    return created;
  }

  Future<void> deleteServer(String id) async {
    await ref.read(repositoryProvider).deleteServer(id);
    final current = state.value ?? const <GameServer>[];
    state = AsyncData(current.where((s) => s.id != id).toList());
  }

  Future<GameServer> startServer(String id) async {
    final updated = await ref.read(repositoryProvider).startServer(id);
    applyUpdatedServer(updated);
    return updated;
  }

  Future<GameServer> stopServer(String id) async {
    final updated = await ref.read(repositoryProvider).stopServer(id);
    applyUpdatedServer(updated);
    return updated;
  }

  Future<GameServer> restartServer(String id) async {
    final updated = await ref.read(repositoryProvider).restartServer(id);
    applyUpdatedServer(updated);
    return updated;
  }
}

/// Detail provider for a single server by ID, syncing mutations back to [serversProvider].
final serverDetailProvider =
    AsyncNotifierProvider.family<ServerDetailNotifier, GameServer, String>(
      ServerDetailNotifier.new,
    );

class ServerDetailNotifier extends AsyncNotifier<GameServer> {
  ServerDetailNotifier(this.serverId);

  final String serverId;

  @override
  Future<GameServer> build() async {
    final repo = ref.watch(repositoryProvider);
    return repo.getServer(serverId);
  }

  void _sync(GameServer updated) {
    state = AsyncData(updated);
    ref.read(serversProvider.notifier).applyUpdatedServer(updated);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    final result = await AsyncValue.guard(
      () => ref.read(repositoryProvider).getServer(serverId),
    );
    state = result;
    final server = result.value;
    if (server != null) {
      ref.read(serversProvider.notifier).applyUpdatedServer(server);
    }
  }

  Future<GameServer> start() async {
    final updated = await ref.read(repositoryProvider).startServer(serverId);
    _sync(updated);
    return updated;
  }

  Future<GameServer> stop() async {
    final updated = await ref.read(repositoryProvider).stopServer(serverId);
    _sync(updated);
    return updated;
  }

  Future<GameServer> restart() async {
    final updated = await ref.read(repositoryProvider).restartServer(serverId);
    _sync(updated);
    return updated;
  }

  Future<UpdateConfigResult> updateConfig(ServerConfig config) async {
    final result = await ref
        .read(repositoryProvider)
        .updateConfig(serverId, config);
    _sync(result.server);
    return result;
  }

  Future<CommandResult> sendCommand(String command) async {
    final result = await ref
        .read(repositoryProvider)
        .sendCommand(serverId, command);
    final refreshed = await ref.read(repositoryProvider).getServer(serverId);
    _sync(refreshed);
    return result;
  }

  Future<void> delete() async {
    await ref.read(serversProvider.notifier).deleteServer(serverId);
  }
}

/// Metrics snapshot provider for a given server ID.
final serverMetricsProvider =
    FutureProvider.family<ServerMetricsSnapshot, String>((ref, serverId) {
      final repo = ref.watch(repositoryProvider);
      return repo.getMetrics(serverId);
    });

/// Recent logs provider for a given server ID.
final serverLogsProvider =
    FutureProvider.family<List<ConsoleLogEntry>, String>((ref, serverId) {
      final repo = ref.watch(repositoryProvider);
      return repo.getLogs(serverId, tail: 100);
    });

/// Live console stream (log, metrics, status) for a given server ID.
final serverConsoleStreamProvider =
    StreamProvider.autoDispose.family<ConsoleStreamEvent, String>(
      (ref, serverId) {
        final repo = ref.watch(repositoryProvider);
        return repo.consoleStream(serverId);
      },
    );

/// Backup management provider for a given server ID.
final serverBackupsProvider = AsyncNotifierProvider.family<
  ServerBackupsNotifier,
  List<BackupRecord>,
  String
>(ServerBackupsNotifier.new);

class ServerBackupsNotifier extends AsyncNotifier<List<BackupRecord>> {
  ServerBackupsNotifier(this.serverId);

  final String serverId;

  @override
  Future<List<BackupRecord>> build() async {
    final repo = ref.watch(repositoryProvider);
    return repo.listBackups(serverId);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listBackups(serverId),
    );
  }

  Future<BackupRecord> createBackup({String? label}) async {
    final record = await ref
        .read(repositoryProvider)
        .createBackup(serverId, label: label);
    final current = state.value ?? const <BackupRecord>[];
    state = AsyncData([record, ...current]);
    return record;
  }

  Future<BackupRestoreResult> restoreBackup(String backupId) async {
    final result = await ref
        .read(repositoryProvider)
        .restoreBackup(serverId, backupId);
    ref.read(serversProvider.notifier).applyUpdatedServer(result.server);
    return result;
  }

  Future<void> deleteBackup(String backupId) async {
    await ref.read(repositoryProvider).deleteBackup(serverId, backupId);
    final current = state.value ?? const <BackupRecord>[];
    state = AsyncData(current.where((b) => b.id != backupId).toList());
  }
}

/// On-device LAN Room Server provider (real HTTP+WS server on IO, stub on Web).
final localLanServerProvider =
    NotifierProvider<LocalLanServerNotifier, LanRoomState>(
      LocalLanServerNotifier.new,
    );

class LocalLanServerNotifier extends Notifier<LanRoomState> {
  LocalLanServer? _server;
  StreamSubscription<LanRoomState>? _sub;

  @override
  LanRoomState build() {
    final server = LocalLanServer();
    _server = server;
    _sub = server.stateStream.listen((next) {
      state = next;
    });

    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
      _server?.dispose();
      _server = null;
    });

    return server.currentState;
  }

  Future<LanRoomState> startRoom({
    required String serverName,
    String hostName = 'Host',
    int port = 0,
  }) async {
    final server = _server ?? LocalLanServer();
    _server = server;
    final next = await server.start(
      serverName: serverName,
      hostName: hostName,
      port: port,
    );
    state = next;
    if (next.isRunning) {
      unawaited(
        AndroidBackgroundBridge.startForegroundService(
          title: 'GameForge LANルーム稼働中',
          text: '${next.serverName} (${next.hostAddress} / コード: ${next.roomCode})',
        ),
      );
    }
    return next;
  }

  Future<void> stopRoom() async {
    await _server?.stop();
    if (!ref.read(standaloneGameServerProvider).isRunning) {
      unawaited(AndroidBackgroundBridge.stopForegroundService());
    }
  }

  Future<void> sendChat(String sender, String text) async {
    await _server?.sendChat(sender, text);
  }

  Future<void> toggleReady(String playerId) async {
    await _server?.toggleReady(playerId);
  }

  Future<void> startGame() async {
    await _server?.startGame();
  }

  Future<void> resetGame() async {
    await _server?.resetGame();
  }

  Future<LanLoopbackPlayer> connectLoopbackTestPlayer(String name) async {
    final server = _server;
    if (server == null) {
      throw StateError('LANルームサーバーが初期化されていません。');
    }
    return server.connectLoopbackTestPlayer(name);
  }
}

/// Active bottom navigation tab index inside [HomeShell].
final selectedHomeTabProvider = NotifierProvider<SelectedHomeTabNotifier, int>(
  SelectedHomeTabNotifier.new,
);

class SelectedHomeTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) {
    state = index;
  }
}

/// Android/device runtime capabilities for standalone on-device hosting.
final androidCapabilitiesProvider = FutureProvider<DeviceServerCapabilities>((
  ref,
) {
  return AndroidBackgroundBridge.getCapabilities();
});

/// On-device standalone Minecraft Java (TCP SLP) / Bedrock (UDP RakNet) server.
final standaloneGameServerProvider =
    NotifierProvider<StandaloneGameServerNotifier, StandaloneServerState>(
      StandaloneGameServerNotifier.new,
    );

class StandaloneGameServerNotifier extends Notifier<StandaloneServerState> {
  StandaloneGameServer? _server;
  StreamSubscription<StandaloneServerState>? _sub;

  @override
  StandaloneServerState build() {
    final server = StandaloneGameServer();
    _server = server;
    _sub = server.stateStream.listen((next) {
      state = next;
    });
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
      _server?.dispose();
      _server = null;
    });
    return server.currentState;
  }

  Future<StandaloneServerState> startServer({
    required StandaloneEngineType engineType,
    required String serverName,
    required String motd,
    required int port,
    int maxPlayers = 10,
  }) async {
    final server = _server ?? StandaloneGameServer();
    _server = server;
    final next = await server.start(
      engineType: engineType,
      serverName: serverName,
      motd: motd,
      port: port,
      maxPlayers: maxPlayers,
    );
    state = next;
    if (next.isRunning) {
      final proto = next.protocol.toUpperCase();
      unawaited(
        AndroidBackgroundBridge.startForegroundService(
          title: 'GameForge 端末サーバー稼働中',
          text: '${next.serverName} (${next.connectAddress} / $proto)',
        ),
      );
    }
    return next;
  }

  Future<void> stopServer() async {
    await _server?.stop();
    if (!ref.read(localLanServerProvider).isRunning) {
      unawaited(AndroidBackgroundBridge.stopForegroundService());
    }
  }
}

/// Outbound WebSocket reverse tunnel exposing local device servers over internet.
final externalTunnelProvider =
    NotifierProvider<ExternalTunnelNotifier, ExternalTunnelState>(
      ExternalTunnelNotifier.new,
    );

class ExternalTunnelNotifier extends Notifier<ExternalTunnelState> {
  ExternalTunnelClient? _client;
  StreamSubscription<ExternalTunnelState>? _sub;

  @override
  ExternalTunnelState build() {
    final client = ExternalTunnelClient();
    _client = client;
    _sub = client.stateStream.listen((next) {
      state = next;
    });
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
      _client?.dispose();
      _client = null;
    });
    return client.currentState;
  }

  Future<ExternalTunnelState> connect({
    required String relayBaseUrl,
    required String serverName,
    required String protocol,
    required int localPort,
    String roomCode = '',
    bool enableTcp = false,
  }) async {
    final client = _client ?? ExternalTunnelClient();
    _client = client;
    final next = await client.connect(
      relayBaseUrl: relayBaseUrl,
      serverName: serverName,
      protocol: protocol,
      localPort: localPort,
      roomCode: roomCode,
      enableTcp: enableTcp,
    );
    state = next;
    return next;
  }

  Future<void> disconnect() async {
    await _client?.disconnect();
  }
}

/// UPnP IGD router auto port-forwarding controller for home Wi-Fi networks.
final upnpPortMapperProvider =
    NotifierProvider<UpnpPortMapperNotifier, UpnpMappingState>(
      UpnpPortMapperNotifier.new,
    );

class UpnpPortMapperNotifier extends Notifier<UpnpMappingState> {
  UpnpPortMapper? _mapper;
  StreamSubscription<UpnpMappingState>? _sub;

  @override
  UpnpMappingState build() {
    final mapper = UpnpPortMapper();
    _mapper = mapper;
    _sub = mapper.stateStream.listen((next) {
      state = next;
    });
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
      _mapper?.dispose();
      _mapper = null;
    });
    return mapper.currentState;
  }

  Future<UpnpMappingState> mapPort({
    required int internalPort,
    int? externalPort,
    String protocol = 'TCP',
    String description = 'GameForge',
  }) async {
    final mapper = _mapper ?? UpnpPortMapper();
    _mapper = mapper;
    final next = await mapper.mapPort(
      internalPort: internalPort,
      externalPort: externalPort,
      protocol: protocol,
      description: description,
    );
    state = next;
    return next;
  }

  Future<void> unmapPort() async {
    await _mapper?.unmapPort();
  }
}

/// Aggregated state for external provider endpoints (playit.gg, Tailscale, Cloudflare, custom).
class ExternalEndpointsState {
  const ExternalEndpointsState({
    this.endpoints = const [],
    this.tailscaleIp,
    this.isCheckingAll = false,
  });

  final List<ExternalEndpoint> endpoints;
  final String? tailscaleIp;
  final bool isCheckingAll;

  int get onlineCount => endpoints
      .where((e) => e.status == ExternalEndpointStatus.online)
      .length;

  int get offlineCount => endpoints
      .where((e) => e.status == ExternalEndpointStatus.offline)
      .length;

  ExternalEndpointsState copyWith({
    List<ExternalEndpoint>? endpoints,
    String? tailscaleIp,
    bool clearTailscaleIp = false,
    bool? isCheckingAll,
  }) {
    return ExternalEndpointsState(
      endpoints: endpoints ?? this.endpoints,
      tailscaleIp: clearTailscaleIp ? null : (tailscaleIp ?? this.tailscaleIp),
      isCheckingAll: isCheckingAll ?? this.isCheckingAll,
    );
  }
}

final externalEndpointsProvider =
    NotifierProvider<ExternalEndpointsNotifier, ExternalEndpointsState>(
      ExternalEndpointsNotifier.new,
    );

class ExternalEndpointsNotifier extends Notifier<ExternalEndpointsState> {
  final ExternalEndpointMonitor _monitor = ExternalEndpointMonitor();
  int _seq = 1;

  static const String _demoPlayitAddress = 'demo-craft.gl.joinmc.link.example:25565';
  static const String _demoTailscaleAddress = '100.82.14.9.example:19132';

  static List<ExternalEndpoint> _demoSamples() {
    final now = DateTime.now().toUtc();
    return [
      ExternalEndpoint(
        id: 'ext_demo_playit',
        provider: ExternalProviderType.playit,
        label: 'マイクラ Java (playit.gg サンプル)',
        address: _demoPlayitAddress,
        protocol: 'mc-java',
        status: ExternalEndpointStatus.online,
        latencyMs: 28,
        detail: '1.21.4 (GameForge) • サバイバル鯖',
        lastCheckedAt: now,
      ),
      ExternalEndpoint(
        id: 'ext_demo_tailscale',
        provider: ExternalProviderType.tailscale,
        label: 'フレンド限定 VPN (Tailscale サンプル)',
        address: _demoTailscaleAddress,
        protocol: 'mc-bedrock',
        status: ExternalEndpointStatus.online,
        latencyMs: 16,
        detail: 'v1.21.50 • Bedrock Mobile (2/8)',
        lastCheckedAt: now,
      ),
    ];
  }

  @override
  ExternalEndpointsState build() {
    final mode = ref.watch(appModeProvider);
    final storage = ref.watch(storageServiceProvider);
    final saved = storage.getExternalEndpoints();
    final initial = saved.isNotEmpty
        ? saved
        : (mode == AppMode.demo ? _demoSamples() : const <ExternalEndpoint>[]);

    Future.microtask(refreshTailscale);
    return ExternalEndpointsState(endpoints: initial);
  }

  Future<void> refreshTailscale() async {
    final ip = await _monitor.detectTailscaleIp();
    if (ip != state.tailscaleIp) {
      state = state.copyWith(
        tailscaleIp: ip,
        clearTailscaleIp: ip == null,
      );
    }
  }

  Future<void> _persist(List<ExternalEndpoint> list) async {
    await ref.read(storageServiceProvider).setExternalEndpoints(list);
  }

  Future<ExternalEndpoint> addEndpoint({
    required ExternalProviderType provider,
    required String label,
    required String address,
    required String protocol,
  }) async {
    final ep = ExternalEndpoint(
      id: 'ext_${DateTime.now().microsecondsSinceEpoch}_${_seq++}',
      provider: provider,
      label: label.trim().isEmpty ? provider.label : label.trim(),
      address: address.trim(),
      protocol: protocol,
      status: ExternalEndpointStatus.unknown,
    );
    final next = [ep, ...state.endpoints];
    state = state.copyWith(endpoints: next);
    await _persist(next);
    return checkEndpoint(ep.id);
  }

  Future<void> removeEndpoint(String id) async {
    final next = state.endpoints.where((e) => e.id != id).toList();
    state = state.copyWith(endpoints: next);
    await _persist(next);
  }

  Future<ExternalEndpoint> checkEndpoint(String id) async {
    final idx = state.endpoints.indexWhere((e) => e.id == id);
    if (idx < 0) {
      throw StateError('エンドポイントが見つかりません: $id');
    }
    final target = state.endpoints[idx];
    final checkingList = [...state.endpoints];
    checkingList[idx] = target.copyWith(
      status: ExternalEndpointStatus.checking,
      clearError: true,
    );
    state = state.copyWith(endpoints: checkingList);

    final isDemoSample = target.address == _demoPlayitAddress ||
        target.address == _demoTailscaleAddress;

    ExternalEndpoint result;
    if (isDemoSample) {
      final isPlayit = target.provider == ExternalProviderType.playit;
      result = target.copyWith(
        status: ExternalEndpointStatus.online,
        latencyMs: isPlayit ? 26 + (_seq++ % 9) : 14 + (_seq++ % 6),
        detail: isPlayit
            ? '1.21.4 (GameForge) • サバイバル鯖'
            : 'v1.21.50 • Bedrock Mobile (2/8)',
        clearError: true,
        lastCheckedAt: DateTime.now().toUtc(),
      );
    } else {
      result = await _monitor.probe(target);
    }

    final updatedList = state.endpoints
        .map((e) => e.id == id ? result : e)
        .toList();
    state = state.copyWith(endpoints: updatedList);
    await _persist(updatedList);
    return result;
  }

  Future<void> checkAll() async {
    if (state.isCheckingAll || state.endpoints.isEmpty) {
      await refreshTailscale();
      return;
    }
    state = state.copyWith(isCheckingAll: true);
    try {
      await refreshTailscale();
      final ids = state.endpoints.map((e) => e.id).toList();
      for (final id in ids) {
        await checkEndpoint(id);
      }
    } finally {
      state = state.copyWith(isCheckingAll: false);
    }
  }
}
