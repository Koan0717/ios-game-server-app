import '../models/models.dart';

/// Exception thrown by repository implementations on HTTP or validation errors.
class ApiException implements Exception {
  const ApiException(
    this.statusCode,
    this.message, {
    this.body,
  });

  final int statusCode;
  final String message;
  final String? body;

  bool get isUnauthorized => statusCode == 401;
  bool get isNotFound => statusCode == 404;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Abstract repository covering all GameForge backend API operations.
abstract class GameServerRepository {
  String get baseUrl;
  String? get token;

  void setBaseUrl(String baseUrl);
  void setToken(String? token);

  Future<HealthStatus> getHealth();

  Future<AuthSession> register({
    required String email,
    required String password,
    required String displayName,
  });

  Future<AuthSession> login({
    required String email,
    required String password,
  });

  Future<UserProfile> getMe();

  Future<List<HostNode>> listHosts();

  Future<HostNode> createHost({
    required String name,
    required String baseUrl,
    String apiKey = '',
    String region = '',
    List<String> tags = const [],
  });

  Future<HostNode> updateHost(
    String id, {
    String? name,
    String? baseUrl,
    String? apiKey,
    String? region,
    List<String>? tags,
  });

  Future<void> deleteHost(String id);

  Future<HostPingResult> pingHost(String id);

  Future<List<GameTemplate>> listTemplates();

  Future<List<GameServer>> listServers({
    String? hostId,
    String? status,
    String? templateId,
  });

  Future<GameServer> createServer(CreateServerRequest request);

  Future<GameServer> getServer(String id);

  Future<void> deleteServer(String id);

  Future<GameServer> startServer(String id);

  Future<GameServer> stopServer(String id);

  Future<GameServer> restartServer(String id);

  Future<ServerMetricsSnapshot> getMetrics(String id);

  Future<List<ConsoleLogEntry>> getLogs(String id, {int tail = 100});

  Future<CommandResult> sendCommand(String id, String command);

  Stream<ConsoleStreamEvent> consoleStream(String id);

  Future<ServerConfig> getConfig(String id);

  Future<UpdateConfigResult> updateConfig(String id, ServerConfig config);

  Future<List<BackupRecord>> listBackups(String id);

  Future<BackupRecord> createBackup(String id, {String? label});

  Future<BackupRestoreResult> restoreBackup(String id, String backupId);

  Future<void> deleteBackup(String id, String backupId);

  Future<LanRoomState> getRoomState(String serverId);

  void dispose();
}
