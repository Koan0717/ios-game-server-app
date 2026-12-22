import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';
import 'game_server_repository.dart';

/// HTTP + WebSocket implementation of [GameServerRepository] targeting the Go backend.
class RemoteGameServerRepository implements GameServerRepository {
  RemoteGameServerRepository({
    String baseUrl = defaultBaseUrl,
    this._token,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUrl = normalizeBaseUrl(baseUrl),
       _client = client ?? http.Client();

  static const String defaultBaseUrl = 'http://127.0.0.1:8080';

  final http.Client _client;
  final Duration timeout;
  String _baseUrl;
  String? _token;
  final Map<String, WebSocketChannel> _activeConsoleChannels = {};
  bool _disposed = false;

  @override
  String get baseUrl => _baseUrl;

  @override
  String? get token => _token;

  @override
  void setBaseUrl(String baseUrl) {
    _baseUrl = normalizeBaseUrl(baseUrl);
  }

  @override
  void setToken(String? token) {
    _token = (token != null && token.isNotEmpty) ? token : null;
  }

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultBaseUrl;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(_baseUrl);
    final mergedPath =
        '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}$path';
    return base.replace(
      path: mergedPath,
      queryParameters: (query != null && query.isNotEmpty) ? query : null,
    );
  }

  Uri buildConsoleWsUri(String serverId) {
    final base = Uri.parse(_baseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final mergedPath =
        '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}/api/v1/servers/$serverId/console';
    return base.replace(
      scheme: wsScheme,
      path: mergedPath,
      queryParameters: _token != null ? {'token': _token!} : null,
    );
  }

  Uri buildRoomWsUri(String serverId, String playerName) {
    final base = Uri.parse(_baseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final mergedPath =
        '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}/api/v1/rooms/$serverId/ws';
    return base.replace(
      scheme: wsScheme,
      path: mergedPath,
      queryParameters: {'player': playerName},
    );
  }

  Map<String, String> _headers({bool jsonBody = true, bool includeAuth = true}) {
    return {
      if (jsonBody) 'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (includeAuth && _token != null) 'Authorization': 'Bearer $_token',
    };
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool includeAuth = true,
  }) async {
    final uri = _uri(path, query);
    final encodedBody = body == null ? null : jsonEncode(body);
    final headers = _headers(
      jsonBody: encodedBody != null,
      includeAuth: includeAuth,
    );

    http.Response response;
    try {
      switch (method) {
        case 'GET':
          response = await _client.get(uri, headers: headers).timeout(timeout);
          break;
        case 'POST':
          response = await _client
              .post(uri, headers: headers, body: encodedBody)
              .timeout(timeout);
          break;
        case 'PUT':
          response = await _client
              .put(uri, headers: headers, body: encodedBody)
              .timeout(timeout);
          break;
        case 'DELETE':
          response = await _client
              .delete(uri, headers: headers)
              .timeout(timeout);
          break;
        default:
          throw ApiException(0, 'Unsupported HTTP method: $method');
      }
    } on TimeoutException {
      throw ApiException(0, '接続がタイムアウトしました ($uri)');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'ネットワークエラー: ${e.message}');
    }

    if (response.statusCode == 204 || response.body.trim().isEmpty) {
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const {};
      }
      throw ApiException(
        response.statusCode,
        response.reasonPhrase ?? 'HTTP ${response.statusCode}',
      );
    }

    final decodedText = utf8.decode(response.bodyBytes);
    dynamic parsed;
    try {
      parsed = jsonDecode(decodedText);
    } on FormatException {
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return {'raw': decodedText};
      }
      throw ApiException(response.statusCode, decodedText, body: decodedText);
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (parsed is Map<String, dynamic>) return parsed;
      if (parsed is Map) return parsed.cast<String, dynamic>();
      return {'data': parsed};
    }

    var message = response.reasonPhrase ?? 'HTTP ${response.statusCode}';
    if (parsed is Map) {
      message = (parsed['error'] ??
              parsed['message'] ??
              parsed['detail'] ??
              message)
          .toString();
    }
    throw ApiException(response.statusCode, message, body: decodedText);
  }

  Future<void> _requestVoid(String method, String path) async {
    await _requestJson(method, path);
  }

  @override
  Future<HealthStatus> getHealth() async {
    final json = await _requestJson('GET', '/api/v1/health', includeAuth: false);
    return HealthStatus.fromJson(json);
  }

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/auth/register',
      includeAuth: false,
      body: {
        'email': email,
        'password': password,
        'displayName': displayName,
      },
    );
    final session = AuthSession.fromJson(json);
    setToken(session.token);
    return session;
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/auth/login',
      includeAuth: false,
      body: {'email': email, 'password': password},
    );
    final session = AuthSession.fromJson(json);
    setToken(session.token);
    return session;
  }

  @override
  Future<UserProfile> getMe() async {
    final json = await _requestJson('GET', '/api/v1/auth/me');
    return UserProfile.fromJson(
      (json['user'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<List<HostNode>> listHosts() async {
    final json = await _requestJson('GET', '/api/v1/hosts');
    final list = json['hosts'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => HostNode.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<HostNode> createHost({
    required String name,
    required String baseUrl,
    String apiKey = '',
    String region = '',
    List<String> tags = const [],
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/hosts',
      body: {
        'name': name,
        'baseUrl': normalizeBaseUrl(baseUrl),
        if (apiKey.isNotEmpty) 'apiKey': apiKey,
        if (region.isNotEmpty) 'region': region,
        'tags': tags,
      },
    );
    return HostNode.fromJson(
      (json['host'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<HostNode> updateHost(
    String id, {
    String? name,
    String? baseUrl,
    String? apiKey,
    String? region,
    List<String>? tags,
  }) async {
    final json = await _requestJson(
      'PUT',
      '/api/v1/hosts/$id',
      body: {
        'name': ?name,
        if (baseUrl != null) 'baseUrl': normalizeBaseUrl(baseUrl),
        'apiKey': ?apiKey,
        'region': ?region,
        'tags': ?tags,
      },
    );
    return HostNode.fromJson(
      (json['host'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<void> deleteHost(String id) {
    return _requestVoid('DELETE', '/api/v1/hosts/$id');
  }

  @override
  Future<HostPingResult> pingHost(String id) async {
    final json = await _requestJson('POST', '/api/v1/hosts/$id/ping');
    return HostPingResult.fromJson(json);
  }

  @override
  Future<List<GameTemplate>> listTemplates() async {
    final json = await _requestJson(
      'GET',
      '/api/v1/templates',
      includeAuth: false,
    );
    final list = json['templates'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => GameTemplate.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<List<GameServer>> listServers({
    String? hostId,
    String? status,
    String? templateId,
  }) async {
    final query = <String, String>{
      if (hostId != null && hostId.isNotEmpty) 'hostId': hostId,
      if (status != null && status.isNotEmpty) 'status': status,
      if (templateId != null && templateId.isNotEmpty) 'templateId': templateId,
    };
    final json = await _requestJson('GET', '/api/v1/servers', query: query);
    final list = json['servers'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => GameServer.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<GameServer> createServer(CreateServerRequest request) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers',
      body: request.toJson(),
    );
    return GameServer.fromJson(
      (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<GameServer> getServer(String id) async {
    final json = await _requestJson('GET', '/api/v1/servers/$id');
    return GameServer.fromJson(
      (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<void> deleteServer(String id) {
    return _requestVoid('DELETE', '/api/v1/servers/$id');
  }

  @override
  Future<GameServer> startServer(String id) async {
    final json = await _requestJson('POST', '/api/v1/servers/$id/start');
    return GameServer.fromJson(
      (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<GameServer> stopServer(String id) async {
    final json = await _requestJson('POST', '/api/v1/servers/$id/stop');
    return GameServer.fromJson(
      (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<GameServer> restartServer(String id) async {
    final json = await _requestJson('POST', '/api/v1/servers/$id/restart');
    return GameServer.fromJson(
      (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<ServerMetricsSnapshot> getMetrics(String id) async {
    final json = await _requestJson('GET', '/api/v1/servers/$id/metrics');
    return ServerMetricsSnapshot.fromJson(json);
  }

  @override
  Future<List<ConsoleLogEntry>> getLogs(String id, {int tail = 100}) async {
    final json = await _requestJson(
      'GET',
      '/api/v1/servers/$id/logs',
      query: {'tail': '$tail'},
    );
    final list = json['logs'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ConsoleLogEntry.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<CommandResult> sendCommand(String id, String command) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$id/command',
      body: {'command': command},
    );
    return CommandResult.fromJson(json);
  }

  /// Sends a command frame over an active console WebSocket when connected.
  bool sendWsCommand(String id, String command) {
    final channel = _activeConsoleChannels[id];
    if (channel == null) return false;
    channel.sink.add(jsonEncode({'type': 'command', 'command': command}));
    return true;
  }

  @override
  Stream<ConsoleStreamEvent> consoleStream(String id) {
    late final StreamController<ConsoleStreamEvent> controller;
    WebSocketChannel? channel;
    StreamSubscription<dynamic>? sub;

    Future<void> cleanup() async {
      await sub?.cancel();
      sub = null;
      if (channel != null) {
        _activeConsoleChannels.remove(id);
        try {
          await channel!.sink.close();
        } catch (_) {}
        channel = null;
      }
    }

    controller = StreamController<ConsoleStreamEvent>(
      onListen: () {
        if (_disposed) {
          controller.close();
          return;
        }
        try {
          final uri = buildConsoleWsUri(id);
          channel = WebSocketChannel.connect(uri);
          _activeConsoleChannels[id] = channel!;
          sub = channel!.stream.listen(
            (raw) {
              if (controller.isClosed) return;
              try {
                final text = raw is String ? raw : utf8.decode(raw as List<int>);
                final decoded = jsonDecode(text);
                if (decoded is Map) {
                  controller.add(
                    ConsoleStreamEvent.fromJson(
                      decoded.cast<String, dynamic>(),
                    ),
                  );
                }
              } catch (e) {
                controller.addError(
                  ApiException(0, 'WebSocketメッセージ解析エラー: $e'),
                );
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!controller.isClosed) {
                controller.addError(error, stackTrace);
              }
            },
            onDone: () {
              _activeConsoleChannels.remove(id);
              if (!controller.isClosed) {
                controller.close();
              }
            },
          );
        } catch (e, st) {
          if (!controller.isClosed) {
            controller.addError(e, st);
            controller.close();
          }
        }
      },
      onCancel: cleanup,
    );

    return controller.stream;
  }

  @override
  Future<ServerConfig> getConfig(String id) async {
    final json = await _requestJson('GET', '/api/v1/servers/$id/config');
    return ServerConfig.fromJson(
      (json['config'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<UpdateConfigResult> updateConfig(String id, ServerConfig config) async {
    final json = await _requestJson(
      'PUT',
      '/api/v1/servers/$id/config',
      body: config.toJson(),
    );
    return UpdateConfigResult.fromJson(json);
  }

  @override
  Future<List<BackupRecord>> listBackups(String id) async {
    final json = await _requestJson('GET', '/api/v1/servers/$id/backups');
    final list = json['backups'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => BackupRecord.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<BackupRecord> createBackup(String id, {String? label}) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$id/backups',
      body: {if (label != null && label.isNotEmpty) 'label': label},
    );
    return BackupRecord.fromJson(
      (json['backup'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<BackupRestoreResult> restoreBackup(String id, String backupId) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$id/backups/$backupId/restore',
    );
    return BackupRestoreResult.fromJson(json);
  }

  @override
  Future<void> deleteBackup(String id, String backupId) {
    return _requestVoid('DELETE', '/api/v1/servers/$id/backups/$backupId');
  }

  @override
  Future<ServerWorldsSnapshot> listWorlds(String serverId) async {
    final json = await _requestJson('GET', '/api/v1/servers/$serverId/worlds');
    return ServerWorldsSnapshot.fromJson(json);
  }

  @override
  Future<ServerWorld> createWorld(
    String serverId, {
    required String name,
    String seed = '',
    String levelType = 'default',
    String gameMode = 'survival',
    String difficulty = 'normal',
    bool activate = true,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/worlds',
      body: {
        'name': name,
        'seed': seed,
        'levelType': levelType,
        'gameMode': gameMode,
        'difficulty': difficulty,
        'activate': activate,
      },
    );
    return ServerWorld.fromJson(
      (json['world'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<ServerWorldsSnapshot> activateWorld(
    String serverId,
    String worldName,
  ) async {
    final encoded = Uri.encodeComponent(worldName);
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/worlds/$encoded/activate',
    );
    return ServerWorldsSnapshot.fromJson(json);
  }

  @override
  Future<BackupRecord> backupWorld(
    String serverId,
    String worldName, {
    String? label,
  }) async {
    final encoded = Uri.encodeComponent(worldName);
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/worlds/$encoded/backup',
      body: {if (label != null && label.isNotEmpty) 'label': label},
    );
    return BackupRecord.fromJson(
      (json['backup'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<ServerWorld> importWorld(
    String serverId, {
    required String worldName,
    required String fileName,
    required List<int> bytes,
    bool activate = false,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/worlds/import',
      body: {
        'worldName': worldName,
        'fileName': fileName,
        'contentBase64': base64Encode(bytes),
        'activate': activate,
      },
    );
    return ServerWorld.fromJson(
      (json['world'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<void> deleteWorld(String serverId, String worldName) {
    final encoded = Uri.encodeComponent(worldName);
    return _requestVoid('DELETE', '/api/v1/servers/$serverId/worlds/$encoded');
  }

  @override
  Future<ServerContentSnapshot> listServerContent(
    String serverId, {
    String? category,
  }) async {
    final q = (category != null && category.isNotEmpty)
        ? '?category=${Uri.encodeQueryComponent(category)}'
        : '';
    final json = await _requestJson(
      'GET',
      '/api/v1/servers/$serverId/content$q',
    );
    return ServerContentSnapshot.fromJson(json);
  }

  @override
  Future<ServerContentItem> uploadServerContent(
    String serverId, {
    required String category,
    required String fileName,
    required List<int> bytes,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/content/upload',
      body: {
        'category': category,
        'fileName': fileName,
        'contentBase64': base64Encode(bytes),
      },
    );
    return ServerContentItem.fromJson(
      (json['item'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<ServerContentItem> toggleServerContent(
    String serverId,
    String itemId,
  ) async {
    final encoded = Uri.encodeComponent(itemId);
    final json = await _requestJson(
      'POST',
      '/api/v1/servers/$serverId/content/$encoded/toggle',
    );
    return ServerContentItem.fromJson(
      (json['item'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<void> deleteServerContent(String serverId, String itemId) {
    final encoded = Uri.encodeComponent(itemId);
    return _requestVoid('DELETE', '/api/v1/servers/$serverId/content/$encoded');
  }

  @override
  Future<CloudVpsCatalog> getCloudVpsCatalog() async {
    final json = await _requestJson('GET', '/api/v1/cloud-vps/catalog');
    return CloudVpsCatalog.fromJson(json);
  }

  @override
  Future<List<CloudVpsInstance>> listCloudVpsInstances() async {
    final json = await _requestJson('GET', '/api/v1/cloud-vps/instances');
    final raw = json['instances'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => CloudVpsInstance.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<CloudVpsOrderResult> createCloudVpsOrder(
    CloudVpsOrderRequest request,
  ) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/cloud-vps/orders',
      body: request.toJson(),
    );
    return CloudVpsOrderResult.fromJson(json);
  }

  @override
  Future<CloudVpsInstance> powerCloudVpsInstance(
    String id,
    String action,
  ) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/cloud-vps/instances/${Uri.encodeComponent(id)}/power',
      body: {'action': action},
    );
    return CloudVpsInstance.fromJson(
      (json['instance'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }

  @override
  Future<void> cancelCloudVpsInstance(String id) {
    return _requestVoid(
      'DELETE',
      '/api/v1/cloud-vps/instances/${Uri.encodeComponent(id)}',
    );
  }

  @override
  Future<LanRoomState> getRoomState(String serverId) async {
    final json = await _requestJson('GET', '/api/v1/rooms/$serverId');
    return LanRoomState.fromJson({
      ...json,
      'isSupported': true,
      'isRunning': true,
      'wsUrl': buildRoomWsUri(serverId, 'player').toString(),
    });
  }

  @override
  void dispose() {
    _disposed = true;
    for (final channel in _activeConsoleChannels.values.toList()) {
      try {
        channel.sink.close();
      } catch (_) {}
    }
    _activeConsoleChannels.clear();
    _client.close();
  }
}
