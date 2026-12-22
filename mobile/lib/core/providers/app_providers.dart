import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../services/android_background_bridge.dart';
import '../services/api_client.dart';
import '../services/demo_backend_service.dart';
import '../services/device_console_engine.dart';
import '../services/external_endpoint_monitor.dart';
import '../services/external_tunnel_client.dart';
import '../services/game_server_repository.dart';
import '../services/local_lan_server.dart';
import '../services/standalone_game_server.dart';
import '../services/storage_service.dart';
import '../services/upnp_port_mapper.dart';
import '../services/windows_host_service.dart';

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
      // Asks for POST_NOTIFICATIONS first so the foreground notification is visible.
      unawaited(
        AndroidBackgroundBridge.startForegroundServiceWithPermission(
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

  bool get whitelistEnabled => _server?.whitelistEnabled ?? false;

  List<String> get whitelist => _server?.whitelist ?? const [];

  void setWhitelistEnabled(bool enabled) {
    _server?.setWhitelistEnabled(enabled);
  }

  void addWhitelist(String name) {
    _server?.addWhitelist(name);
  }

  void removeWhitelist(String name) {
    _server?.removeWhitelist(name);
  }

  void renameRoom(String name) {
    _server?.renameRoom(name);
  }

  Future<bool> kickPlayer(String name) async {
    return await _server?.kickPlayer(name) ?? false;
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

/// Android/iOS device runtime capabilities & live telemetry snapshot.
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
    String mcVersion = '1.21.4',
    String modLoader = 'VANILLA',
    String javaVersion = '21',
  }) async {
    final server = _server ?? StandaloneGameServer();
    _server = server;
    final next = await server.start(
      engineType: engineType,
      serverName: serverName,
      motd: motd,
      port: port,
      maxPlayers: maxPlayers,
      mcVersion: mcVersion,
      modLoader: modLoader,
      javaVersion: javaVersion,
    );
    state = next;
    if (next.isRunning) {
      final proto = next.protocol.toUpperCase();
      unawaited(
        AndroidBackgroundBridge.startForegroundServiceWithPermission(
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

  void updateMotd(String motd) {
    _server?.updateMotd(motd);
    if (_server != null) state = _server!.currentState;
  }

  void updateMaxPlayers(int maxPlayers) {
    _server?.updateMaxPlayers(maxPlayers);
    if (_server != null) state = _server!.currentState;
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

/// Live refreshable hardware telemetry provider with keep-awake control.
final deviceTelemetryProvider =
    NotifierProvider<DeviceTelemetryNotifier, DeviceServerCapabilities>(
      DeviceTelemetryNotifier.new,
    );

class DeviceTelemetryNotifier extends Notifier<DeviceServerCapabilities> {
  @override
  DeviceServerCapabilities build() {
    final initial = ref.watch(androidCapabilitiesProvider).value;
    return initial ?? DeviceServerCapabilities.fallback();
  }

  Future<DeviceServerCapabilities> refresh() async {
    final fresh = await AndroidBackgroundBridge.getCapabilities();
    state = fresh;
    return fresh;
  }

  Future<bool> setKeepAwake(bool enabled) async {
    state = state.copyWith(keepAwakeEnabled: enabled);
    return AndroidBackgroundBridge.setKeepAwake(enabled);
  }
}

/// Interactive on-device server console dispatching real commands to LAN/MC/telemetry.
final deviceConsoleProvider =
    NotifierProvider<DeviceConsoleNotifier, DeviceConsoleState>(
      DeviceConsoleNotifier.new,
    );

class DeviceConsoleNotifier extends Notifier<DeviceConsoleState> {
  final DeviceConsoleLogBuilder _builder = DeviceConsoleLogBuilder();

  @override
  DeviceConsoleState build() {
    return DeviceConsoleState(logs: _builder.initialBanner());
  }

  void _append(String level, String message) {
    final nextLogs = [...state.logs, _builder.entry(level, message)];
    if (nextLogs.length > 250) {
      nextLogs.removeRange(0, nextLogs.length - 250);
    }
    state = state.copyWith(logs: nextLogs);
  }

  void clear() {
    state = state.copyWith(
      logs: [_builder.entry('system', 'コンソールログをクリアしました')],
    );
  }

  Future<void> executeCommand(String raw) async {
    final cmd = raw.trim();
    if (cmd.isEmpty) return;

    final nextHistory = [...state.history.where((h) => h != cmd), cmd];
    if (nextHistory.length > 50) {
      nextHistory.removeRange(0, nextHistory.length - 50);
    }
    state = state.copyWith(history: nextHistory);
    _append('cmd', '> $cmd');

    final parts = cmd.split(RegExp(r'\s+'));
    final verb = parts.first.toLowerCase();
    final argText = cmd.length > verb.length ? cmd.substring(verb.length).trim() : '';

    final lan = ref.read(localLanServerProvider);
    final lanCtrl = ref.read(localLanServerProvider.notifier);
    final mc = ref.read(standaloneGameServerProvider);
    final mcCtrl = ref.read(standaloneGameServerProvider.notifier);
    final caps = ref.read(deviceTelemetryProvider);
    final ext = ref.read(externalEndpointsProvider);
    final tunnel = ref.read(externalTunnelProvider);
    final upnp = ref.read(upnpPortMapperProvider);

    switch (verb) {
      case 'help':
        _append(
          'info',
          'コマンド一覧: help, status, ip, list, say <文>, motd <文>, maxplayers <数>, kick <名前>, whitelist <on|off|list|add 名前|remove 名前>, start-game, reset-game, stop, clear',
        );
        return;

      case 'clear':
        clear();
        return;

      case 'status':
        final tempParts = <String>[
          if (caps.cpuTempC != null) 'CPU ${caps.cpuTempC!.toStringAsFixed(1)}°C',
          if (caps.batteryTempC != null) '電池 ${caps.batteryTempC!.toStringAsFixed(1)}°C',
          if (caps.cpuTempC == null && caps.batteryTempC == null)
            '温度状態: ${caps.thermalLabel}',
        ];
        final ramText = caps.totalMemoryMb > 0
            ? '${(caps.usedMemoryMb / 1024).toStringAsFixed(1)}/${(caps.totalMemoryMb / 1024).toStringAsFixed(1)}GB'
            : '取得不可';
        final storageText = caps.storageTotalGb > 0
            ? '${caps.storageFreeGb.toStringAsFixed(1)}/${caps.storageTotalGb.toStringAsFixed(1)}GB 空き'
            : '取得不可';
        _append(
          'info',
          '端末: ${caps.model} | CPU: ${caps.cpuPercent.toStringAsFixed(1)}% (${caps.cpuCores}core) | ${tempParts.join(" ")} | RAM: $ramText | 容量: $storageText',
        );
        _append(
          'info',
          'LANルーム: ${lan.isRunning ? "稼働中 (${lan.hostAddress}, コード=${lan.roomCode}, ${lan.players.length}人)" : "停止中"} | MC端末: ${mc.isRunning ? "稼働中 (${mc.connectAddress}, MOTD=${mc.motd}, 最大${mc.maxPlayers}人)" : "停止中"}',
        );
        _append(
          'info',
          '外部接続: 登録OK ${ext.onlineCount}件 | リレー ${tunnel.isConnected ? "公開中" : "停止"} | UPnP ${upnp.isMapped ? "開放中" : "停止"} | Tailscale ${ext.tailscaleIp ?? "未検出"}',
        );
        return;

      case 'ip':
        if (lan.isRunning) {
          _append('info', 'LANルーム URL: ${lan.wsUrl} (コード: ${lan.roomCode})');
        }
        if (mc.isRunning) {
          _append('info', 'MC 端末アドレス: ${mc.connectAddress} (${mc.protocol.toUpperCase()})');
        }
        if (ext.tailscaleIp != null) {
          _append('info', 'Tailscale IP: ${ext.tailscaleIp}');
        }
        if (tunnel.isConnected && tunnel.primaryPublicAddress != null) {
          _append('info', 'リレー公開先: ${tunnel.primaryPublicAddress}');
        }
        if (upnp.isMapped && upnp.publicAddress != null) {
          _append('info', 'UPnP 公開先: ${upnp.publicAddress}');
        }
        if (!lan.isRunning && !mc.isRunning && ext.tailscaleIp == null) {
          _append('warn', '起動中の端末サーバーはありません');
        }
        return;

      case 'list':
        if (lan.isRunning) {
          final names = lan.players.map((p) => p.name).join(', ');
          _append('info', 'LANルーム参加者 (${lan.players.length}人): $names');
        } else {
          _append('info', 'LANルーム: 停止中');
        }
        if (mc.isRunning) {
          _append(
            'info',
            'MC端末 (${mc.protocol.toUpperCase()}): 接続中 ${mc.activeConnections}件 / Ping応答 ${mc.pingCount}回 / 最大${mc.maxPlayers}人',
          );
        }
        return;

      case 'say':
        if (argText.isEmpty) {
          _append('warn', '使い方: say <メッセージ>');
          return;
        }
        if (lan.isRunning) {
          await lanCtrl.sendChat('CONSOLE', argText);
          _append('info', 'LANルームへ送信しました: $argText');
        } else {
          _append('warn', 'LANルームが停止中のためチャット送信できません');
        }
        return;

      case 'motd':
        if (argText.isEmpty) {
          _append('info', '現在の MOTD: ${mc.motd} (変更: motd <テキスト>)');
          return;
        }
        mcCtrl.updateMotd(argText);
        lanCtrl.renameRoom(argText);
        _append('info', 'MOTD / ルーム名を「$argText」に更新しました');
        return;

      case 'maxplayers':
        final n = int.tryParse(argText);
        if (n == null || n < 1 || n > 500) {
          _append('warn', '使い方: maxplayers <1〜500の整数> (現在: ${mc.maxPlayers})');
          return;
        }
        mcCtrl.updateMaxPlayers(n);
        _append('info', '最大プレイヤー数を $n 人に更新しました');
        return;

      case 'kick':
        if (argText.isEmpty) {
          _append('warn', '使い方: kick <プレイヤー名>');
          return;
        }
        final kicked = await lanCtrl.kickPlayer(argText);
        if (kicked) {
          _append('info', '$argText をキックしました');
        } else {
          _append('warn', '該当プレイヤーが見つかりません（ホストはキック不可）: $argText');
        }
        return;

      case 'whitelist':
        if (parts.length < 2) {
          _append(
            'info',
            'ホワイトリスト: ${lanCtrl.whitelistEnabled ? "有効" : "無効"} (${lanCtrl.whitelist.length}人) — 使い方: whitelist <on|off|list|add 名前|remove 名前>',
          );
          return;
        }
        final sub = parts[1].toLowerCase();
        if (sub == 'on') {
          lanCtrl.setWhitelistEnabled(true);
          _append('info', 'ホワイトリストを有効にしました');
        } else if (sub == 'off') {
          lanCtrl.setWhitelistEnabled(false);
          _append('info', 'ホワイトリストを無効にしました');
        } else if (sub == 'list') {
          final names = lanCtrl.whitelist.isEmpty
              ? '(登録なし)'
              : lanCtrl.whitelist.join(', ');
          _append(
            'info',
            'ホワイトリスト [${lanCtrl.whitelistEnabled ? "有効" : "無効"}]: $names',
          );
        } else if (sub == 'add' && parts.length >= 3) {
          final name = parts.sublist(2).join(' ').trim();
          lanCtrl.addWhitelist(name);
          _append('info', 'ホワイトリストに $name を追加しました');
        } else if ((sub == 'remove' || sub == 'del') && parts.length >= 3) {
          final name = parts.sublist(2).join(' ').trim();
          lanCtrl.removeWhitelist(name);
          _append('info', 'ホワイトリストから $name を削除しました');
        } else {
          _append('warn', '使い方: whitelist <on|off|list|add 名前|remove 名前>');
        }
        return;

      case 'start-game':
        if (!lan.isRunning) {
          _append('warn', 'LANルームが停止中です');
          return;
        }
        await lanCtrl.startGame();
        _append('info', 'ゲーム開始イベントを送信しました');
        return;

      case 'reset-game':
        if (!lan.isRunning) {
          _append('warn', 'LANルームが停止中です');
          return;
        }
        await lanCtrl.resetGame();
        _append('info', 'ロビーを待機状態にリセットしました');
        return;

      case 'stop':
        var stoppedAny = false;
        if (lan.isRunning) {
          await lanCtrl.stopRoom();
          stoppedAny = true;
        }
        if (mc.isRunning) {
          await mcCtrl.stopServer();
          stoppedAny = true;
        }
        _append(
          stoppedAny ? 'system' : 'info',
          stoppedAny ? '稼働中の端末サーバーを停止しました' : '停止するサーバーがありません',
        );
        return;

      default:
        _append('warn', '不明なコマンド: "$verb" ("help" で一覧表示)');
    }
  }
}

/// Manages Windows dedicated desktop server studio state (RAM allocation, Java/MOD config, local launcher).
final windowsStudioProvider =
    NotifierProvider<WindowsStudioNotifier, WindowsLocalServerState>(
      WindowsStudioNotifier.new,
    );

class WindowsStudioNotifier extends Notifier<WindowsLocalServerState> {
  WindowsHostService? _service;
  StreamSubscription<String>? _logSub;

  @override
  WindowsLocalServerState build() {
    final service = WindowsHostService();
    _service = service;
    _logSub = service.logs.listen((line) {
      final nextLogs = [...state.logs, line];
      if (nextLogs.length > 200) {
        nextLogs.removeRange(0, nextLogs.length - 200);
      }
      state = state.copyWith(
        logs: nextLogs,
        isRunning: service.isRunning,
        pid: service.pid,
        clearPid: !service.isRunning,
      );
    });
    ref.onDispose(() {
      _logSub?.cancel();
      _logSub = null;
      _service?.dispose();
      _service = null;
    });
    Future.microtask(refreshSystem);
    return const WindowsLocalServerState(
      systemInfo: WindowsSystemInfo(
        osName: '検出中…',
        cpuCores: 8,
        totalMemoryMb: 16384,
        freeMemoryMb: 8192,
        defaultServerRoot: r'C:\GameForgeServers',
        isWindows: false,
        supportsLocalFiles: false,
      ),
      config: WindowsLocalServerConfig(),
    );
  }

  Future<void> refreshSystem() async {
    final svc = _service;
    if (svc == null) return;
    final info = await svc.inspectSystem();
    final currentDir = state.config.serverDir;
    final shouldUpdateRoot =
        currentDir == r'C:\GameForgeServers\survival' && !info.isWindows;
    state = state.copyWith(
      systemInfo: info,
      config: shouldUpdateRoot
          ? state.config.copyWith(serverDir: '${info.defaultServerRoot}/survival')
          : state.config,
    );
  }

  void updateConfig(WindowsLocalServerConfig next) {
    state = state.copyWith(config: next, clearError: true);
  }

  Future<String> prepareWorkspace() async {
    final svc = _service ?? WindowsHostService();
    _service = svc;
    final path = await svc.prepareWorkspace(state.config);
    state = state.copyWith(configGenerated: true, workspacePath: path);
    return path;
  }

  Future<bool> startServer() async {
    final svc = _service ?? WindowsHostService();
    _service = svc;
    final ok = await svc.startLocalServer(state.config);
    state = state.copyWith(
      isRunning: ok && svc.isRunning,
      pid: svc.pid,
      clearPid: !ok || !svc.isRunning,
      configGenerated: true,
    );
    return ok;
  }

  Future<void> sendCommand(String command) async {
    await _service?.sendCommand(command);
  }

  Future<void> stopServer() async {
    await _service?.stopLocalServer();
    state = state.copyWith(isRunning: false, clearPid: true);
  }

  /// Registers the currently configured Windows Studio server into the active
  /// backend (`serversProvider`) so iOS/Android can control it remotely.
  Future<GameServer> registerForRemoteControl({bool autoStart = false}) async {
    final cfg = state.config;
    final activeHost = ref.read(activeHostProvider);
    final envVars = <String, String>{
      'EULA': 'TRUE',
      'TYPE': cfg.modLoader.envValue,
      'VERSION': cfg.mcVersion.trim().isEmpty ? '1.21.4' : cfg.mcVersion.trim(),
      'JAVA_VERSION': cfg.javaVersion.majorVersion,
      'MEMORY_MIN_MB': '${cfg.memoryMinMb}',
      'USE_AIKAR_FLAGS': '${cfg.useAikarFlags}',
      'JAVA_PATH': cfg.javaPath.trim().isEmpty ? 'java' : cfg.javaPath.trim(),
    };
    if (cfg.loaderVersion.trim().isNotEmpty) {
      envVars['MOD_LOADER_VERSION'] = cfg.loaderVersion.trim();
    }
    if (cfg.modrinthSlugs.trim().isNotEmpty) {
      envVars['MODRINTH_PROJECTS'] = cfg.modrinthSlugs.trim();
    }

    final req = CreateServerRequest(
      name: cfg.serverName.trim().isEmpty
          ? 'GameForge Windows Server'
          : cfg.serverName.trim(),
      templateId: 'minecraft-java',
      hostId: activeHost?.id,
      port: cfg.port,
      maxPlayers: cfg.maxPlayers,
      memoryLimitMb: cfg.memoryMaxMb,
      cpuLimitCores: cfg.cpuCoresLimit.toDouble(),
      dockerTag: cfg.javaVersion.dockerTag,
      envVars: envVars,
      properties: <String, String>{
        'motd': cfg.serverName.trim().isEmpty
            ? 'GameForge Windows Server'
            : cfg.serverName.trim(),
        'server-port': '${cfg.port}',
        'max-players': '${cfg.maxPlayers}',
      },
    );

    final created = await ref.read(serversProvider.notifier).createServer(req);
    if (autoStart) {
      await ref.read(serversProvider.notifier).startServer(created.id);
    }

    final logLine = autoStart
        ? '[Remote Sync] バックエンドへ登録・起動しました: ${created.name} (ID: ${created.id})'
        : '[Remote Sync] バックエンドへ登録しました: ${created.name} (ID: ${created.id}) — スマホの「サーバー」タブから遠隔操作できます';
    final nextLogs = [...state.logs, logLine];
    if (nextLogs.length > 200) {
      nextLogs.removeRange(0, nextLogs.length - 200);
    }
    state = state.copyWith(
      syncedServerId: created.id,
      syncedServerName: created.name,
      logs: nextLogs,
      clearError: true,
    );
    return created;
  }
}

/// Manages Java / Bedrock worlds (list, create, switch, backup, import, delete) per server.
final serverWorldsProvider = AsyncNotifierProvider.family<
  ServerWorldsNotifier,
  ServerWorldsSnapshot,
  String
>(ServerWorldsNotifier.new);

class ServerWorldsNotifier extends AsyncNotifier<ServerWorldsSnapshot> {
  ServerWorldsNotifier(this.serverId);

  final String serverId;

  @override
  Future<ServerWorldsSnapshot> build() async {
    return ref.read(repositoryProvider).listWorlds(serverId);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listWorlds(serverId),
    );
  }

  Future<ServerWorld> createWorld({
    required String name,
    String seed = '',
    String levelType = 'default',
    String gameMode = 'survival',
    String difficulty = 'normal',
    bool activate = true,
  }) async {
    final created = await ref.read(repositoryProvider).createWorld(
          serverId,
          name: name,
          seed: seed,
          levelType: levelType,
          gameMode: gameMode,
          difficulty: difficulty,
          activate: activate,
        );
    final next = await ref.read(repositoryProvider).listWorlds(serverId);
    state = AsyncValue.data(next);
    if (activate) {
      ref.invalidate(serverDetailProvider(serverId));
    }
    return created;
  }

  Future<void> activateWorld(String worldName) async {
    final next =
        await ref.read(repositoryProvider).activateWorld(serverId, worldName);
    state = AsyncValue.data(next);
    ref.invalidate(serverDetailProvider(serverId));
  }

  Future<BackupRecord> backupWorld(String worldName, {String? label}) async {
    final rec = await ref
        .read(repositoryProvider)
        .backupWorld(serverId, worldName, label: label);
    ref.read(serverBackupsProvider(serverId).notifier).refresh();
    return rec;
  }

  Future<ServerWorld> importWorld({
    required String worldName,
    required String fileName,
    required List<int> bytes,
    bool activate = false,
  }) async {
    final world = await ref.read(repositoryProvider).importWorld(
          serverId,
          worldName: worldName,
          fileName: fileName,
          bytes: bytes,
          activate: activate,
        );
    final next = await ref.read(repositoryProvider).listWorlds(serverId);
    state = AsyncValue.data(next);
    if (activate) {
      ref.invalidate(serverDetailProvider(serverId));
    }
    return world;
  }

  Future<void> deleteWorld(String worldName) async {
    await ref.read(repositoryProvider).deleteWorld(serverId, worldName);
    final next = await ref.read(repositoryProvider).listWorlds(serverId);
    state = AsyncValue.data(next);
  }
}

/// Manages Java MODs/resourcepacks/datapacks and Bedrock BP/RP per server.
final serverContentProvider = AsyncNotifierProvider.family<
  ServerContentNotifier,
  ServerContentSnapshot,
  String
>(ServerContentNotifier.new);

class ServerContentNotifier extends AsyncNotifier<ServerContentSnapshot> {
  ServerContentNotifier(this.serverId);

  final String serverId;

  @override
  Future<ServerContentSnapshot> build() async {
    return ref.read(repositoryProvider).listServerContent(serverId);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listServerContent(serverId),
    );
  }

  Future<ServerContentItem> uploadContent({
    required String category,
    required String fileName,
    required List<int> bytes,
  }) async {
    final item = await ref.read(repositoryProvider).uploadServerContent(
          serverId,
          category: category,
          fileName: fileName,
          bytes: bytes,
        );
    final next = await ref.read(repositoryProvider).listServerContent(serverId);
    state = AsyncValue.data(next);
    return item;
  }

  Future<ServerContentItem> toggleItem(String itemId) async {
    final item = await ref
        .read(repositoryProvider)
        .toggleServerContent(serverId, itemId);
    final next = await ref.read(repositoryProvider).listServerContent(serverId);
    state = AsyncValue.data(next);
    return item;
  }

  Future<void> deleteItem(String itemId) async {
    await ref.read(repositoryProvider).deleteServerContent(serverId, itemId);
    final next = await ref.read(repositoryProvider).listServerContent(serverId);
    state = AsyncValue.data(next);
  }
}

/// Method A dedicated VPS catalog (regions, plans, pricing & margin metadata).
final cloudVpsCatalogProvider = FutureProvider<CloudVpsCatalog>((ref) {
  return ref.watch(repositoryProvider).getCloudVpsCatalog();
});

/// Method A dedicated VPS instances provider synced with hosts & servers providers.
final cloudVpsInstancesProvider =
    AsyncNotifierProvider<CloudVpsInstancesNotifier, List<CloudVpsInstance>>(
      CloudVpsInstancesNotifier.new,
    );

class CloudVpsInstancesNotifier extends AsyncNotifier<List<CloudVpsInstance>> {
  @override
  Future<List<CloudVpsInstance>> build() async {
    return ref.watch(repositoryProvider).listCloudVpsInstances();
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(repositoryProvider).listCloudVpsInstances(),
    );
  }

  Future<CloudVpsOrderResult> createOrder(CloudVpsOrderRequest request) async {
    final result = await ref
        .read(repositoryProvider)
        .createCloudVpsOrder(request);
    final next = await ref.read(repositoryProvider).listCloudVpsInstances();
    state = AsyncValue.data(next);
    ref.invalidate(hostsProvider);
    ref.invalidate(serversProvider);
    return result;
  }

  Future<CloudVpsInstance> powerAction(String id, String action) async {
    final updated = await ref
        .read(repositoryProvider)
        .powerCloudVpsInstance(id, action);
    final current = state.value ?? const <CloudVpsInstance>[];
    state = AsyncValue.data(
      current.map((e) => e.id == id ? updated : e).toList(),
    );
    ref.invalidate(serversProvider);
    ref.invalidate(hostsProvider);
    return updated;
  }

  Future<void> cancelInstance(String id) async {
    await ref.read(repositoryProvider).cancelCloudVpsInstance(id);
    final next = await ref.read(repositoryProvider).listCloudVpsInstances();
    state = AsyncValue.data(next);
    ref.invalidate(hostsProvider);
    ref.invalidate(serversProvider);
  }
}
