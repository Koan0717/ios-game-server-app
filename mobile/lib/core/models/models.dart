/// Immutable data models matching the GameForge canonical camelCase API contract.
library;

enum AppMode {
  demo,
  remote;

  String get storageValue => name;

  String get label => this == AppMode.demo ? 'デモモード' : 'リモート接続';

  static AppMode fromString(String? value) {
    if (value == 'remote') return AppMode.remote;
    return AppMode.demo;
  }
}

int _asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? double.tryParse(value)?.toInt() ?? fallback;
  return fallback;
}

double _asDouble(dynamic value, [double fallback = 0.0]) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

bool _asBool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is String) {
    final lower = value.toLowerCase();
    if (lower == 'true' || lower == '1') return true;
    if (lower == 'false' || lower == '0') return false;
  }
  if (value is num) return value != 0;
  return fallback;
}

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

List<String> _asStringList(dynamic value) {
  if (value is List) {
    return value.map((e) => e.toString()).toList();
  }
  return const [];
}

Map<String, String> _asStringMap(dynamic value) {
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
  }
  return const {};
}

DateTime _asDateTime(dynamic value) {
  if (value is DateTime) return value;
  if (value is String && value.isNotEmpty) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed;
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.version,
    required this.runtimeMode,
    required this.dockerAvailable,
    required this.hostname,
    required this.os,
    required this.arch,
    required this.totalMemoryMb,
    required this.cpuCores,
    required this.activeServers,
  });

  final String status;
  final String version;
  final String runtimeMode; // "docker" | "mock"
  final bool dockerAvailable;
  final String hostname;
  final String os;
  final String arch;
  final int totalMemoryMb;
  final int cpuCores;
  final int activeServers;

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    return HealthStatus(
      status: _asString(json['status'], 'unknown'),
      version: _asString(json['version']),
      runtimeMode: _asString(json['runtimeMode'], 'mock'),
      dockerAvailable: _asBool(json['dockerAvailable']),
      hostname: _asString(json['hostname']),
      os: _asString(json['os']),
      arch: _asString(json['arch']),
      totalMemoryMb: _asInt(json['totalMemoryMb']),
      cpuCores: _asInt(json['cpuCores']),
      activeServers: _asInt(json['activeServers']),
    );
  }

  Map<String, dynamic> toJson() => {
    'status': status,
    'version': version,
    'runtimeMode': runtimeMode,
    'dockerAvailable': dockerAvailable,
    'hostname': hostname,
    'os': os,
    'arch': arch,
    'totalMemoryMb': totalMemoryMb,
    'cpuCores': cpuCores,
    'activeServers': activeServers,
  };

  HealthStatus copyWith({
    String? status,
    String? version,
    String? runtimeMode,
    bool? dockerAvailable,
    String? hostname,
    String? os,
    String? arch,
    int? totalMemoryMb,
    int? cpuCores,
    int? activeServers,
  }) {
    return HealthStatus(
      status: status ?? this.status,
      version: version ?? this.version,
      runtimeMode: runtimeMode ?? this.runtimeMode,
      dockerAvailable: dockerAvailable ?? this.dockerAvailable,
      hostname: hostname ?? this.hostname,
      os: os ?? this.os,
      arch: arch ?? this.arch,
      totalMemoryMb: totalMemoryMb ?? this.totalMemoryMb,
      cpuCores: cpuCores ?? this.cpuCores,
      activeServers: activeServers ?? this.activeServers,
    );
  }
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.displayName,
    required this.createdAt,
  });

  final String id;
  final String email;
  final String displayName;
  final DateTime createdAt;

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: _asString(json['id']),
      email: _asString(json['email']),
      displayName: _asString(json['displayName']),
      createdAt: _asDateTime(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'email': email,
    'displayName': displayName,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  UserProfile copyWith({
    String? id,
    String? email,
    String? displayName,
    DateTime? createdAt,
  }) {
    return UserProfile(
      id: id ?? this.id,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class AuthSession {
  const AuthSession({required this.token, required this.user});

  final String token;
  final UserProfile user;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      token: _asString(json['token']),
      user: UserProfile.fromJson(
        (json['user'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  Map<String, dynamic> toJson() => {'token': token, 'user': user.toJson()};

  AuthSession copyWith({String? token, UserProfile? user}) {
    return AuthSession(token: token ?? this.token, user: user ?? this.user);
  }
}

class HostNode {
  const HostNode({
    required this.id,
    required this.name,
    required this.baseUrl,
    this.apiKey = '',
    this.region = '',
    this.tags = const [],
    this.isLocal = false,
    this.status = 'unknown',
    this.latencyMs = 0,
    this.dockerAvailable = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final String region;
  final List<String> tags;
  final bool isLocal;
  final String status; // "online" | "offline" | "unknown"
  final int latencyMs;
  final bool dockerAvailable;
  final DateTime createdAt;

  bool get isOnline => status == 'online';

  factory HostNode.fromJson(Map<String, dynamic> json) {
    return HostNode(
      id: _asString(json['id']),
      name: _asString(json['name']),
      baseUrl: _asString(json['baseUrl']),
      apiKey: _asString(json['apiKey']),
      region: _asString(json['region']),
      tags: _asStringList(json['tags']),
      isLocal: _asBool(json['isLocal']),
      status: _asString(json['status'], 'unknown'),
      latencyMs: _asInt(json['latencyMs']),
      dockerAvailable: _asBool(json['dockerAvailable']),
      createdAt: _asDateTime(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'region': region,
    'tags': tags,
    'isLocal': isLocal,
    'status': status,
    'latencyMs': latencyMs,
    'dockerAvailable': dockerAvailable,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  HostNode copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? apiKey,
    String? region,
    List<String>? tags,
    bool? isLocal,
    String? status,
    int? latencyMs,
    bool? dockerAvailable,
    DateTime? createdAt,
  }) {
    return HostNode(
      id: id ?? this.id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      region: region ?? this.region,
      tags: tags ?? this.tags,
      isLocal: isLocal ?? this.isLocal,
      status: status ?? this.status,
      latencyMs: latencyMs ?? this.latencyMs,
      dockerAvailable: dockerAvailable ?? this.dockerAvailable,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

class HostPingResult {
  const HostPingResult({
    required this.reachable,
    required this.latencyMs,
    required this.runtimeMode,
    required this.dockerAvailable,
    this.error,
  });

  final bool reachable;
  final int latencyMs;
  final String runtimeMode;
  final bool dockerAvailable;
  final String? error;

  factory HostPingResult.fromJson(Map<String, dynamic> json) {
    return HostPingResult(
      reachable: _asBool(json['reachable']),
      latencyMs: _asInt(json['latencyMs']),
      runtimeMode: _asString(json['runtimeMode'], 'mock'),
      dockerAvailable: _asBool(json['dockerAvailable']),
      error: json['error'] == null ? null : _asString(json['error']),
    );
  }

  Map<String, dynamic> toJson() => {
    'reachable': reachable,
    'latencyMs': latencyMs,
    'runtimeMode': runtimeMode,
    'dockerAvailable': dockerAvailable,
    if (error != null) 'error': error,
  };

  HostPingResult copyWith({
    bool? reachable,
    int? latencyMs,
    String? runtimeMode,
    bool? dockerAvailable,
    String? error,
  }) {
    return HostPingResult(
      reachable: reachable ?? this.reachable,
      latencyMs: latencyMs ?? this.latencyMs,
      runtimeMode: runtimeMode ?? this.runtimeMode,
      dockerAvailable: dockerAvailable ?? this.dockerAvailable,
      error: error ?? this.error,
    );
  }
}

class ConfigFieldSpec {
  const ConfigFieldSpec({
    required this.key,
    required this.label,
    required this.type,
    required this.defaultValue,
    this.options,
    required this.description,
  });

  final String key;
  final String label;
  final String type; // "string" | "int" | "bool" | "select"
  final String defaultValue;
  final List<String>? options;
  final String description;

  factory ConfigFieldSpec.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'];
    return ConfigFieldSpec(
      key: _asString(json['key']),
      label: _asString(json['label']),
      type: _asString(json['type'], 'string'),
      defaultValue: _asString(json['defaultValue']),
      options: rawOptions is List ? _asStringList(rawOptions) : null,
      description: _asString(json['description']),
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'label': label,
    'type': type,
    'defaultValue': defaultValue,
    if (options != null) 'options': options,
    'description': description,
  };

  ConfigFieldSpec copyWith({
    String? key,
    String? label,
    String? type,
    String? defaultValue,
    List<String>? options,
    String? description,
  }) {
    return ConfigFieldSpec(
      key: key ?? this.key,
      label: label ?? this.label,
      type: type ?? this.type,
      defaultValue: defaultValue ?? this.defaultValue,
      options: options ?? this.options,
      description: description ?? this.description,
    );
  }
}

class GameTemplate {
  const GameTemplate({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    required this.iconKey,
    required this.dockerImage,
    required this.defaultTag,
    required this.defaultPort,
    required this.protocol,
    required this.minMemoryMb,
    required this.recommendedMemoryMb,
    required this.defaultMaxPlayers,
    required this.supportsRcon,
    required this.supportsWhitelist,
    this.configFields = const [],
    this.defaultEnv = const {},
    this.defaultProperties = const {},
  });

  final String id;
  final String name;
  final String category; // "sandbox" | "survival" | "factory" | "custom" | "lan"
  final String description;
  final String iconKey;
  final String dockerImage;
  final String defaultTag;
  final int defaultPort;
  final String protocol; // "tcp" | "udp" | "tcp+udp" | "ws"
  final int minMemoryMb;
  final int recommendedMemoryMb;
  final int defaultMaxPlayers;
  final bool supportsRcon;
  final bool supportsWhitelist;
  final List<ConfigFieldSpec> configFields;
  final Map<String, String> defaultEnv;
  final Map<String, String> defaultProperties;

  bool get isLanRoom => id == 'lan-room' || category == 'lan';
  bool get isCustomDocker => id == 'custom-docker' || category == 'custom';

  factory GameTemplate.fromJson(Map<String, dynamic> json) {
    final fieldsRaw = json['configFields'];
    final configFields = fieldsRaw is List
        ? fieldsRaw
              .whereType<Map>()
              .map((e) => ConfigFieldSpec.fromJson(e.cast<String, dynamic>()))
              .toList()
        : const <ConfigFieldSpec>[];

    return GameTemplate(
      id: _asString(json['id']),
      name: _asString(json['name']),
      category: _asString(json['category'], 'sandbox'),
      description: _asString(json['description']),
      iconKey: _asString(json['iconKey']),
      dockerImage: _asString(json['dockerImage']),
      defaultTag: _asString(json['defaultTag'], 'latest'),
      defaultPort: _asInt(json['defaultPort']),
      protocol: _asString(json['protocol'], 'tcp'),
      minMemoryMb: _asInt(json['minMemoryMb'], 512),
      recommendedMemoryMb: _asInt(json['recommendedMemoryMb'], 2048),
      defaultMaxPlayers: _asInt(json['defaultMaxPlayers'], 10),
      supportsRcon: _asBool(json['supportsRcon']),
      supportsWhitelist: _asBool(json['supportsWhitelist']),
      configFields: configFields,
      defaultEnv: _asStringMap(json['defaultEnv']),
      defaultProperties: _asStringMap(json['defaultProperties']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'description': description,
    'iconKey': iconKey,
    'dockerImage': dockerImage,
    'defaultTag': defaultTag,
    'defaultPort': defaultPort,
    'protocol': protocol,
    'minMemoryMb': minMemoryMb,
    'recommendedMemoryMb': recommendedMemoryMb,
    'defaultMaxPlayers': defaultMaxPlayers,
    'supportsRcon': supportsRcon,
    'supportsWhitelist': supportsWhitelist,
    'configFields': configFields.map((e) => e.toJson()).toList(),
    'defaultEnv': defaultEnv,
    'defaultProperties': defaultProperties,
  };

  GameTemplate copyWith({
    String? id,
    String? name,
    String? category,
    String? description,
    String? iconKey,
    String? dockerImage,
    String? defaultTag,
    int? defaultPort,
    String? protocol,
    int? minMemoryMb,
    int? recommendedMemoryMb,
    int? defaultMaxPlayers,
    bool? supportsRcon,
    bool? supportsWhitelist,
    List<ConfigFieldSpec>? configFields,
    Map<String, String>? defaultEnv,
    Map<String, String>? defaultProperties,
  }) {
    return GameTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      description: description ?? this.description,
      iconKey: iconKey ?? this.iconKey,
      dockerImage: dockerImage ?? this.dockerImage,
      defaultTag: defaultTag ?? this.defaultTag,
      defaultPort: defaultPort ?? this.defaultPort,
      protocol: protocol ?? this.protocol,
      minMemoryMb: minMemoryMb ?? this.minMemoryMb,
      recommendedMemoryMb: recommendedMemoryMb ?? this.recommendedMemoryMb,
      defaultMaxPlayers: defaultMaxPlayers ?? this.defaultMaxPlayers,
      supportsRcon: supportsRcon ?? this.supportsRcon,
      supportsWhitelist: supportsWhitelist ?? this.supportsWhitelist,
      configFields: configFields ?? this.configFields,
      defaultEnv: defaultEnv ?? this.defaultEnv,
      defaultProperties: defaultProperties ?? this.defaultProperties,
    );
  }
}

class AutoSleepConfig {
  const AutoSleepConfig({
    this.enabled = true,
    this.idleMinutes = 30,
    this.scheduleEnabled = false,
    this.sleepStartHour = 2,
    this.sleepEndHour = 7,
  });

  final bool enabled;
  final int idleMinutes;
  final bool scheduleEnabled;
  final int sleepStartHour;
  final int sleepEndHour;

  factory AutoSleepConfig.fromJson(Map<String, dynamic> json) {
    return AutoSleepConfig(
      enabled: _asBool(json['enabled'], true),
      idleMinutes: _asInt(json['idleMinutes'], 30),
      scheduleEnabled: _asBool(json['scheduleEnabled'], false),
      sleepStartHour: _asInt(json['sleepStartHour'], 2),
      sleepEndHour: _asInt(json['sleepEndHour'], 7),
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'idleMinutes': idleMinutes,
    'scheduleEnabled': scheduleEnabled,
    'sleepStartHour': sleepStartHour,
    'sleepEndHour': sleepEndHour,
  };

  AutoSleepConfig copyWith({
    bool? enabled,
    int? idleMinutes,
    bool? scheduleEnabled,
    int? sleepStartHour,
    int? sleepEndHour,
  }) {
    return AutoSleepConfig(
      enabled: enabled ?? this.enabled,
      idleMinutes: idleMinutes ?? this.idleMinutes,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      sleepStartHour: sleepStartHour ?? this.sleepStartHour,
      sleepEndHour: sleepEndHour ?? this.sleepEndHour,
    );
  }
}

class ServerConfig {
  const ServerConfig({
    this.properties = const {},
    this.envVars = const {},
    this.volumeMounts = const [],
    this.startupCommand = '',
    this.whitelistEnabled = false,
    this.whitelist = const [],
    this.autoSleep = const AutoSleepConfig(),
  });

  final Map<String, String> properties;
  final Map<String, String> envVars;
  final List<String> volumeMounts;
  final String startupCommand;
  final bool whitelistEnabled;
  final List<String> whitelist;
  final AutoSleepConfig autoSleep;

  factory ServerConfig.fromJson(Map<String, dynamic> json) {
    return ServerConfig(
      properties: _asStringMap(json['properties']),
      envVars: _asStringMap(json['envVars']),
      volumeMounts: _asStringList(json['volumeMounts']),
      startupCommand: _asString(json['startupCommand']),
      whitelistEnabled: _asBool(json['whitelistEnabled']),
      whitelist: _asStringList(json['whitelist']),
      autoSleep: json['autoSleep'] is Map
          ? AutoSleepConfig.fromJson(
              (json['autoSleep'] as Map).cast<String, dynamic>(),
            )
          : const AutoSleepConfig(),
    );
  }

  Map<String, dynamic> toJson() => {
    'properties': properties,
    'envVars': envVars,
    'volumeMounts': volumeMounts,
    'startupCommand': startupCommand,
    'whitelistEnabled': whitelistEnabled,
    'whitelist': whitelist,
    'autoSleep': autoSleep.toJson(),
  };

  ServerConfig copyWith({
    Map<String, String>? properties,
    Map<String, String>? envVars,
    List<String>? volumeMounts,
    String? startupCommand,
    bool? whitelistEnabled,
    List<String>? whitelist,
    AutoSleepConfig? autoSleep,
  }) {
    return ServerConfig(
      properties: properties ?? this.properties,
      envVars: envVars ?? this.envVars,
      volumeMounts: volumeMounts ?? this.volumeMounts,
      startupCommand: startupCommand ?? this.startupCommand,
      whitelistEnabled: whitelistEnabled ?? this.whitelistEnabled,
      whitelist: whitelist ?? this.whitelist,
      autoSleep: autoSleep ?? this.autoSleep,
    );
  }
}

class GameServer {
  const GameServer({
    required this.id,
    required this.name,
    required this.templateId,
    required this.templateName,
    required this.category,
    required this.hostId,
    required this.status,
    required this.serverRuntimeType,
    this.containerId = '',
    required this.connectAddress,
    required this.port,
    required this.protocol,
    this.dockerImage = '',
    this.dockerTag = 'latest',
    required this.maxPlayers,
    this.onlinePlayers = 0,
    required this.memoryLimitMb,
    this.cpuLimitCores = 2.0,
    this.cpuPercent = 0.0,
    this.memoryUsedMb = 0,
    this.config = const ServerConfig(),
    required this.lastActivityAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String templateId;
  final String templateName;
  final String category;
  final String hostId;
  final String status; // "stopped"|"starting"|"running"|"stopping"|"sleeping"|"error"
  /// Server runtime backend (`"docker" | "mock" | "room"`). Serialized as JSON `runtimeType`.
  final String serverRuntimeType;
  final String containerId;
  final String connectAddress;
  final int port;
  final String protocol;
  final String dockerImage;
  final String dockerTag;
  final int maxPlayers;
  final int onlinePlayers;
  final int memoryLimitMb;
  final double cpuLimitCores;
  final double cpuPercent;
  final int memoryUsedMb;
  final ServerConfig config;
  final DateTime lastActivityAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isRunning => status == 'running';
  bool get isStopped => status == 'stopped';
  bool get isSleeping => status == 'sleeping';
  bool get isTransitioning => status == 'starting' || status == 'stopping';
  bool get isLanRoom => serverRuntimeType == 'room' || templateId == 'lan-room';
  double get memoryPercent =>
      memoryLimitMb > 0 ? (memoryUsedMb / memoryLimitMb).clamp(0.0, 1.0) : 0.0;

  factory GameServer.fromJson(Map<String, dynamic> json) {
    return GameServer(
      id: _asString(json['id']),
      name: _asString(json['name']),
      templateId: _asString(json['templateId']),
      templateName: _asString(json['templateName']),
      category: _asString(json['category'], 'sandbox'),
      hostId: _asString(json['hostId']),
      status: _asString(json['status'], 'stopped'),
      serverRuntimeType: _asString(json['runtimeType'], 'mock'),
      containerId: _asString(json['containerId']),
      connectAddress: _asString(json['connectAddress']),
      port: _asInt(json['port']),
      protocol: _asString(json['protocol'], 'tcp'),
      dockerImage: _asString(json['dockerImage']),
      dockerTag: _asString(json['dockerTag'], 'latest'),
      maxPlayers: _asInt(json['maxPlayers'], 10),
      onlinePlayers: _asInt(json['onlinePlayers']),
      memoryLimitMb: _asInt(json['memoryLimitMb'], 2048),
      cpuLimitCores: _asDouble(json['cpuLimitCores'], 2.0),
      cpuPercent: _asDouble(json['cpuPercent']),
      memoryUsedMb: _asInt(json['memoryUsedMb']),
      config: json['config'] is Map
          ? ServerConfig.fromJson(
              (json['config'] as Map).cast<String, dynamic>(),
            )
          : const ServerConfig(),
      lastActivityAt: _asDateTime(json['lastActivityAt']),
      createdAt: _asDateTime(json['createdAt']),
      updatedAt: _asDateTime(json['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'templateId': templateId,
    'templateName': templateName,
    'category': category,
    'hostId': hostId,
    'status': status,
    'runtimeType': serverRuntimeType,
    'containerId': containerId,
    'connectAddress': connectAddress,
    'port': port,
    'protocol': protocol,
    'dockerImage': dockerImage,
    'dockerTag': dockerTag,
    'maxPlayers': maxPlayers,
    'onlinePlayers': onlinePlayers,
    'memoryLimitMb': memoryLimitMb,
    'cpuLimitCores': cpuLimitCores,
    'cpuPercent': cpuPercent,
    'memoryUsedMb': memoryUsedMb,
    'config': config.toJson(),
    'lastActivityAt': lastActivityAt.toUtc().toIso8601String(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  GameServer copyWith({
    String? id,
    String? name,
    String? templateId,
    String? templateName,
    String? category,
    String? hostId,
    String? status,
    String? serverRuntimeType,
    String? containerId,
    String? connectAddress,
    int? port,
    String? protocol,
    String? dockerImage,
    String? dockerTag,
    int? maxPlayers,
    int? onlinePlayers,
    int? memoryLimitMb,
    double? cpuLimitCores,
    double? cpuPercent,
    int? memoryUsedMb,
    ServerConfig? config,
    DateTime? lastActivityAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return GameServer(
      id: id ?? this.id,
      name: name ?? this.name,
      templateId: templateId ?? this.templateId,
      templateName: templateName ?? this.templateName,
      category: category ?? this.category,
      hostId: hostId ?? this.hostId,
      status: status ?? this.status,
      serverRuntimeType: serverRuntimeType ?? this.serverRuntimeType,
      containerId: containerId ?? this.containerId,
      connectAddress: connectAddress ?? this.connectAddress,
      port: port ?? this.port,
      protocol: protocol ?? this.protocol,
      dockerImage: dockerImage ?? this.dockerImage,
      dockerTag: dockerTag ?? this.dockerTag,
      maxPlayers: maxPlayers ?? this.maxPlayers,
      onlinePlayers: onlinePlayers ?? this.onlinePlayers,
      memoryLimitMb: memoryLimitMb ?? this.memoryLimitMb,
      cpuLimitCores: cpuLimitCores ?? this.cpuLimitCores,
      cpuPercent: cpuPercent ?? this.cpuPercent,
      memoryUsedMb: memoryUsedMb ?? this.memoryUsedMb,
      config: config ?? this.config,
      lastActivityAt: lastActivityAt ?? this.lastActivityAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class CreateServerRequest {
  const CreateServerRequest({
    required this.name,
    required this.templateId,
    this.hostId,
    this.port,
    required this.maxPlayers,
    required this.memoryLimitMb,
    this.cpuLimitCores = 2.0,
    this.dockerImage,
    this.dockerTag,
    this.envVars,
    this.properties,
    this.volumeMounts,
    this.startupCommand,
    this.autoSleep,
  });

  final String name;
  final String templateId;
  final String? hostId;
  final int? port;
  final int maxPlayers;
  final int memoryLimitMb;
  final double cpuLimitCores;
  final String? dockerImage;
  final String? dockerTag;
  final Map<String, String>? envVars;
  final Map<String, String>? properties;
  final List<String>? volumeMounts;
  final String? startupCommand;
  final AutoSleepConfig? autoSleep;

  factory CreateServerRequest.fromJson(Map<String, dynamic> json) {
    return CreateServerRequest(
      name: _asString(json['name']),
      templateId: _asString(json['templateId']),
      hostId: json['hostId'] == null ? null : _asString(json['hostId']),
      port: json['port'] == null ? null : _asInt(json['port']),
      maxPlayers: _asInt(json['maxPlayers'], 10),
      memoryLimitMb: _asInt(json['memoryLimitMb'], 2048),
      cpuLimitCores: _asDouble(json['cpuLimitCores'], 2.0),
      dockerImage: json['dockerImage'] == null ? null : _asString(json['dockerImage']),
      dockerTag: json['dockerTag'] == null ? null : _asString(json['dockerTag']),
      envVars: json['envVars'] == null ? null : _asStringMap(json['envVars']),
      properties: json['properties'] == null ? null : _asStringMap(json['properties']),
      volumeMounts: json['volumeMounts'] == null ? null : _asStringList(json['volumeMounts']),
      startupCommand: json['startupCommand'] == null ? null : _asString(json['startupCommand']),
      autoSleep: json['autoSleep'] is Map
          ? AutoSleepConfig.fromJson(
              (json['autoSleep'] as Map).cast<String, dynamic>(),
            )
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'templateId': templateId,
    if (hostId != null && hostId!.isNotEmpty) 'hostId': hostId,
    if (port != null && port! > 0) 'port': port,
    'maxPlayers': maxPlayers,
    'memoryLimitMb': memoryLimitMb,
    'cpuLimitCores': cpuLimitCores,
    if (dockerImage != null && dockerImage!.isNotEmpty) 'dockerImage': dockerImage,
    if (dockerTag != null && dockerTag!.isNotEmpty) 'dockerTag': dockerTag,
    if (envVars != null) 'envVars': envVars,
    if (properties != null) 'properties': properties,
    if (volumeMounts != null) 'volumeMounts': volumeMounts,
    if (startupCommand != null && startupCommand!.isNotEmpty)
      'startupCommand': startupCommand,
    if (autoSleep != null) 'autoSleep': autoSleep!.toJson(),
  };

  CreateServerRequest copyWith({
    String? name,
    String? templateId,
    String? hostId,
    int? port,
    int? maxPlayers,
    int? memoryLimitMb,
    double? cpuLimitCores,
    String? dockerImage,
    String? dockerTag,
    Map<String, String>? envVars,
    Map<String, String>? properties,
    List<String>? volumeMounts,
    String? startupCommand,
    AutoSleepConfig? autoSleep,
  }) {
    return CreateServerRequest(
      name: name ?? this.name,
      templateId: templateId ?? this.templateId,
      hostId: hostId ?? this.hostId,
      port: port ?? this.port,
      maxPlayers: maxPlayers ?? this.maxPlayers,
      memoryLimitMb: memoryLimitMb ?? this.memoryLimitMb,
      cpuLimitCores: cpuLimitCores ?? this.cpuLimitCores,
      dockerImage: dockerImage ?? this.dockerImage,
      dockerTag: dockerTag ?? this.dockerTag,
      envVars: envVars ?? this.envVars,
      properties: properties ?? this.properties,
      volumeMounts: volumeMounts ?? this.volumeMounts,
      startupCommand: startupCommand ?? this.startupCommand,
      autoSleep: autoSleep ?? this.autoSleep,
    );
  }
}

class MetricsPoint {
  const MetricsPoint({
    required this.timestamp,
    required this.cpuPercent,
    required this.memoryUsedMb,
    required this.memoryLimitMb,
    required this.onlinePlayers,
    required this.tps,
  });

  final DateTime timestamp;
  final double cpuPercent;
  final int memoryUsedMb;
  final int memoryLimitMb;
  final int onlinePlayers;
  final double tps;

  factory MetricsPoint.fromJson(Map<String, dynamic> json) {
    return MetricsPoint(
      timestamp: _asDateTime(json['timestamp']),
      cpuPercent: _asDouble(json['cpuPercent']),
      memoryUsedMb: _asInt(json['memoryUsedMb']),
      memoryLimitMb: _asInt(json['memoryLimitMb']),
      onlinePlayers: _asInt(json['onlinePlayers']),
      tps: _asDouble(json['tps'], 20.0),
    );
  }

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp.toUtc().toIso8601String(),
    'cpuPercent': cpuPercent,
    'memoryUsedMb': memoryUsedMb,
    'memoryLimitMb': memoryLimitMb,
    'onlinePlayers': onlinePlayers,
    'tps': tps,
  };

  MetricsPoint copyWith({
    DateTime? timestamp,
    double? cpuPercent,
    int? memoryUsedMb,
    int? memoryLimitMb,
    int? onlinePlayers,
    double? tps,
  }) {
    return MetricsPoint(
      timestamp: timestamp ?? this.timestamp,
      cpuPercent: cpuPercent ?? this.cpuPercent,
      memoryUsedMb: memoryUsedMb ?? this.memoryUsedMb,
      memoryLimitMb: memoryLimitMb ?? this.memoryLimitMb,
      onlinePlayers: onlinePlayers ?? this.onlinePlayers,
      tps: tps ?? this.tps,
    );
  }
}

class OnlinePlayer {
  const OnlinePlayer({
    required this.name,
    required this.uuid,
    required this.joinedAt,
    required this.pingMs,
    this.isOp = false,
  });

  final String name;
  final String uuid;
  final DateTime joinedAt;
  final int pingMs;
  final bool isOp;

  factory OnlinePlayer.fromJson(Map<String, dynamic> json) {
    return OnlinePlayer(
      name: _asString(json['name']),
      uuid: _asString(json['uuid']),
      joinedAt: _asDateTime(json['joinedAt']),
      pingMs: _asInt(json['pingMs']),
      isOp: _asBool(json['isOp']),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'uuid': uuid,
    'joinedAt': joinedAt.toUtc().toIso8601String(),
    'pingMs': pingMs,
    'isOp': isOp,
  };

  OnlinePlayer copyWith({
    String? name,
    String? uuid,
    DateTime? joinedAt,
    int? pingMs,
    bool? isOp,
  }) {
    return OnlinePlayer(
      name: name ?? this.name,
      uuid: uuid ?? this.uuid,
      joinedAt: joinedAt ?? this.joinedAt,
      pingMs: pingMs ?? this.pingMs,
      isOp: isOp ?? this.isOp,
    );
  }
}

class ServerMetricsSnapshot {
  const ServerMetricsSnapshot({
    required this.current,
    this.history = const [],
    this.players = const [],
  });

  final MetricsPoint current;
  final List<MetricsPoint> history;
  final List<OnlinePlayer> players;

  factory ServerMetricsSnapshot.fromJson(Map<String, dynamic> json) {
    final historyRaw = json['history'];
    final playersRaw = json['players'];
    return ServerMetricsSnapshot(
      current: json['current'] is Map
          ? MetricsPoint.fromJson(
              (json['current'] as Map).cast<String, dynamic>(),
            )
          : MetricsPoint(
              timestamp: DateTime.now().toUtc(),
              cpuPercent: 0,
              memoryUsedMb: 0,
              memoryLimitMb: 0,
              onlinePlayers: 0,
              tps: 20.0,
            ),
      history: historyRaw is List
          ? historyRaw
                .whereType<Map>()
                .map((e) => MetricsPoint.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
      players: playersRaw is List
          ? playersRaw
                .whereType<Map>()
                .map((e) => OnlinePlayer.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'current': current.toJson(),
    'history': history.map((e) => e.toJson()).toList(),
    'players': players.map((e) => e.toJson()).toList(),
  };

  ServerMetricsSnapshot copyWith({
    MetricsPoint? current,
    List<MetricsPoint>? history,
    List<OnlinePlayer>? players,
  }) {
    return ServerMetricsSnapshot(
      current: current ?? this.current,
      history: history ?? this.history,
      players: players ?? this.players,
    );
  }
}

class ConsoleLogEntry {
  const ConsoleLogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final String id;
  final DateTime timestamp;
  final String level; // "info" | "warn" | "error" | "cmd" | "system"
  final String message;

  factory ConsoleLogEntry.fromJson(Map<String, dynamic> json) {
    return ConsoleLogEntry(
      id: _asString(json['id']),
      timestamp: _asDateTime(json['timestamp']),
      level: _asString(json['level'], 'info'),
      message: _asString(json['message']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'level': level,
    'message': message,
  };

  ConsoleLogEntry copyWith({
    String? id,
    DateTime? timestamp,
    String? level,
    String? message,
  }) {
    return ConsoleLogEntry(
      id: id ?? this.id,
      timestamp: timestamp ?? this.timestamp,
      level: level ?? this.level,
      message: message ?? this.message,
    );
  }
}

class CommandResult {
  const CommandResult({required this.output, required this.timestamp});

  final String output;
  final DateTime timestamp;

  factory CommandResult.fromJson(Map<String, dynamic> json) {
    return CommandResult(
      output: _asString(json['output']),
      timestamp: _asDateTime(json['timestamp']),
    );
  }

  Map<String, dynamic> toJson() => {
    'output': output,
    'timestamp': timestamp.toUtc().toIso8601String(),
  };

  CommandResult copyWith({String? output, DateTime? timestamp}) {
    return CommandResult(
      output: output ?? this.output,
      timestamp: timestamp ?? this.timestamp,
    );
  }
}

class UpdateConfigResult {
  const UpdateConfigResult({required this.config, required this.server});

  final ServerConfig config;
  final GameServer server;

  factory UpdateConfigResult.fromJson(Map<String, dynamic> json) {
    return UpdateConfigResult(
      config: ServerConfig.fromJson(
        (json['config'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      server: GameServer.fromJson(
        (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'config': config.toJson(),
    'server': server.toJson(),
  };

  UpdateConfigResult copyWith({ServerConfig? config, GameServer? server}) {
    return UpdateConfigResult(
      config: config ?? this.config,
      server: server ?? this.server,
    );
  }
}

class BackupRecord {
  const BackupRecord({
    required this.id,
    required this.serverId,
    required this.label,
    required this.sizeBytes,
    required this.createdAt,
    required this.filePath,
  });

  final String id;
  final String serverId;
  final String label;
  final int sizeBytes;
  final DateTime createdAt;
  final String filePath;

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    if (sizeBytes < 1024 * 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  factory BackupRecord.fromJson(Map<String, dynamic> json) {
    return BackupRecord(
      id: _asString(json['id']),
      serverId: _asString(json['serverId']),
      label: _asString(json['label']),
      sizeBytes: _asInt(json['sizeBytes']),
      createdAt: _asDateTime(json['createdAt']),
      filePath: _asString(json['filePath']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'serverId': serverId,
    'label': label,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'filePath': filePath,
  };

  BackupRecord copyWith({
    String? id,
    String? serverId,
    String? label,
    int? sizeBytes,
    DateTime? createdAt,
    String? filePath,
  }) {
    return BackupRecord(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      label: label ?? this.label,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      createdAt: createdAt ?? this.createdAt,
      filePath: filePath ?? this.filePath,
    );
  }
}

class BackupRestoreResult {
  const BackupRestoreResult({required this.server, required this.message});

  final GameServer server;
  final String message;

  factory BackupRestoreResult.fromJson(Map<String, dynamic> json) {
    return BackupRestoreResult(
      server: GameServer.fromJson(
        (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      message: _asString(json['message']),
    );
  }

  Map<String, dynamic> toJson() => {
    'server': server.toJson(),
    'message': message,
  };

  BackupRestoreResult copyWith({GameServer? server, String? message}) {
    return BackupRestoreResult(
      server: server ?? this.server,
      message: message ?? this.message,
    );
  }
}

class RoomPlayer {
  const RoomPlayer({
    required this.id,
    required this.name,
    this.isHost = false,
    this.isReady = false,
    required this.joinedAt,
  });

  final String id;
  final String name;
  final bool isHost;
  final bool isReady;
  final DateTime joinedAt;

  factory RoomPlayer.fromJson(Map<String, dynamic> json) {
    return RoomPlayer(
      id: _asString(json['id']),
      name: _asString(json['name']),
      isHost: _asBool(json['isHost']),
      isReady: _asBool(json['isReady']),
      joinedAt: _asDateTime(json['joinedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'isHost': isHost,
    'isReady': isReady,
    'joinedAt': joinedAt.toUtc().toIso8601String(),
  };

  RoomPlayer copyWith({
    String? id,
    String? name,
    bool? isHost,
    bool? isReady,
    DateTime? joinedAt,
  }) {
    return RoomPlayer(
      id: id ?? this.id,
      name: name ?? this.name,
      isHost: isHost ?? this.isHost,
      isReady: isReady ?? this.isReady,
      joinedAt: joinedAt ?? this.joinedAt,
    );
  }
}

class RoomMessage {
  const RoomMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.timestamp,
    this.type = 'chat',
  });

  final String id;
  final String sender;
  final String text;
  final DateTime timestamp;
  final String type; // "chat" | "system" | "event"

  factory RoomMessage.fromJson(Map<String, dynamic> json) {
    return RoomMessage(
      id: _asString(json['id']),
      sender: _asString(json['sender']),
      text: _asString(json['text']),
      timestamp: _asDateTime(json['timestamp']),
      type: _asString(json['type'], 'chat'),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sender': sender,
    'text': text,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'type': type,
  };

  RoomMessage copyWith({
    String? id,
    String? sender,
    String? text,
    DateTime? timestamp,
    String? type,
  }) {
    return RoomMessage(
      id: id ?? this.id,
      sender: sender ?? this.sender,
      text: text ?? this.text,
      timestamp: timestamp ?? this.timestamp,
      type: type ?? this.type,
    );
  }
}

class LanRoomState {
  const LanRoomState({
    this.isSupported = true,
    this.isRunning = false,
    this.roomCode = '',
    this.serverName = '',
    this.hostAddress = '',
    this.localIp = '',
    this.port = 0,
    this.wsUrl = '',
    this.infoUrl = '',
    this.state = 'idle',
    this.players = const [],
    this.messages = const [],
    this.error,
  });

  final bool isSupported;
  final bool isRunning;
  final String roomCode;
  final String serverName;
  final String hostAddress;
  final String localIp;
  final int port;
  final String wsUrl;
  final String infoUrl;
  final String state; // "idle" | "waiting" | "in_game" | "error"
  final List<RoomPlayer> players;
  final List<RoomMessage> messages;
  final String? error;

  factory LanRoomState.fromJson(Map<String, dynamic> json) {
    final playersRaw = json['players'];
    final messagesRaw = json['messages'];
    return LanRoomState(
      isSupported: _asBool(json['isSupported'], true),
      isRunning: _asBool(json['isRunning'], false),
      roomCode: _asString(json['roomCode']),
      serverName: _asString(json['serverName']),
      hostAddress: _asString(json['hostAddress']),
      localIp: _asString(json['localIp']),
      port: _asInt(json['port']),
      wsUrl: _asString(json['wsUrl']),
      infoUrl: _asString(json['infoUrl']),
      state: _asString(json['state'], 'waiting'),
      players: playersRaw is List
          ? playersRaw
                .whereType<Map>()
                .map((e) => RoomPlayer.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
      messages: messagesRaw is List
          ? messagesRaw
                .whereType<Map>()
                .map((e) => RoomMessage.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
      error: json['error'] == null ? null : _asString(json['error']),
    );
  }

  Map<String, dynamic> toJson() => {
    'isSupported': isSupported,
    'isRunning': isRunning,
    'roomCode': roomCode,
    'serverName': serverName,
    'hostAddress': hostAddress,
    'localIp': localIp,
    'port': port,
    'wsUrl': wsUrl,
    'infoUrl': infoUrl,
    'state': state,
    'players': players.map((e) => e.toJson()).toList(),
    'messages': messages.map((e) => e.toJson()).toList(),
    if (error != null) 'error': error,
  };

  LanRoomState copyWith({
    bool? isSupported,
    bool? isRunning,
    String? roomCode,
    String? serverName,
    String? hostAddress,
    String? localIp,
    int? port,
    String? wsUrl,
    String? infoUrl,
    String? state,
    List<RoomPlayer>? players,
    List<RoomMessage>? messages,
    String? error,
    bool clearError = false,
  }) {
    return LanRoomState(
      isSupported: isSupported ?? this.isSupported,
      isRunning: isRunning ?? this.isRunning,
      roomCode: roomCode ?? this.roomCode,
      serverName: serverName ?? this.serverName,
      hostAddress: hostAddress ?? this.hostAddress,
      localIp: localIp ?? this.localIp,
      port: port ?? this.port,
      wsUrl: wsUrl ?? this.wsUrl,
      infoUrl: infoUrl ?? this.infoUrl,
      state: state ?? this.state,
      players: players ?? this.players,
      messages: messages ?? this.messages,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class ConsoleStreamEvent {
  const ConsoleStreamEvent({
    required this.type,
    this.entry,
    this.data,
    this.players,
    this.status,
  });

  final String type; // "log" | "metrics" | "status"
  final ConsoleLogEntry? entry;
  final MetricsPoint? data;
  final List<OnlinePlayer>? players;
  final String? status;

  factory ConsoleStreamEvent.log(ConsoleLogEntry entry) =>
      ConsoleStreamEvent(type: 'log', entry: entry);

  factory ConsoleStreamEvent.metrics(
    MetricsPoint data, [
    List<OnlinePlayer> players = const [],
  ]) => ConsoleStreamEvent(type: 'metrics', data: data, players: players);

  factory ConsoleStreamEvent.status(String status) =>
      ConsoleStreamEvent(type: 'status', status: status);

  factory ConsoleStreamEvent.fromJson(Map<String, dynamic> json) {
    final type = _asString(json['type']);
    switch (type) {
      case 'log':
        return ConsoleStreamEvent(
          type: 'log',
          entry: json['entry'] is Map
              ? ConsoleLogEntry.fromJson(
                  (json['entry'] as Map).cast<String, dynamic>(),
                )
              : null,
        );
      case 'metrics':
        final playersRaw = json['players'];
        return ConsoleStreamEvent(
          type: 'metrics',
          data: json['data'] is Map
              ? MetricsPoint.fromJson(
                  (json['data'] as Map).cast<String, dynamic>(),
                )
              : null,
          players: playersRaw is List
              ? playersRaw
                    .whereType<Map>()
                    .map((e) => OnlinePlayer.fromJson(e.cast<String, dynamic>()))
                    .toList()
              : const [],
        );
      case 'status':
        return ConsoleStreamEvent(
          type: 'status',
          status: _asString(json['status']),
        );
      default:
        return ConsoleStreamEvent(
          type: type,
          status: json['status'] == null ? null : _asString(json['status']),
        );
    }
  }

  Map<String, dynamic> toJson() {
    switch (type) {
      case 'log':
        return {'type': type, if (entry != null) 'entry': entry!.toJson()};
      case 'metrics':
        return {
          'type': type,
          if (data != null) 'data': data!.toJson(),
          'players': (players ?? const []).map((e) => e.toJson()).toList(),
        };
      case 'status':
        return {'type': type, if (status != null) 'status': status};
      default:
        return {'type': type, if (status != null) 'status': status};
    }
  }

  ConsoleStreamEvent copyWith({
    String? type,
    ConsoleLogEntry? entry,
    MetricsPoint? data,
    List<OnlinePlayer>? players,
    String? status,
  }) {
    return ConsoleStreamEvent(
      type: type ?? this.type,
      entry: entry ?? this.entry,
      data: data ?? this.data,
      players: players ?? this.players,
      status: status ?? this.status,
    );
  }
}

class ServerWorld {
  const ServerWorld({
    required this.id,
    required this.name,
    required this.edition,
    this.path = '',
    this.active = false,
    this.sizeBytes = 0,
    this.seed = '',
    this.levelType = 'default',
    this.gameMode = 'survival',
    this.difficulty = 'normal',
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String edition; // 'java' | 'bedrock'
  final String path;
  final bool active;
  final int sizeBytes;
  final String seed;
  final String levelType;
  final String gameMode;
  final String difficulty;
  final DateTime updatedAt;

  factory ServerWorld.fromJson(Map<String, dynamic> json) {
    return ServerWorld(
      id: _asString(json['id']),
      name: _asString(json['name']),
      edition: _asString(json['edition'], 'java'),
      path: _asString(json['path']),
      active: _asBool(json['active']),
      sizeBytes: _asInt(json['sizeBytes']),
      seed: _asString(json['seed']),
      levelType: _asString(json['levelType'], 'default'),
      gameMode: _asString(json['gameMode'], 'survival'),
      difficulty: _asString(json['difficulty'], 'normal'),
      updatedAt: _asDateTime(json['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'edition': edition,
    'path': path,
    'active': active,
    'sizeBytes': sizeBytes,
    'seed': seed,
    'levelType': levelType,
    'gameMode': gameMode,
    'difficulty': difficulty,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  ServerWorld copyWith({
    String? id,
    String? name,
    String? edition,
    String? path,
    bool? active,
    int? sizeBytes,
    String? seed,
    String? levelType,
    String? gameMode,
    String? difficulty,
    DateTime? updatedAt,
  }) {
    return ServerWorld(
      id: id ?? this.id,
      name: name ?? this.name,
      edition: edition ?? this.edition,
      path: path ?? this.path,
      active: active ?? this.active,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      seed: seed ?? this.seed,
      levelType: levelType ?? this.levelType,
      gameMode: gameMode ?? this.gameMode,
      difficulty: difficulty ?? this.difficulty,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ServerWorldsSnapshot {
  const ServerWorldsSnapshot({
    required this.edition,
    required this.activeWorld,
    required this.worlds,
  });

  final String edition;
  final String activeWorld;
  final List<ServerWorld> worlds;

  factory ServerWorldsSnapshot.fromJson(Map<String, dynamic> json) {
    final raw = json['worlds'];
    return ServerWorldsSnapshot(
      edition: _asString(json['edition'], 'java'),
      activeWorld: _asString(json['activeWorld'], 'world'),
      worlds: raw is List
          ? raw
                .whereType<Map>()
                .map((e) => ServerWorld.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
    );
  }
}

class ServerContentItem {
  const ServerContentItem({
    required this.id,
    required this.category,
    required this.name,
    required this.fileName,
    this.sizeBytes = 0,
    this.enabled = true,
    this.packUuid = '',
    this.packVersion = '',
    this.description = '',
    required this.updatedAt,
  });

  final String id;
  final String category; // mods | resourcepacks | datapacks | behavior_packs | resource_packs
  final String name;
  final String fileName;
  final int sizeBytes;
  final bool enabled;
  final String packUuid;
  final String packVersion;
  final String description;
  final DateTime updatedAt;

  factory ServerContentItem.fromJson(Map<String, dynamic> json) {
    return ServerContentItem(
      id: _asString(json['id']),
      category: _asString(json['category']),
      name: _asString(json['name']),
      fileName: _asString(json['fileName']),
      sizeBytes: _asInt(json['sizeBytes']),
      enabled: _asBool(json['enabled'], true),
      packUuid: _asString(json['packUuid']),
      packVersion: _asString(json['packVersion']),
      description: _asString(json['description']),
      updatedAt: _asDateTime(json['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category,
    'name': name,
    'fileName': fileName,
    'sizeBytes': sizeBytes,
    'enabled': enabled,
    'packUuid': packUuid,
    'packVersion': packVersion,
    'description': description,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  ServerContentItem copyWith({
    String? id,
    String? category,
    String? name,
    String? fileName,
    int? sizeBytes,
    bool? enabled,
    String? packUuid,
    String? packVersion,
    String? description,
    DateTime? updatedAt,
  }) {
    return ServerContentItem(
      id: id ?? this.id,
      category: category ?? this.category,
      name: name ?? this.name,
      fileName: fileName ?? this.fileName,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      enabled: enabled ?? this.enabled,
      packUuid: packUuid ?? this.packUuid,
      packVersion: packVersion ?? this.packVersion,
      description: description ?? this.description,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ServerContentSnapshot {
  const ServerContentSnapshot({
    required this.edition,
    required this.categories,
    required this.items,
  });

  final String edition;
  final List<String> categories;
  final List<ServerContentItem> items;

  factory ServerContentSnapshot.fromJson(Map<String, dynamic> json) {
    final cats = json['categories'];
    final raw = json['items'];
    return ServerContentSnapshot(
      edition: _asString(json['edition'], 'java'),
      categories: cats is List
          ? cats.map((e) => e.toString()).toList()
          : const [],
      items: raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) => ServerContentItem.fromJson(e.cast<String, dynamic>()),
                )
                .toList()
          : const [],
    );
  }
}

class CloudVpsRegion {
  const CloudVpsRegion({
    required this.code,
    required this.name,
    required this.country,
    required this.pingHint,
  });

  final String code;
  final String name;
  final String country;
  final String pingHint;

  factory CloudVpsRegion.fromJson(Map<String, dynamic> json) {
    return CloudVpsRegion(
      code: _asString(json['code']),
      name: _asString(json['name']),
      country: _asString(json['country']),
      pingHint: _asString(json['pingHint']),
    );
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'country': country,
    'pingHint': pingHint,
  };
}

class CloudVpsPlan {
  const CloudVpsPlan({
    required this.id,
    required this.name,
    required this.provider,
    required this.providerPlanCode,
    required this.vcpu,
    required this.memoryGb,
    required this.storageGb,
    required this.bandwidthTb,
    required this.recommendedPlayers,
    required this.wholesaleUsd,
    required this.retailJpy,
    required this.marginJpy,
    required this.marginPercent,
    required this.recommendedFor,
  });

  final String id;
  final String name;
  final String provider;
  final String providerPlanCode;
  final int vcpu;
  final int memoryGb;
  final int storageGb;
  final int bandwidthTb;
  final String recommendedPlayers;
  final double wholesaleUsd;
  final int retailJpy;
  final int marginJpy;
  final double marginPercent;
  final String recommendedFor;

  factory CloudVpsPlan.fromJson(Map<String, dynamic> json) {
    return CloudVpsPlan(
      id: _asString(json['id']),
      name: _asString(json['name']),
      provider: _asString(json['provider'], 'simulated'),
      providerPlanCode: _asString(json['providerPlanCode']),
      vcpu: _asInt(json['vcpu']),
      memoryGb: _asInt(json['memoryGb']),
      storageGb: _asInt(json['storageGb']),
      bandwidthTb: _asInt(json['bandwidthTb']),
      recommendedPlayers: _asString(json['recommendedPlayers']),
      wholesaleUsd: _asDouble(json['wholesaleUsd']),
      retailJpy: _asInt(json['retailJpy']),
      marginJpy: _asInt(json['marginJpy']),
      marginPercent: _asDouble(json['marginPercent']),
      recommendedFor: _asString(json['recommendedFor']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'provider': provider,
    'providerPlanCode': providerPlanCode,
    'vcpu': vcpu,
    'memoryGb': memoryGb,
    'storageGb': storageGb,
    'bandwidthTb': bandwidthTb,
    'recommendedPlayers': recommendedPlayers,
    'wholesaleUsd': wholesaleUsd,
    'retailJpy': retailJpy,
    'marginJpy': marginJpy,
    'marginPercent': marginPercent,
    'recommendedFor': recommendedFor,
  };
}

class CloudVpsCatalog {
  const CloudVpsCatalog({
    required this.method,
    required this.provider,
    required this.providerMode,
    required this.billingMode,
    required this.fxUsdJpy,
    required this.maxActivePerUser,
    required this.regions,
    required this.plans,
  });

  final String method;
  final String provider;
  final String providerMode;
  final String billingMode;
  final double fxUsdJpy;
  final int maxActivePerUser;
  final List<CloudVpsRegion> regions;
  final List<CloudVpsPlan> plans;

  bool get isLiveProvider => providerMode == 'live';

  factory CloudVpsCatalog.fromJson(Map<String, dynamic> json) {
    final rawRegions = json['regions'];
    final rawPlans = json['plans'];
    return CloudVpsCatalog(
      method: _asString(json['method'], 'method_a_dedicated_vps'),
      provider: _asString(json['provider'], 'simulated'),
      providerMode: _asString(json['providerMode'], 'simulated'),
      billingMode: _asString(json['billingMode'], 'simulated'),
      fxUsdJpy: _asDouble(json['fxUsdJpy'], 155),
      maxActivePerUser: _asInt(json['maxActivePerUser'], 5),
      regions: rawRegions is List
          ? rawRegions
                .whereType<Map>()
                .map((e) => CloudVpsRegion.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
      plans: rawPlans is List
          ? rawPlans
                .whereType<Map>()
                .map((e) => CloudVpsPlan.fromJson(e.cast<String, dynamic>()))
                .toList()
          : const [],
    );
  }
}

class CloudVpsInstance {
  const CloudVpsInstance({
    required this.id,
    required this.userId,
    required this.name,
    required this.provider,
    required this.providerMode,
    required this.externalId,
    required this.planId,
    required this.planName,
    required this.region,
    required this.regionName,
    required this.templateId,
    required this.templateName,
    required this.status,
    required this.ipv4,
    required this.hostname,
    required this.gamePort,
    required this.connectAddress,
    required this.hostNodeId,
    required this.serverId,
    required this.vcpu,
    required this.memoryGb,
    required this.storageGb,
    required this.wholesaleUsd,
    required this.retailJpy,
    required this.marginJpy,
    required this.billingChannel,
    required this.billingStatus,
    required this.nextBillingAt,
    required this.sshDisabled,
    required this.cloudInitPreview,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String userId;
  final String name;
  final String provider;
  final String providerMode;
  final String externalId;
  final String planId;
  final String planName;
  final String region;
  final String regionName;
  final String templateId;
  final String templateName;
  final String status;
  final String ipv4;
  final String hostname;
  final int gamePort;
  final String connectAddress;
  final String hostNodeId;
  final String serverId;
  final int vcpu;
  final int memoryGb;
  final int storageGb;
  final double wholesaleUsd;
  final int retailJpy;
  final int marginJpy;
  final String billingChannel;
  final String billingStatus;
  final DateTime nextBillingAt;
  final bool sshDisabled;
  final String cloudInitPreview;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isActive => status == 'active';
  bool get isSuspended => status == 'suspended';

  factory CloudVpsInstance.fromJson(Map<String, dynamic> json) {
    return CloudVpsInstance(
      id: _asString(json['id']),
      userId: _asString(json['userId']),
      name: _asString(json['name']),
      provider: _asString(json['provider'], 'simulated'),
      providerMode: _asString(json['providerMode'], 'simulated'),
      externalId: _asString(json['externalId']),
      planId: _asString(json['planId']),
      planName: _asString(json['planName']),
      region: _asString(json['region']),
      regionName: _asString(json['regionName']),
      templateId: _asString(json['templateId']),
      templateName: _asString(json['templateName']),
      status: _asString(json['status'], 'stopped'),
      ipv4: _asString(json['ipv4']),
      hostname: _asString(json['hostname']),
      gamePort: _asInt(json['gamePort'], 25565),
      connectAddress: _asString(json['connectAddress']),
      hostNodeId: _asString(json['hostNodeId']),
      serverId: _asString(json['serverId']),
      vcpu: _asInt(json['vcpu']),
      memoryGb: _asInt(json['memoryGb']),
      storageGb: _asInt(json['storageGb']),
      wholesaleUsd: _asDouble(json['wholesaleUsd']),
      retailJpy: _asInt(json['retailJpy']),
      marginJpy: _asInt(json['marginJpy']),
      billingChannel: _asString(json['billingChannel'], 'stripe_web'),
      billingStatus: _asString(json['billingStatus'], 'active'),
      nextBillingAt: _asDateTime(json['nextBillingAt']),
      sshDisabled: _asBool(json['sshDisabled'], true),
      cloudInitPreview: _asString(json['cloudInitPreview']),
      createdAt: _asDateTime(json['createdAt']),
      updatedAt: _asDateTime(json['updatedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'userId': userId,
    'name': name,
    'provider': provider,
    'providerMode': providerMode,
    'externalId': externalId,
    'planId': planId,
    'planName': planName,
    'region': region,
    'regionName': regionName,
    'templateId': templateId,
    'templateName': templateName,
    'status': status,
    'ipv4': ipv4,
    'hostname': hostname,
    'gamePort': gamePort,
    'connectAddress': connectAddress,
    'hostNodeId': hostNodeId,
    'serverId': serverId,
    'vcpu': vcpu,
    'memoryGb': memoryGb,
    'storageGb': storageGb,
    'wholesaleUsd': wholesaleUsd,
    'retailJpy': retailJpy,
    'marginJpy': marginJpy,
    'billingChannel': billingChannel,
    'billingStatus': billingStatus,
    'nextBillingAt': nextBillingAt.toUtc().toIso8601String(),
    'sshDisabled': sshDisabled,
    'cloudInitPreview': cloudInitPreview,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  CloudVpsInstance copyWith({
    String? status,
    String? billingStatus,
    DateTime? updatedAt,
  }) {
    return CloudVpsInstance(
      id: id,
      userId: userId,
      name: name,
      provider: provider,
      providerMode: providerMode,
      externalId: externalId,
      planId: planId,
      planName: planName,
      region: region,
      regionName: regionName,
      templateId: templateId,
      templateName: templateName,
      status: status ?? this.status,
      ipv4: ipv4,
      hostname: hostname,
      gamePort: gamePort,
      connectAddress: connectAddress,
      hostNodeId: hostNodeId,
      serverId: serverId,
      vcpu: vcpu,
      memoryGb: memoryGb,
      storageGb: storageGb,
      wholesaleUsd: wholesaleUsd,
      retailJpy: retailJpy,
      marginJpy: marginJpy,
      billingChannel: billingChannel,
      billingStatus: billingStatus ?? this.billingStatus,
      nextBillingAt: nextBillingAt,
      sshDisabled: sshDisabled,
      cloudInitPreview: cloudInitPreview,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class CloudVpsOrderRequest {
  const CloudVpsOrderRequest({
    required this.name,
    required this.planId,
    required this.region,
    required this.templateId,
    this.billingChannel = 'stripe_web',
    this.autoStart = true,
  });

  final String name;
  final String planId;
  final String region;
  final String templateId;
  final String billingChannel;
  final bool autoStart;

  Map<String, dynamic> toJson() => {
    'name': name,
    'planId': planId,
    'region': region,
    'templateId': templateId,
    'billingChannel': billingChannel,
    'autoStart': autoStart,
  };
}

class CloudVpsOrderResult {
  const CloudVpsOrderResult({
    required this.instance,
    required this.host,
    required this.server,
    required this.checkoutMode,
  });

  final CloudVpsInstance instance;
  final HostNode host;
  final GameServer server;
  final String checkoutMode;

  factory CloudVpsOrderResult.fromJson(Map<String, dynamic> json) {
    return CloudVpsOrderResult(
      instance: CloudVpsInstance.fromJson(
        (json['instance'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      host: HostNode.fromJson(
        (json['host'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      server: GameServer.fromJson(
        (json['server'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      checkoutMode: _asString(json['checkoutMode'], 'simulated'),
    );
  }
}
