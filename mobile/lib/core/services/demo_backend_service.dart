import 'dart:async';
import 'dart:math';

import '../models/models.dart';
import 'game_server_repository.dart';

/// Offline in-app simulator implementing [GameServerRepository] with live ticks and 8 templates.
class DemoGameServerRepository implements GameServerRepository {
  DemoGameServerRepository({
    this._baseUrl = 'demo://local',
    this._token,
    this.enableLiveUpdates = true,
    this.tickInterval = const Duration(seconds: 3),
  }) {
    _seedData();
    if (enableLiveUpdates) {
      _ticker = Timer.periodic(tickInterval, (_) => _onTick());
    }
  }

  final bool enableLiveUpdates;
  final Duration tickInterval;
  final Random _random = Random(42);

  String _baseUrl;
  String? _token;
  bool _disposed = false;
  int _seq = 1;
  Timer? _ticker;

  final Map<String, ({String password, UserProfile user})> _users = {};
  final Map<String, String> _tokens = {};
  final List<HostNode> _hosts = [];
  final List<GameTemplate> _templates = [];
  final Map<String, GameServer> _servers = {};
  final Map<String, List<MetricsPoint>> _metricsHistory = {};
  final Map<String, List<OnlinePlayer>> _players = {};
  final Map<String, List<ConsoleLogEntry>> _logs = {};
  final Map<String, List<BackupRecord>> _backups = {};
  final Map<String, List<ServerWorld>> _worlds = {};
  final Map<String, List<ServerContentItem>> _content = {};
  final List<CloudVpsInstance> _cloudVpsInstances = [];
  final Map<String, Set<String>> _ops = {};
  final Map<String, StreamController<ConsoleStreamEvent>> _consoleControllers =
      {};

  static const String demoEmail = 'demo@gameforge.app';
  static const String demoPassword = 'demo1234';
  static const String _defaultDemoUserId = 'usr_demo_admin';
  static const String _defaultDemoToken = 'demo-jwt-token-gameforge';

  @override
  String get baseUrl => _baseUrl;

  @override
  String? get token => _token;

  @override
  void setBaseUrl(String baseUrl) {
    _baseUrl = baseUrl;
  }

  @override
  void setToken(String? token) {
    _token = (token != null && token.isNotEmpty) ? token : null;
  }

  String _nextId(String prefix) {
    _seq += 1;
    return '${prefix}_$_seq';
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw const ApiException(0, 'DemoGameServerRepository は既に破棄されています。');
    }
  }

  void _seedData() {
    final now = DateTime.now().toUtc();

    final demoUser = UserProfile(
      id: _defaultDemoUserId,
      email: demoEmail,
      displayName: 'Demo Admin',
      createdAt: now.subtract(const Duration(days: 30)),
    );
    _users[demoEmail] = (password: demoPassword, user: demoUser);
    _tokens[_defaultDemoToken] = demoEmail;

    _templates.addAll(_buildSeedTemplates());

    _hosts.addAll([
      HostNode(
        id: 'host_demo',
        name: '内蔵デモホスト',
        baseUrl: 'demo://local',
        region: 'local',
        tags: const ['demo', 'offline'],
        isLocal: true,
        status: 'online',
        latencyMs: 2,
        dockerAvailable: false,
        createdAt: now.subtract(const Duration(days: 30)),
      ),
      HostNode(
        id: 'host_home',
        name: '自宅PC (Docker)',
        baseUrl: 'http://192.168.1.50:8080',
        region: 'lan',
        tags: const ['docker', 'home'],
        isLocal: false,
        status: 'online',
        latencyMs: 14,
        dockerAvailable: true,
        createdAt: now.subtract(const Duration(days: 18)),
      ),
      HostNode(
        id: 'host_tokyo',
        name: 'Tokyo VPS',
        baseUrl: 'https://tokyo.gameforge.example.com',
        region: 'ap-northeast-1',
        tags: const ['cloud', 'prod'],
        isLocal: false,
        status: 'online',
        latencyMs: 32,
        dockerAvailable: true,
        createdAt: now.subtract(const Duration(days: 12)),
      ),
    ]);

    // 1. Minecraft Java (running, 3 online players, live curve)
    const mcId = 'srv_mc_survival';
    final mcServer = GameServer(
      id: mcId,
      name: 'マイクラ サバイバル鯖',
      templateId: 'minecraft-java',
      templateName: 'Minecraft Java',
      category: 'sandbox',
      hostId: 'host_demo',
      status: 'running',
      serverRuntimeType: 'mock',
      containerId: 'mock-mc-java-01',
      connectAddress: '192.168.1.50:25565',
      port: 25565,
      protocol: 'tcp',
      dockerImage: 'itzg/minecraft-server',
      dockerTag: 'latest',
      maxPlayers: 20,
      onlinePlayers: 3,
      memoryLimitMb: 4096,
      cpuLimitCores: 2.0,
      cpuPercent: 34.2,
      memoryUsedMb: 2380,
      config: const ServerConfig(
        properties: {
          'difficulty': 'normal',
          'gamemode': 'survival',
          'pvp': 'true',
          'view-distance': '12',
          'motd': 'GameForge サバイバルワールド',
        },
        envVars: {
          'EULA': 'TRUE',
          'TYPE': 'PAPER',
          'VERSION': '1.21.4',
          'MEMORY': '4G',
        },
        volumeMounts: ['/data/minecraft-survival:/data'],
        whitelistEnabled: true,
        whitelist: ['Steve_JP', 'Alex_K', 'Kenta'],
        autoSleep: AutoSleepConfig(
          enabled: true,
          idleMinutes: 20,
          scheduleEnabled: false,
          sleepStartHour: 2,
          sleepEndHour: 7,
        ),
      ),
      lastActivityAt: now,
      createdAt: now.subtract(const Duration(days: 14)),
      updatedAt: now,
    );
    _servers[mcId] = mcServer;
    _players[mcId] = [
      OnlinePlayer(
        name: 'Steve_JP',
        uuid: '8667ba71-b85a-4004-af54-457a9734eed7',
        joinedAt: now.subtract(const Duration(minutes: 42)),
        pingMs: 18,
        isOp: true,
      ),
      OnlinePlayer(
        name: 'Alex_K',
        uuid: 'ec561538-f3fd-461d-aff5-086b22154bce',
        joinedAt: now.subtract(const Duration(minutes: 25)),
        pingMs: 26,
        isOp: false,
      ),
      OnlinePlayer(
        name: 'Kenta',
        uuid: '2a78f3c1-1b2e-4f9a-8c34-9012de34fa56',
        joinedAt: now.subtract(const Duration(minutes: 9)),
        pingMs: 39,
        isOp: false,
      ),
    ];
    _ops[mcId] = {'Steve_JP'};
    _metricsHistory[mcId] = List.generate(20, (index) {
      final t = now.subtract(Duration(seconds: (20 - index) * 15));
      final wave = sin(index * 0.55);
      return MetricsPoint(
        timestamp: t,
        cpuPercent: double.parse((28 + wave * 11 + _random.nextDouble() * 4).toStringAsFixed(1)),
        memoryUsedMb: (2180 + wave * 240 + _random.nextInt(80)).round(),
        memoryLimitMb: 4096,
        onlinePlayers: index < 5 ? 2 : 3,
        tps: double.parse((19.6 + _random.nextDouble() * 0.4).toStringAsFixed(1)),
      );
    });
    _logs[mcId] = [
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 2)),
        level: 'system',
        message: '[GameForge] コンテナ起動: itzg/minecraft-server:latest',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 1, minutes: 59)),
        level: 'info',
        message: 'Starting Minecraft server on *:25565 (Paper 1.21.4)',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 1, minutes: 58)),
        level: 'info',
        message: 'Preparing spawn area: 100%',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 1, minutes: 58)),
        level: 'info',
        message: 'Done (11.428s)! For help, type "help"',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(minutes: 42)),
        level: 'info',
        message: 'Steve_JP joined the game',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(minutes: 25)),
        level: 'info',
        message: 'Alex_K joined the game',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(minutes: 9)),
        level: 'info',
        message: 'Kenta joined the game',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(minutes: 4)),
        level: 'info',
        message: '<Steve_JP> ネザーゲート整地完了！',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(minutes: 2)),
        level: 'warn',
        message: 'Can\'t keep up! Running 2048ms behind briefly during chunk save.',
      ),
    ];
    _backups[mcId] = [
      BackupRecord(
        id: 'bk_mc_1',
        serverId: mcId,
        label: 'アップデート前バックアップ',
        sizeBytes: 428 * 1024 * 1024,
        createdAt: now.subtract(const Duration(days: 2)),
        filePath: '/data/backups/$mcId/bk_mc_1.tar.gz',
      ),
      BackupRecord(
        id: 'bk_mc_2',
        serverId: mcId,
        label: '自動スナップショット',
        sizeBytes: 452 * 1024 * 1024,
        createdAt: now.subtract(const Duration(hours: 6)),
        filePath: '/data/backups/$mcId/bk_mc_2.tar.gz',
      ),
    ];

    // 2. Palworld (sleeping due to Auto-Sleep)
    const palId = 'srv_palworld';
    _servers[palId] = GameServer(
      id: palId,
      name: 'パルワールド フレンド鯖',
      templateId: 'palworld',
      templateName: 'Palworld',
      category: 'survival',
      hostId: 'host_home',
      status: 'sleeping',
      serverRuntimeType: 'mock',
      containerId: 'mock-palworld-01',
      connectAddress: '192.168.1.50:8211',
      port: 8211,
      protocol: 'udp',
      dockerImage: 'thijsvanloef/palworld-server-docker',
      dockerTag: 'latest',
      maxPlayers: 16,
      onlinePlayers: 0,
      memoryLimitMb: 8192,
      cpuLimitCores: 4.0,
      cpuPercent: 0.4,
      memoryUsedMb: 120,
      config: const ServerConfig(
        properties: {
          'ServerName': 'Friends Pal Island',
          'Difficulty': 'Normal',
          'ExpRate': '1.5',
        },
        envVars: {
          'PLAYERS': '16',
          'PORT': '8211',
          'MULTITHREADING': 'true',
          'COMMUNITY': 'false',
        },
        volumeMounts: ['/data/palworld:/palworld'],
        whitelistEnabled: false,
        whitelist: [],
        autoSleep: AutoSleepConfig(
          enabled: true,
          idleMinutes: 30,
          scheduleEnabled: true,
          sleepStartHour: 2,
          sleepEndHour: 7,
        ),
      ),
      lastActivityAt: now.subtract(const Duration(hours: 3, minutes: 12)),
      createdAt: now.subtract(const Duration(days: 9)),
      updatedAt: now.subtract(const Duration(hours: 2, minutes: 40)),
    );
    _players[palId] = [];
    _ops[palId] = {};
    _metricsHistory[palId] = [
      MetricsPoint(
        timestamp: now.subtract(const Duration(hours: 3)),
        cpuPercent: 48.0,
        memoryUsedMb: 5900,
        memoryLimitMb: 8192,
        onlinePlayers: 2,
        tps: 60.0,
      ),
      MetricsPoint(
        timestamp: now.subtract(const Duration(hours: 2, minutes: 40)),
        cpuPercent: 0.4,
        memoryUsedMb: 120,
        memoryLimitMb: 8192,
        onlinePlayers: 0,
        tps: 0.0,
      ),
    ];
    _logs[palId] = [
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 3, minutes: 12)),
        level: 'info',
        message: 'Last player disconnected. Active players: 0/16',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(hours: 2, minutes: 40)),
        level: 'system',
        message: '[Auto-Sleep] 30分間無人のため省電力スリープへ移行しました。',
      ),
    ];
    _backups[palId] = [
      BackupRecord(
        id: 'bk_pal_1',
        serverId: palId,
        label: 'スリープ前ワールド保存',
        sizeBytes: 312 * 1024 * 1024,
        createdAt: now.subtract(const Duration(hours: 2, minutes: 41)),
        filePath: '/data/backups/$palId/bk_pal_1.tar.gz',
      ),
    ];

    // 3. Factorio (stopped)
    const facId = 'srv_factorio';
    _servers[facId] = GameServer(
      id: facId,
      name: 'Factorio 自動化工場',
      templateId: 'factorio',
      templateName: 'Factorio',
      category: 'factory',
      hostId: 'host_tokyo',
      status: 'stopped',
      serverRuntimeType: 'mock',
      containerId: '',
      connectAddress: 'tokyo.gameforge.example.com:34197',
      port: 34197,
      protocol: 'udp',
      dockerImage: 'factoriotools/factorio',
      dockerTag: 'stable',
      maxPlayers: 12,
      onlinePlayers: 0,
      memoryLimitMb: 2048,
      cpuLimitCores: 2.0,
      cpuPercent: 0.0,
      memoryUsedMb: 0,
      config: const ServerConfig(
        properties: {
          'name': 'Automation Lab JP',
          'autosave_interval': '10',
          'require_user_verification': 'true',
        },
        envVars: {
          'DLC_SPACE_AGE': 'true',
          'UPDATE_MODS_ON_START': 'false',
        },
        volumeMounts: ['/data/factorio:/factorio'],
        whitelistEnabled: false,
        whitelist: [],
        autoSleep: AutoSleepConfig(
          enabled: false,
          idleMinutes: 45,
          scheduleEnabled: false,
          sleepStartHour: 3,
          sleepEndHour: 6,
        ),
      ),
      lastActivityAt: now.subtract(const Duration(days: 1)),
      createdAt: now.subtract(const Duration(days: 20)),
      updatedAt: now.subtract(const Duration(days: 1)),
    );
    _players[facId] = [];
    _ops[facId] = {};
    _metricsHistory[facId] = [];
    _logs[facId] = [
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(days: 1)),
        level: 'info',
        message: 'Saving map to /factorio/saves/automation_lab.zip',
      ),
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now.subtract(const Duration(days: 1)),
        level: 'system',
        message: '[GameForge] サーバーは正常に停止しました。',
      ),
    ];
    _backups[facId] = [
      BackupRecord(
        id: 'bk_fac_1',
        serverId: facId,
        label: 'ロケット発射直前セーブ',
        sizeBytes: 64 * 1024 * 1024,
        createdAt: now.subtract(const Duration(days: 1)),
        filePath: '/data/backups/$facId/bk_fac_1.tar.gz',
      ),
    ];

    // Sample Method A dedicated VPS instance linked to existing Tokyo VPS host & MC server.
    _cloudVpsInstances.add(
      CloudVpsInstance(
        id: 'vps_demo_tokyo',
        userId: _defaultDemoUserId,
        name: 'Tokyo MOD専用VPS',
        provider: 'vultr',
        providerMode: 'simulated',
        externalId: 'sim-vultr-tokyo01',
        planId: 'vps_std_4g',
        planName: '専用VPS スタンダード 4GB',
        region: 'nrt',
        regionName: '東京 (JP)',
        templateId: 'minecraft-java',
        templateName: 'Minecraft Java',
        status: 'active',
        ipv4: '203.0.113.24',
        hostname: 'nrt-tokyo01.gameforge.cloud',
        gamePort: 25565,
        connectAddress: 'nrt-tokyo01.gameforge.cloud:25565',
        hostNodeId: 'host_tokyo',
        serverId: mcId,
        vcpu: 2,
        memoryGb: 4,
        storageGb: 80,
        wholesaleUsd: 12.00,
        retailJpy: 2780,
        marginJpy: 920,
        billingChannel: 'stripe_web',
        billingStatus: 'active',
        nextBillingAt: now.add(const Duration(days: 22)),
        sshDisabled: true,
        cloudInitPreview: _buildDemoCloudInit(
          'Tokyo MOD専用VPS',
          'minecraft-java',
          25565,
        ),
        createdAt: now.subtract(const Duration(days: 8)),
        updatedAt: now.subtract(const Duration(hours: 2)),
      ),
    );
  }

  String _buildDemoCloudInit(String label, String templateId, int gamePort) {
    return '#cloud-config\n'
        '# GameForge Method A Dedicated VPS Bootstrap\n'
        '# Instance: $label | Template: $templateId\n'
        'ssh_pwauth: false\n'
        'disable_root: true\n'
        'runcmd:\n'
        '  - ufw default deny incoming\n'
        '  - ufw allow 8443/tcp\n'
        '  - ufw allow $gamePort/tcp\n'
        '  - ufw allow $gamePort/udp\n'
        '  - ufw --force enable\n'
        '  - docker run -d --name gameforge-agent --restart unless-stopped ghcr.io/koan0717/gameforge-agent:latest\n';
  }

  List<GameTemplate> _buildSeedTemplates() => const [
    GameTemplate(
      id: 'minecraft-java',
      name: 'Minecraft Java',
      category: 'sandbox',
      description: 'Paper / Vanilla / Forge / NeoForge / Fabric 対応のJava版サーバー（Java 8/11/17/21 切替）。',
      iconKey: 'minecraft',
      dockerImage: 'itzg/minecraft-server',
      defaultTag: 'java21',
      defaultPort: 25565,
      protocol: 'tcp',
      minMemoryMb: 1024,
      recommendedMemoryMb: 4096,
      defaultMaxPlayers: 20,
      supportsRcon: true,
      supportsWhitelist: true,
      configFields: [
        ConfigFieldSpec(
          key: 'TYPE',
          label: 'サーバー種別 / MODローダー',
          type: 'select',
          defaultValue: 'PAPER',
          options: ['PAPER', 'VANILLA', 'FORGE', 'NEOFORGE', 'FABRIC', 'PURPUR', 'SPIGOT', 'QUILT'],
          description: '使用するMinecraftサーバー実装またはMODローダー',
        ),
        ConfigFieldSpec(
          key: 'VERSION',
          label: 'バージョン',
          type: 'string',
          defaultValue: '1.21.4',
          description: '1.21.5〜1.7.10 / スナップショット / LATEST など',
        ),
        ConfigFieldSpec(
          key: 'JAVA_VERSION',
          label: 'Java バージョン',
          type: 'select',
          defaultValue: '21',
          options: ['21', '17', '11', '8'],
          description: 'Minecraft バージョンに合わせた JVM メジャーバージョン',
        ),
        ConfigFieldSpec(
          key: 'MOD_LOADER_VERSION',
          label: 'MODローダーバージョン (任意)',
          type: 'string',
          defaultValue: '',
          description: 'Forge / NeoForge / Fabric の詳細バージョン',
        ),
        ConfigFieldSpec(
          key: 'MODRINTH_PROJECTS',
          label: 'Modrinth MOD (カンマ区切り)',
          type: 'string',
          defaultValue: '',
          description: '自動導入する Modrinth プロジェクトスラッグ',
        ),
        ConfigFieldSpec(
          key: 'MEMORY_MIN_MB',
          label: '最小 RAM -Xms (MB)',
          type: 'int',
          defaultValue: '2048',
          description: 'JVM 初期ヒープメモリ (MB)',
        ),
        ConfigFieldSpec(
          key: 'USE_AIKAR_FLAGS',
          label: 'Aikar G1GC 最適化',
          type: 'bool',
          defaultValue: 'true',
          description: 'Minecraft 向け推奨 GC フラグを有効化',
        ),
        ConfigFieldSpec(
          key: 'difficulty',
          label: '難易度',
          type: 'select',
          defaultValue: 'normal',
          options: ['peaceful', 'easy', 'normal', 'hard'],
          description: 'ワールドの難易度設定',
        ),
        ConfigFieldSpec(
          key: 'pvp',
          label: 'PvP許可',
          type: 'bool',
          defaultValue: 'true',
          description: 'プレイヤー同士の攻撃を有効にする',
        ),
      ],
      defaultEnv: {
        'EULA': 'TRUE',
        'TYPE': 'PAPER',
        'VERSION': '1.21.4',
        'JAVA_VERSION': '21',
        'MEMORY_MIN_MB': '2048',
        'USE_AIKAR_FLAGS': 'true',
      },
      defaultProperties: {
        'difficulty': 'normal',
        'gamemode': 'survival',
        'pvp': 'true',
        'view-distance': '10',
      },
    ),
    GameTemplate(
      id: 'minecraft-bedrock',
      name: 'Minecraft Bedrock',
      category: 'sandbox',
      description: 'iOS / Switch / Windows統合版から直接参加できる軽量サーバー。',
      iconKey: 'bedrock',
      dockerImage: 'itzg/minecraft-bedrock-server',
      defaultTag: 'latest',
      defaultPort: 19132,
      protocol: 'udp',
      minMemoryMb: 512,
      recommendedMemoryMb: 2048,
      defaultMaxPlayers: 10,
      supportsRcon: false,
      supportsWhitelist: true,
      configFields: [
        ConfigFieldSpec(
          key: 'DIFFICULTY',
          label: '難易度',
          type: 'select',
          defaultValue: 'normal',
          options: ['peaceful', 'easy', 'normal', 'hard'],
          description: 'ワールドの難易度',
        ),
        ConfigFieldSpec(
          key: 'ALLOW_CHEATS',
          label: 'チート許可',
          type: 'bool',
          defaultValue: 'false',
          description: 'コマンド実行を許可する',
        ),
      ],
      defaultEnv: {'EULA': 'TRUE', 'GAMEMODE': 'survival', 'DIFFICULTY': 'normal'},
      defaultProperties: {'server-name': 'GameForge Bedrock', 'view-distance': '16'},
    ),
    GameTemplate(
      id: 'palworld',
      name: 'Palworld',
      category: 'survival',
      description: 'フレンドと一緒にパルを集めて拠点を作るサバイバル専用サーバー。',
      iconKey: 'palworld',
      dockerImage: 'thijsvanloef/palworld-server-docker',
      defaultTag: 'latest',
      defaultPort: 8211,
      protocol: 'udp',
      minMemoryMb: 4096,
      recommendedMemoryMb: 8192,
      defaultMaxPlayers: 16,
      supportsRcon: true,
      supportsWhitelist: false,
      configFields: [
        ConfigFieldSpec(
          key: 'SERVER_NAME',
          label: 'サーバー名',
          type: 'string',
          defaultValue: 'GameForge Palworld',
          description: 'ゲーム内に表示される名前',
        ),
        ConfigFieldSpec(
          key: 'MULTITHREADING',
          label: 'マルチスレッド',
          type: 'bool',
          defaultValue: 'true',
          description: 'CPU複数コアを活用して動作を安定化',
        ),
        ConfigFieldSpec(
          key: 'EXP_RATE',
          label: '経験値倍率',
          type: 'string',
          defaultValue: '1.0',
          description: '獲得経験値の倍率設定',
        ),
      ],
      defaultEnv: {'PORT': '8211', 'PLAYERS': '16', 'MULTITHREADING': 'true'},
      defaultProperties: {'Difficulty': 'Normal', 'ExpRate': '1.0'},
    ),
    GameTemplate(
      id: 'terraria',
      name: 'Terraria',
      category: 'sandbox',
      description: '2Dサンドボックス冒険のマルチプレイヤー専用サーバー。',
      iconKey: 'terraria',
      dockerImage: 'ryshe/terraria',
      defaultTag: 'latest',
      defaultPort: 7777,
      protocol: 'tcp',
      minMemoryMb: 512,
      recommendedMemoryMb: 1024,
      defaultMaxPlayers: 8,
      supportsRcon: false,
      supportsWhitelist: false,
      configFields: [
        ConfigFieldSpec(
          key: 'WORLD_SIZE',
          label: 'ワールドサイズ',
          type: 'select',
          defaultValue: '2',
          options: ['1', '2', '3'],
          description: '1=小, 2=中, 3=大',
        ),
        ConfigFieldSpec(
          key: 'DIFFICULTY',
          label: '難易度',
          type: 'select',
          defaultValue: '1',
          options: ['0', '1', '2', '3'],
          description: '0=Classic, 1=Expert, 2=Master, 3=Journey',
        ),
      ],
      defaultEnv: {'WORLD_SIZE': '2', 'DIFFICULTY': '1'},
      defaultProperties: {'motd': 'GameForge Terraria'},
    ),
    GameTemplate(
      id: 'valheim',
      name: 'Valheim',
      category: 'survival',
      description: '北欧神話の世界で協力プレイするバイキングサバイバルサーバー。',
      iconKey: 'valheim',
      dockerImage: 'lloesche/valheim-server',
      defaultTag: 'latest',
      defaultPort: 2456,
      protocol: 'udp',
      minMemoryMb: 2048,
      recommendedMemoryMb: 4096,
      defaultMaxPlayers: 10,
      supportsRcon: false,
      supportsWhitelist: true,
      configFields: [
        ConfigFieldSpec(
          key: 'WORLD_NAME',
          label: 'ワールド名',
          type: 'string',
          defaultValue: 'Midgard',
          description: 'セーブデータに使用されるワールド名',
        ),
        ConfigFieldSpec(
          key: 'SERVER_PUBLIC',
          label: '公開リスト掲載',
          type: 'bool',
          defaultValue: 'false',
          description: 'コミュニティサーバー一覧へ表示する',
        ),
      ],
      defaultEnv: {'WORLD_NAME': 'Midgard', 'SERVER_PUBLIC': 'false'},
      defaultProperties: {'crossplay': 'true'},
    ),
    GameTemplate(
      id: 'factorio',
      name: 'Factorio',
      category: 'factory',
      description: '自動化工場の共同建設に特化したヘッドレスサーバー。',
      iconKey: 'factorio',
      dockerImage: 'factoriotools/factorio',
      defaultTag: 'stable',
      defaultPort: 34197,
      protocol: 'udp',
      minMemoryMb: 1024,
      recommendedMemoryMb: 2048,
      defaultMaxPlayers: 12,
      supportsRcon: true,
      supportsWhitelist: true,
      configFields: [
        ConfigFieldSpec(
          key: 'DLC_SPACE_AGE',
          label: 'Space Age DLC',
          type: 'bool',
          defaultValue: 'true',
          description: 'Space Age拡張を有効にする',
        ),
        ConfigFieldSpec(
          key: 'autosave_interval',
          label: '自動保存間隔(分)',
          type: 'int',
          defaultValue: '10',
          description: 'マップを自動セーブする間隔',
        ),
      ],
      defaultEnv: {'DLC_SPACE_AGE': 'true'},
      defaultProperties: {'autosave_interval': '10'},
    ),
    GameTemplate(
      id: 'custom-docker',
      name: 'Custom Docker',
      category: 'custom',
      description: '任意のDockerイメージ・タグ・ポート・環境変数・ボリュームを自由に指定。',
      iconKey: 'docker',
      dockerImage: 'ghcr.io/example/game-server',
      defaultTag: 'latest',
      defaultPort: 8000,
      protocol: 'tcp+udp',
      minMemoryMb: 256,
      recommendedMemoryMb: 2048,
      defaultMaxPlayers: 16,
      supportsRcon: false,
      supportsWhitelist: false,
      configFields: [
        ConfigFieldSpec(
          key: 'dockerImage',
          label: 'Dockerイメージ',
          type: 'string',
          defaultValue: 'ghcr.io/example/game-server',
          description: '例: cm2network/cs2, projectzomboid 等',
        ),
        ConfigFieldSpec(
          key: 'startupCommand',
          label: '起動コマンド',
          type: 'string',
          defaultValue: '',
          description: '任意の上書き起動コマンド',
        ),
      ],
      defaultEnv: {},
      defaultProperties: {},
    ),
    GameTemplate(
      id: 'lan-room',
      name: 'LAN Room Server',
      category: 'lan',
      description: '外部ホスト不要！端末内またはGoバックエンドで動く軽量WebSocketロビールーム。',
      iconKey: 'lan',
      dockerImage: 'builtin/lan-room',
      defaultTag: '1.0',
      defaultPort: 8765,
      protocol: 'ws',
      minMemoryMb: 64,
      recommendedMemoryMb: 256,
      defaultMaxPlayers: 16,
      supportsRcon: false,
      supportsWhitelist: false,
      configFields: [
        ConfigFieldSpec(
          key: 'roomTitle',
          label: 'ルームタイトル',
          type: 'string',
          defaultValue: 'フレンド集合ロビー',
          description: '参加者に表示されるルーム名',
        ),
      ],
      defaultEnv: {},
      defaultProperties: {'roomTitle': 'フレンド集合ロビー'},
    ),
  ];

  void _onTick() {
    if (_disposed) return;
    final now = DateTime.now().toUtc();
    for (final entry in _servers.entries.toList()) {
      final id = entry.key;
      final server = entry.value;
      if (server.status != 'running') continue;

      final players = _players[id] ?? [];
      final cpuDelta = (_random.nextDouble() - 0.48) * 6.5;
      final nextCpu = double.parse(
        (server.cpuPercent + cpuDelta).clamp(8.0, 92.0).toStringAsFixed(1),
      );
      final memDelta = _random.nextInt(91) - 45;
      final minMem = (server.memoryLimitMb * 0.25).round();
      final maxMem = (server.memoryLimitMb * 0.88).round();
      final nextMem = (server.memoryUsedMb + memDelta).clamp(minMem, maxMem);
      final nextTps = double.parse(
        (19.2 + _random.nextDouble() * 0.8).clamp(15.0, 20.0).toStringAsFixed(1),
      );

      final point = MetricsPoint(
        timestamp: now,
        cpuPercent: nextCpu,
        memoryUsedMb: nextMem,
        memoryLimitMb: server.memoryLimitMb,
        onlinePlayers: players.length,
        tps: nextTps,
      );

      final history = _metricsHistory.putIfAbsent(id, () => []);
      history.add(point);
      if (history.length > 60) {
        history.removeAt(0);
      }

      _servers[id] = server.copyWith(
        cpuPercent: nextCpu,
        memoryUsedMb: nextMem,
        onlinePlayers: players.length,
        updatedAt: now,
      );

      _emitConsoleEvent(id, ConsoleStreamEvent.metrics(point, List.of(players)));

      // Occasionally emit an atmospheric server log.
      if (_random.nextDouble() < 0.22) {
        final sampleLogs = [
          'Auto-save completed in ${_random.nextInt(45) + 12}ms.',
          'Tick loop stable at $nextTps TPS (players: ${players.length}/${server.maxPlayers}).',
          if (players.isNotEmpty)
            '<${players[_random.nextInt(players.length)].name}> ナイス建築！',
        ];
        _appendLog(
          id,
          'info',
          sampleLogs[_random.nextInt(sampleLogs.length)],
        );
      }
    }
  }

  void _emitConsoleEvent(String serverId, ConsoleStreamEvent event) {
    final controller = _consoleControllers[serverId];
    if (controller != null && !controller.isClosed && controller.hasListener) {
      controller.add(event);
    }
  }

  ConsoleLogEntry _appendLog(String serverId, String level, String message) {
    final entry = ConsoleLogEntry(
      id: _nextId('log'),
      timestamp: DateTime.now().toUtc(),
      level: level,
      message: message,
    );
    final list = _logs.putIfAbsent(serverId, () => []);
    list.add(entry);
    if (list.length > 300) {
      list.removeAt(0);
    }
    _emitConsoleEvent(serverId, ConsoleStreamEvent.log(entry));
    return entry;
  }

  GameServer _requireServer(String id) {
    final server = _servers[id];
    if (server == null) {
      throw ApiException(404, 'サーバーが見つかりません: $id');
    }
    return server;
  }

  @override
  Future<HealthStatus> getHealth() async {
    _checkNotDisposed();
    final active = _servers.values.where((s) => s.isRunning).length;
    return HealthStatus(
      status: 'ok',
      version: '1.0.0-demo',
      runtimeMode: 'mock',
      dockerAvailable: false,
      hostname: 'gameforge-demo-local',
      os: 'simulator',
      arch: 'virtual',
      totalMemoryMb: 16384,
      cpuCores: 8,
      activeServers: active,
    );
  }

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    _checkNotDisposed();
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty || password.length < 4) {
      throw const ApiException(400, 'メールアドレスと4文字以上のパスワードを入力してください。');
    }
    if (_users.containsKey(normalized)) {
      throw const ApiException(409, 'このメールアドレスは既に登録されています。');
    }
    final user = UserProfile(
      id: _nextId('usr'),
      email: normalized,
      displayName: displayName.trim().isEmpty ? normalized : displayName.trim(),
      createdAt: DateTime.now().toUtc(),
    );
    final token = _nextId('demo_jwt');
    _users[normalized] = (password: password, user: user);
    _tokens[token] = normalized;
    setToken(token);
    return AuthSession(token: token, user: user);
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    _checkNotDisposed();
    final normalized = email.trim().toLowerCase();
    final record = _users[normalized];
    if (record == null || record.password != password) {
      throw const ApiException(401, 'メールアドレスまたはパスワードが正しくありません。');
    }
    final token = normalized == demoEmail
        ? _defaultDemoToken
        : _nextId('demo_jwt');
    _tokens[token] = normalized;
    setToken(token);
    return AuthSession(token: token, user: record.user);
  }

  @override
  Future<UserProfile> getMe() async {
    _checkNotDisposed();
    final email = _token != null ? _tokens[_token!] : demoEmail;
    final record = _users[email ?? demoEmail];
    if (record == null) {
      return _users[demoEmail]!.user;
    }
    return record.user;
  }

  @override
  Future<List<HostNode>> listHosts() async {
    _checkNotDisposed();
    return List.unmodifiable(_hosts);
  }

  @override
  Future<HostNode> createHost({
    required String name,
    required String baseUrl,
    String apiKey = '',
    String region = '',
    List<String> tags = const [],
  }) async {
    _checkNotDisposed();
    final host = HostNode(
      id: _nextId('host'),
      name: name.trim(),
      baseUrl: baseUrl.trim(),
      apiKey: apiKey.trim(),
      region: region.trim().isEmpty ? 'custom' : region.trim(),
      tags: List.unmodifiable(tags),
      isLocal: false,
      status: 'unknown',
      latencyMs: 0,
      dockerAvailable: true,
      createdAt: DateTime.now().toUtc(),
    );
    _hosts.add(host);
    return host;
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
    _checkNotDisposed();
    final idx = _hosts.indexWhere((h) => h.id == id);
    if (idx < 0) throw ApiException(404, 'ホストが見つかりません: $id');
    final updated = _hosts[idx].copyWith(
      name: name,
      baseUrl: baseUrl,
      apiKey: apiKey,
      region: region,
      tags: tags,
    );
    _hosts[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteHost(String id) async {
    _checkNotDisposed();
    final idx = _hosts.indexWhere((h) => h.id == id);
    if (idx < 0) throw ApiException(404, 'ホストが見つかりません: $id');
    _hosts.removeAt(idx);
  }

  @override
  Future<HostPingResult> pingHost(String id) async {
    _checkNotDisposed();
    final idx = _hosts.indexWhere((h) => h.id == id);
    if (idx < 0) throw ApiException(404, 'ホストが見つかりません: $id');
    final host = _hosts[idx];
    final latency = host.isLocal ? 2 : 12 + _random.nextInt(28);
    _hosts[idx] = host.copyWith(status: 'online', latencyMs: latency);
    return HostPingResult(
      reachable: true,
      latencyMs: latency,
      runtimeMode: host.dockerAvailable ? 'docker' : 'mock',
      dockerAvailable: host.dockerAvailable,
    );
  }

  @override
  Future<List<GameTemplate>> listTemplates() async {
    _checkNotDisposed();
    return List.unmodifiable(_templates);
  }

  @override
  Future<List<GameServer>> listServers({
    String? hostId,
    String? status,
    String? templateId,
  }) async {
    _checkNotDisposed();
    return _servers.values.where((server) {
      if (hostId != null && hostId.isNotEmpty && server.hostId != hostId) {
        return false;
      }
      if (status != null && status.isNotEmpty && server.status != status) {
        return false;
      }
      if (templateId != null &&
          templateId.isNotEmpty &&
          server.templateId != templateId) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<GameServer> createServer(CreateServerRequest request) async {
    _checkNotDisposed();
    final template = _templates.firstWhere(
      (t) => t.id == request.templateId,
      orElse: () => throw ApiException(400, '未知のテンプレートです: ${request.templateId}'),
    );
    final now = DateTime.now().toUtc();
    final id = _nextId('srv');
    final port = request.port ?? template.defaultPort;
    final hostId = request.hostId ?? (_hosts.isNotEmpty ? _hosts.first.id : 'host_demo');
    final host = _hosts.firstWhere(
      (h) => h.id == hostId,
      orElse: () => _hosts.first,
    );
    final hostDisplay = host.baseUrl.contains('demo://')
        ? '192.168.1.50'
        : (Uri.tryParse(host.baseUrl)?.host.isNotEmpty == true
              ? Uri.parse(host.baseUrl).host
              : '127.0.0.1');

    final serverRuntimeType = template.isLanRoom ? 'room' : 'mock';
    final connectAddress = template.isLanRoom
        ? 'ws://$hostDisplay:$port/ws'
        : '$hostDisplay:$port';

    final mergedEnv = <String, String>{
      ...template.defaultEnv,
      ...?request.envVars,
    };
    var resolvedTag =
        (request.dockerTag != null && request.dockerTag!.isNotEmpty)
            ? request.dockerTag!
            : template.defaultTag;
    if (template.id == 'minecraft-java') {
      final jv = mergedEnv['JAVA_VERSION']?.trim() ?? '';
      if (const {'8', '11', '17', '21'}.contains(jv) &&
          (request.dockerTag == null ||
              request.dockerTag!.isEmpty ||
              request.dockerTag == 'latest')) {
        resolvedTag = 'java$jv';
      }
    }

    final server = GameServer(
      id: id,
      name: request.name.trim(),
      templateId: template.id,
      templateName: template.name,
      category: template.category,
      hostId: hostId,
      status: 'stopped',
      serverRuntimeType: serverRuntimeType,
      containerId: '',
      connectAddress: connectAddress,
      port: port,
      protocol: template.protocol,
      dockerImage: (request.dockerImage != null && request.dockerImage!.isNotEmpty)
          ? request.dockerImage!
          : template.dockerImage,
      dockerTag: resolvedTag,
      maxPlayers: request.maxPlayers,
      onlinePlayers: 0,
      memoryLimitMb: request.memoryLimitMb,
      cpuLimitCores: request.cpuLimitCores,
      cpuPercent: 0,
      memoryUsedMb: 0,
      config: ServerConfig(
        properties: {
          ...template.defaultProperties,
          ...?request.properties,
        },
        envVars: mergedEnv,
        volumeMounts: request.volumeMounts ?? const [],
        startupCommand: request.startupCommand ?? '',
        whitelistEnabled: false,
        whitelist: const [],
        autoSleep: request.autoSleep ?? const AutoSleepConfig(),
      ),
      lastActivityAt: now,
      createdAt: now,
      updatedAt: now,
    );

    _servers[id] = server;
    _players[id] = [];
    _ops[id] = {};
    _metricsHistory[id] = [];
    _backups[id] = [];
    _logs[id] = [
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now,
        level: 'system',
        message: '[GameForge] サーバー「${server.name}」をテンプレート ${template.name} から作成しました。',
      ),
    ];
    return server;
  }

  @override
  Future<GameServer> getServer(String id) async {
    _checkNotDisposed();
    return _requireServer(id);
  }

  @override
  Future<void> deleteServer(String id) async {
    _checkNotDisposed();
    _requireServer(id);
    _servers.remove(id);
    _metricsHistory.remove(id);
    _players.remove(id);
    _logs.remove(id);
    _backups.remove(id);
    _ops.remove(id);
    final controller = _consoleControllers.remove(id);
    await controller?.close();
  }

  @override
  Future<GameServer> startServer(String id) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final now = DateTime.now().toUtc();
    _emitConsoleEvent(id, ConsoleStreamEvent.status('starting'));
    _appendLog(
      id,
      'system',
      '[GameForge] ${server.name} (${server.dockerImage}:${server.dockerTag}) を起動しています…',
    );

    final cpu = double.parse((14.0 + _random.nextDouble() * 14.0).toStringAsFixed(1));
    final mem = (server.memoryLimitMb * 0.35).round();
    final updated = server.copyWith(
      status: 'running',
      containerId: server.containerId.isEmpty ? 'mock-${server.id}' : server.containerId,
      cpuPercent: cpu,
      memoryUsedMb: mem,
      lastActivityAt: now,
      updatedAt: now,
    );
    _servers[id] = updated;

    final point = MetricsPoint(
      timestamp: now,
      cpuPercent: cpu,
      memoryUsedMb: mem,
      memoryLimitMb: server.memoryLimitMb,
      onlinePlayers: (_players[id] ?? []).length,
      tps: 20.0,
    );
    _metricsHistory.putIfAbsent(id, () => []).add(point);

    _appendLog(id, 'info', 'Server is ready and listening on port ${server.port}/${server.protocol}.');
    _emitConsoleEvent(id, ConsoleStreamEvent.status('running'));
    _emitConsoleEvent(id, ConsoleStreamEvent.metrics(point, List.of(_players[id] ?? const [])));
    return updated;
  }

  @override
  Future<GameServer> stopServer(String id) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final now = DateTime.now().toUtc();
    _emitConsoleEvent(id, ConsoleStreamEvent.status('stopping'));
    _appendLog(id, 'system', '[GameForge] ${server.name} を安全に停止しています…');
    _players[id] = [];

    final updated = server.copyWith(
      status: 'stopped',
      onlinePlayers: 0,
      cpuPercent: 0.0,
      memoryUsedMb: 0,
      updatedAt: now,
    );
    _servers[id] = updated;
    _appendLog(id, 'system', '[GameForge] サーバーが停止しました。');
    _emitConsoleEvent(id, ConsoleStreamEvent.status('stopped'));
    return updated;
  }

  @override
  Future<GameServer> restartServer(String id) async {
    _checkNotDisposed();
    await stopServer(id);
    _appendLog(id, 'system', '[GameForge] 再起動シーケンスを開始します…');
    return startServer(id);
  }

  @override
  Future<ServerMetricsSnapshot> getMetrics(String id) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final history = List<MetricsPoint>.of(_metricsHistory[id] ?? const []);
    final players = List<OnlinePlayer>.of(_players[id] ?? const []);
    final current = history.isNotEmpty
        ? history.last
        : MetricsPoint(
            timestamp: DateTime.now().toUtc(),
            cpuPercent: server.cpuPercent,
            memoryUsedMb: server.memoryUsedMb,
            memoryLimitMb: server.memoryLimitMb,
            onlinePlayers: players.length,
            tps: server.isRunning ? 20.0 : 0.0,
          );
    return ServerMetricsSnapshot(
      current: current,
      history: history,
      players: players,
    );
  }

  @override
  Future<List<ConsoleLogEntry>> getLogs(String id, {int tail = 100}) async {
    _checkNotDisposed();
    _requireServer(id);
    final list = _logs[id] ?? const [];
    if (tail <= 0 || list.length <= tail) {
      return List.unmodifiable(list);
    }
    return List.unmodifiable(list.sublist(list.length - tail));
  }

  @override
  Future<CommandResult> sendCommand(String id, String command) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final trimmed = command.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'コマンドが空です。');
    }

    final now = DateTime.now().toUtc();
    _appendLog(id, 'cmd', '> $trimmed');

    final parts = trimmed.split(RegExp(r'\s+'));
    final cmd = parts.first.toLowerCase();
    final players = _players.putIfAbsent(id, () => []);
    final ops = _ops.putIfAbsent(id, () => {});
    String output;

    switch (cmd) {
      case 'help':
        output =
            '利用可能なコマンド: help, list, say <msg>, op <player>, deop <player>, kick <player>, whitelist <add|remove|list|on|off> [player], save-all, time set <val>, stop';
        break;
      case 'list':
        if (players.isEmpty) {
          output = 'There are 0 of a max of ${server.maxPlayers} players online.';
        } else {
          final names = players.map((p) => p.name).join(', ');
          output =
              'There are ${players.length} of a max of ${server.maxPlayers} players online: $names';
        }
        break;
      case 'say':
        final msg = trimmed.length > 3 ? trimmed.substring(3).trim() : '';
        output = '[Server] $msg';
        break;
      case 'op':
        if (parts.length < 2) {
          output = 'Usage: op <player>';
        } else {
          final target = parts[1];
          ops.add(target);
          _players[id] = players
              .map((p) => p.name == target ? p.copyWith(isOp: true) : p)
              .toList();
          output = 'Made $target a server operator';
        }
        break;
      case 'deop':
        if (parts.length < 2) {
          output = 'Usage: deop <player>';
        } else {
          final target = parts[1];
          ops.remove(target);
          _players[id] = players
              .map((p) => p.name == target ? p.copyWith(isOp: false) : p)
              .toList();
          output = 'Made $target no longer a server operator';
        }
        break;
      case 'kick':
        if (parts.length < 2) {
          output = 'Usage: kick <player>';
        } else {
          final target = parts[1];
          final before = players.length;
          players.removeWhere((p) => p.name == target);
          if (players.length < before) {
            _servers[id] = server.copyWith(
              onlinePlayers: players.length,
              updatedAt: now,
            );
            output = 'Kicked $target from the game';
          } else {
            output = 'No player was found named $target';
          }
        }
        break;
      case 'whitelist':
        output = _handleWhitelistCommand(id, server, parts, now);
        break;
      case 'save-all':
        output = 'Saving the game... Saved the game.';
        break;
      case 'time':
        if (parts.length >= 3 && parts[1].toLowerCase() == 'set') {
          output = 'Set the time to ${parts[2]}';
        } else {
          output = 'Usage: time set <day|night|ticks>';
        }
        break;
      case 'stop':
        await stopServer(id);
        output = 'Stopping the server';
        return CommandResult(output: output, timestamp: now);
      default:
        output = 'Unknown command "$cmd". Type "help" for available commands.';
        break;
    }

    _appendLog(id, 'info', output);
    return CommandResult(output: output, timestamp: now);
  }

  String _handleWhitelistCommand(
    String id,
    GameServer server,
    List<String> parts,
    DateTime now,
  ) {
    if (parts.length < 2) {
      return 'Usage: whitelist <add|remove|list|on|off> [player]';
    }
    final sub = parts[1].toLowerCase();
    final cfg = server.config;
    switch (sub) {
      case 'on':
        _servers[id] = server.copyWith(
          config: cfg.copyWith(whitelistEnabled: true),
          updatedAt: now,
        );
        return 'Whitelist is now turned on';
      case 'off':
        _servers[id] = server.copyWith(
          config: cfg.copyWith(whitelistEnabled: false),
          updatedAt: now,
        );
        return 'Whitelist is now turned off';
      case 'list':
        final list = cfg.whitelist;
        if (list.isEmpty) return 'There are no whitelisted players';
        return 'There are ${list.length} whitelisted player(s): ${list.join(', ')}';
      case 'add':
        if (parts.length < 3) return 'Usage: whitelist add <player>';
        final player = parts[2];
        if (cfg.whitelist.contains(player)) {
          return 'Player $player is already whitelisted';
        }
        _servers[id] = server.copyWith(
          config: cfg.copyWith(whitelist: [...cfg.whitelist, player]),
          updatedAt: now,
        );
        return 'Added $player to the whitelist';
      case 'remove':
        if (parts.length < 3) return 'Usage: whitelist remove <player>';
        final player = parts[2];
        final updated = cfg.whitelist.where((p) => p != player).toList();
        _servers[id] = server.copyWith(
          config: cfg.copyWith(whitelist: updated),
          updatedAt: now,
        );
        return 'Removed $player from the whitelist';
      default:
        return 'Usage: whitelist <add|remove|list|on|off> [player]';
    }
  }

  @override
  Stream<ConsoleStreamEvent> consoleStream(String id) {
    _checkNotDisposed();
    _requireServer(id);
    return _consoleControllers
        .putIfAbsent(id, () => StreamController<ConsoleStreamEvent>.broadcast())
        .stream;
  }

  @override
  Future<ServerConfig> getConfig(String id) async {
    _checkNotDisposed();
    return _requireServer(id).config;
  }

  @override
  Future<UpdateConfigResult> updateConfig(String id, ServerConfig config) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final now = DateTime.now().toUtc();
    final updated = server.copyWith(config: config, updatedAt: now);
    _servers[id] = updated;
    _appendLog(id, 'system', '[GameForge] サーバー設定を保存しました。');
    return UpdateConfigResult(config: config, server: updated);
  }

  @override
  Future<List<BackupRecord>> listBackups(String id) async {
    _checkNotDisposed();
    _requireServer(id);
    return List.unmodifiable(_backups[id] ?? const []);
  }

  @override
  Future<BackupRecord> createBackup(String id, {String? label}) async {
    _checkNotDisposed();
    _requireServer(id);
    final now = DateTime.now().toUtc();
    final backupId = _nextId('bk');
    final record = BackupRecord(
      id: backupId,
      serverId: id,
      label: (label != null && label.trim().isNotEmpty)
          ? label.trim()
          : '手動バックアップ ${now.month}/${now.day} ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      sizeBytes: (128 + _random.nextInt(384)) * 1024 * 1024,
      createdAt: now,
      filePath: '/data/backups/$id/$backupId.tar.gz',
    );
    _backups.putIfAbsent(id, () => []).insert(0, record);
    _appendLog(id, 'system', '[Backup] バックアップを作成しました: ${record.label}');
    return record;
  }

  @override
  Future<BackupRestoreResult> restoreBackup(String id, String backupId) async {
    _checkNotDisposed();
    final server = _requireServer(id);
    final backups = _backups[id] ?? const [];
    final backup = backups.firstWhere(
      (b) => b.id == backupId,
      orElse: () => throw ApiException(404, 'バックアップが見つかりません: $backupId'),
    );
    final now = DateTime.now().toUtc();
    final updated = server.copyWith(updatedAt: now);
    _servers[id] = updated;
    final message = 'バックアップ「${backup.label}」から復元しました。';
    _appendLog(id, 'system', '[Backup] $message');
    return BackupRestoreResult(server: updated, message: message);
  }

  @override
  Future<void> deleteBackup(String id, String backupId) async {
    _checkNotDisposed();
    _requireServer(id);
    final list = _backups[id];
    if (list == null) throw ApiException(404, 'バックアップが見つかりません: $backupId');
    final before = list.length;
    list.removeWhere((b) => b.id == backupId);
    if (list.length == before) {
      throw ApiException(404, 'バックアップが見つかりません: $backupId');
    }
  }

  String _serverEdition(GameServer server) =>
      server.templateId.toLowerCase() == 'minecraft-bedrock'
          ? 'bedrock'
          : 'java';

  List<String> _categoriesForEdition(String edition) => edition == 'bedrock'
      ? const ['behavior_packs', 'resource_packs']
      : const ['mods', 'resourcepacks', 'datapacks'];

  List<ServerWorld> _ensureDemoWorlds(GameServer server) {
    return _worlds.putIfAbsent(server.id, () {
      final now = DateTime.now().toUtc();
      final edition = _serverEdition(server);
      final activeName = (server.config.properties['level-name'] ?? '').trim();
      final defaultName = activeName.isNotEmpty
          ? activeName
          : (edition == 'bedrock' ? 'Bedrock level' : 'world');
      if (edition == 'bedrock') {
        return [
          ServerWorld(
            id: defaultName,
            name: defaultName,
            edition: 'bedrock',
            path: '/data/servers/${server.id}/worlds/$defaultName',
            active: true,
            sizeBytes: 42 * 1024 * 1024,
            seed: '774129801',
            levelType: 'default',
            gameMode: 'survival',
            difficulty: 'normal',
            updatedAt: now,
          ),
          ServerWorld(
            id: 'sky_island',
            name: 'sky_island',
            edition: 'bedrock',
            path: '/data/servers/${server.id}/worlds/sky_island',
            active: false,
            sizeBytes: 18 * 1024 * 1024,
            seed: '20260401',
            levelType: 'flat',
            gameMode: 'creative',
            difficulty: 'peaceful',
            updatedAt: now.subtract(const Duration(days: 2)),
          ),
        ];
      }
      return [
        ServerWorld(
          id: defaultName,
          name: defaultName,
          edition: 'java',
          path: '/data/servers/${server.id}/$defaultName',
          active: true,
          sizeBytes: 128 * 1024 * 1024,
          seed: '849201742',
          levelType: 'default',
          gameMode: 'survival',
          difficulty: 'normal',
          updatedAt: now,
        ),
        ServerWorld(
          id: 'creative_build',
          name: 'creative_build',
          edition: 'java',
          path: '/data/servers/${server.id}/creative_build',
          active: false,
          sizeBytes: 54 * 1024 * 1024,
          seed: '11223344',
          levelType: 'flat',
          gameMode: 'creative',
          difficulty: 'peaceful',
          updatedAt: now.subtract(const Duration(days: 3)),
        ),
      ];
    });
  }

  List<ServerContentItem> _ensureDemoContent(GameServer server) {
    return _content.putIfAbsent(server.id, () {
      final now = DateTime.now().toUtc();
      if (_serverEdition(server) == 'bedrock') {
        return [
          ServerContentItem(
            id: _nextId('bp'),
            category: 'behavior_packs',
            name: 'Custom Tools BP',
            fileName: 'custom_tools_bp',
            sizeBytes: 420 * 1024,
            enabled: true,
            packUuid: 'a1b2c3d4-1111-4444-8888-000000000001',
            packVersion: '1.2.0',
            description: '便利ツールとカスタムレシピを追加するビヘイビアパック',
            updatedAt: now.subtract(const Duration(hours: 6)),
          ),
          ServerContentItem(
            id: _nextId('rp'),
            category: 'resource_packs',
            name: 'Cozy Clear UI RP',
            fileName: 'cozy_clear_ui_rp',
            sizeBytes: 2450 * 1024,
            enabled: true,
            packUuid: 'e5f6a7b8-2222-4444-8888-000000000002',
            packVersion: '2.0.1',
            description: '見やすい UI & 高解像度テクスチャのリソースパック',
            updatedAt: now.subtract(const Duration(days: 1)),
          ),
        ];
      }
      return [
        ServerContentItem(
          id: _nextId('mod'),
          category: 'mods',
          name: 'lithium-fabric-0.14.3.jar',
          fileName: 'lithium-fabric-0.14.3.jar',
          sizeBytes: 685 * 1024,
          enabled: true,
          description: 'サーバー軽量化・TPS 安定化 MOD',
          updatedAt: now.subtract(const Duration(hours: 4)),
        ),
        ServerContentItem(
          id: _nextId('mod'),
          category: 'mods',
          name: 'ferritecore-7.0.2.jar',
          fileName: 'ferritecore-7.0.2.jar',
          sizeBytes: 128 * 1024,
          enabled: true,
          description: 'メモリ使用量削減 MOD',
          updatedAt: now.subtract(const Duration(hours: 12)),
        ),
        ServerContentItem(
          id: _nextId('rp'),
          category: 'resourcepacks',
          name: 'Faithful32x-1.21.zip',
          fileName: 'Faithful32x-1.21.zip',
          sizeBytes: 12400 * 1024,
          enabled: true,
          description: 'バニラ風 32x リソースパック',
          updatedAt: now.subtract(const Duration(days: 2)),
        ),
        ServerContentItem(
          id: _nextId('dp'),
          category: 'datapacks',
          name: 'one_player_sleep.zip',
          fileName: 'one_player_sleep.zip',
          sizeBytes: 42 * 1024,
          enabled: false,
          description: '1人寝るだけで朝になるデータパック',
          updatedAt: now.subtract(const Duration(days: 4)),
        ),
      ];
    });
  }

  @override
  Future<ServerWorldsSnapshot> listWorlds(String serverId) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final edition = _serverEdition(server);
    final worlds = _ensureDemoWorlds(server);
    final active = worlds.firstWhere(
      (w) => w.active,
      orElse: () => worlds.first,
    );
    return ServerWorldsSnapshot(
      edition: edition,
      activeWorld: active.name,
      worlds: List<ServerWorld>.from(worlds),
    );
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
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final edition = _serverEdition(server);
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw const ApiException(400, 'ワールド名を入力してください');
    }
    final list = _ensureDemoWorlds(server);
    final now = DateTime.now().toUtc();
    if (activate) {
      for (var i = 0; i < list.length; i++) {
        list[i] = list[i].copyWith(active: false);
      }
    }
    final world = ServerWorld(
      id: cleanName,
      name: cleanName,
      edition: edition,
      path: edition == 'bedrock'
          ? '/data/servers/$serverId/worlds/$cleanName'
          : '/data/servers/$serverId/$cleanName',
      active: activate,
      sizeBytes: 1024 * 1024,
      seed: seed.trim(),
      levelType: levelType,
      gameMode: gameMode,
      difficulty: difficulty,
      updatedAt: now,
    );
    list.removeWhere((w) => w.name == cleanName);
    if (activate) {
      list.insert(0, world);
      final props = Map<String, String>.from(server.config.properties)
        ..['level-name'] = cleanName
        ..['gamemode'] = gameMode
        ..['difficulty'] = difficulty;
      if (seed.trim().isNotEmpty) {
        props['level-seed'] = seed.trim();
      }
      _servers[serverId] = server.copyWith(
        config: server.config.copyWith(properties: props),
        updatedAt: now,
      );
    } else {
      list.add(world);
    }
    _appendLog(serverId, 'system', '[World] ワールド「$cleanName」を作成しました');
    return world;
  }

  @override
  Future<ServerWorldsSnapshot> activateWorld(
    String serverId,
    String worldName,
  ) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final list = _ensureDemoWorlds(server);
    var found = false;
    for (var i = 0; i < list.length; i++) {
      final isMatch = list[i].name == worldName;
      if (isMatch) found = true;
      list[i] = list[i].copyWith(active: isMatch);
    }
    if (!found) {
      throw ApiException(404, 'ワールドが見つかりません: $worldName');
    }
    final props = Map<String, String>.from(server.config.properties)
      ..['level-name'] = worldName;
    _servers[serverId] = server.copyWith(
      config: server.config.copyWith(properties: props),
      updatedAt: DateTime.now().toUtc(),
    );
    _appendLog(serverId, 'system', '[World] 使用ワールドを「$worldName」に切り替えました');
    return listWorlds(serverId);
  }

  @override
  Future<BackupRecord> backupWorld(
    String serverId,
    String worldName, {
    String? label,
  }) {
    final trimmed = label?.trim() ?? '';
    return createBackup(
      serverId,
      label: trimmed.isNotEmpty ? trimmed : 'ワールド: $worldName',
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
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final edition = _serverEdition(server);
    final cleanName = worldName.trim().isEmpty
        ? fileName.replaceAll(RegExp(r'\.(mcworld|zip)$', caseSensitive: false), '')
        : worldName.trim();
    final list = _ensureDemoWorlds(server);
    if (activate) {
      for (var i = 0; i < list.length; i++) {
        list[i] = list[i].copyWith(active: false);
      }
    }
    final world = ServerWorld(
      id: cleanName,
      name: cleanName,
      edition: edition,
      path: edition == 'bedrock'
          ? '/data/servers/$serverId/worlds/$cleanName'
          : '/data/servers/$serverId/$cleanName',
      active: activate,
      sizeBytes: bytes.isEmpty ? 2048 * 1024 : bytes.length,
      levelType: 'imported',
      gameMode: 'survival',
      difficulty: 'normal',
      updatedAt: DateTime.now().toUtc(),
    );
    list.removeWhere((w) => w.name == cleanName);
    list.insert(0, world);
    _appendLog(serverId, 'system', '[World] ファイル「$fileName」からワールド「$cleanName」を読み込みました');
    return world;
  }

  @override
  Future<void> deleteWorld(String serverId, String worldName) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final list = _ensureDemoWorlds(server);
    final target = list.firstWhere(
      (w) => w.name == worldName,
      orElse: () => throw ApiException(404, 'ワールドが見つかりません: $worldName'),
    );
    if (target.active) {
      throw const ApiException(400, '現在使用中のワールドは削除できません');
    }
    list.removeWhere((w) => w.name == worldName);
    _appendLog(serverId, 'system', '[World] ワールド「$worldName」を削除しました');
  }

  @override
  Future<ServerContentSnapshot> listServerContent(
    String serverId, {
    String? category,
  }) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final edition = _serverEdition(server);
    final items = _ensureDemoContent(server);
    final filtered = (category != null && category.isNotEmpty)
        ? items.where((i) => i.category == category).toList()
        : List<ServerContentItem>.from(items);
    return ServerContentSnapshot(
      edition: edition,
      categories: _categoriesForEdition(edition),
      items: filtered,
    );
  }

  @override
  Future<ServerContentItem> uploadServerContent(
    String serverId, {
    required String category,
    required String fileName,
    required List<int> bytes,
  }) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final list = _ensureDemoContent(server);
    final now = DateTime.now().toUtc();
    final item = ServerContentItem(
      id: _nextId('cnt'),
      category: category,
      name: fileName,
      fileName: fileName,
      sizeBytes: bytes.length,
      enabled: true,
      packUuid: _serverEdition(server) == 'bedrock'
          ? 'demo-${DateTime.now().microsecondsSinceEpoch}'
          : '',
      packVersion: _serverEdition(server) == 'bedrock' ? '1.0.0' : '',
      description: 'ファイルアプリから追加',
      updatedAt: now,
    );
    list.insert(0, item);
    _appendLog(serverId, 'system', '[Content] $category に「$fileName」を追加しました');
    return item;
  }

  @override
  Future<ServerContentItem> toggleServerContent(
    String serverId,
    String itemId,
  ) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final list = _ensureDemoContent(server);
    final idx = list.indexWhere((i) => i.id == itemId);
    if (idx < 0) {
      throw ApiException(404, 'コンテンツが見つかりません: $itemId');
    }
    final next = list[idx].copyWith(
      enabled: !list[idx].enabled,
      updatedAt: DateTime.now().toUtc(),
    );
    list[idx] = next;
    _appendLog(
      serverId,
      'system',
      '[Content] 「${next.name}」を${next.enabled ? "有効" : "無効"}にしました',
    );
    return next;
  }

  @override
  Future<void> deleteServerContent(String serverId, String itemId) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final list = _ensureDemoContent(server);
    final before = list.length;
    list.removeWhere((i) => i.id == itemId);
    if (list.length == before) {
      throw ApiException(404, 'コンテンツが見つかりません: $itemId');
    }
  }

  static const List<CloudVpsRegion> _demoVpsRegions = [
    CloudVpsRegion(
      code: 'nrt',
      name: '東京 (JP)',
      country: 'JP',
      pingHint: '約12〜20ms',
    ),
    CloudVpsRegion(
      code: 'sgp',
      name: 'シンガポール (SG)',
      country: 'SG',
      pingHint: '約65ms',
    ),
    CloudVpsRegion(
      code: 'lax',
      name: '米国西部 (US)',
      country: 'US',
      pingHint: '約110ms',
    ),
    CloudVpsRegion(
      code: 'fra',
      name: 'フランクフルト (EU)',
      country: 'DE',
      pingHint: '約220ms',
    ),
  ];

  static const List<CloudVpsPlan> _demoVpsPlans = [
    CloudVpsPlan(
      id: 'vps_basic_2g',
      name: '専用VPS ベーシック 2GB',
      provider: 'vultr',
      providerPlanCode: 'vc2-1c-2gb',
      vcpu: 1,
      memoryGb: 2,
      storageGb: 50,
      bandwidthTb: 2,
      recommendedPlayers: '1〜4人',
      wholesaleUsd: 6.00,
      retailJpy: 1480,
      marginJpy: 550,
      marginPercent: 37.2,
      recommendedFor: 'バニラ少人数・統合版 Bedrock',
    ),
    CloudVpsPlan(
      id: 'vps_std_4g',
      name: '専用VPS スタンダード 4GB',
      provider: 'vultr',
      providerPlanCode: 'vc2-2c-4gb',
      vcpu: 2,
      memoryGb: 4,
      storageGb: 80,
      bandwidthTb: 3,
      recommendedPlayers: '4〜10人',
      wholesaleUsd: 12.00,
      retailJpy: 2780,
      marginJpy: 920,
      marginPercent: 33.1,
      recommendedFor: 'Java Paper / 軽量MOD / フレンド鯖',
    ),
    CloudVpsPlan(
      id: 'vps_mod_8g',
      name: '専用VPS MOD特化 8GB',
      provider: 'vultr',
      providerPlanCode: 'vc2-4c-8gb',
      vcpu: 4,
      memoryGb: 8,
      storageGb: 160,
      bandwidthTb: 4,
      recommendedPlayers: '8〜20人',
      wholesaleUsd: 24.00,
      retailJpy: 5280,
      marginJpy: 1560,
      marginPercent: 29.5,
      recommendedFor: 'Forge / NeoForge / Palworld',
    ),
    CloudVpsPlan(
      id: 'vps_pro_16g',
      name: '専用VPS 大規模 16GB',
      provider: 'vultr',
      providerPlanCode: 'vc2-6c-16gb',
      vcpu: 6,
      memoryGb: 16,
      storageGb: 320,
      bandwidthTb: 5,
      recommendedPlayers: '20〜50人',
      wholesaleUsd: 48.00,
      retailJpy: 9800,
      marginJpy: 2360,
      marginPercent: 24.1,
      recommendedFor: '大規模MODパック・公開コミュニティ',
    ),
  ];

  @override
  Future<CloudVpsCatalog> getCloudVpsCatalog() async {
    _checkNotDisposed();
    return const CloudVpsCatalog(
      method: 'method_a_dedicated_vps',
      provider: 'vultr',
      providerMode: 'simulated',
      billingMode: 'simulated',
      fxUsdJpy: 155,
      maxActivePerUser: 5,
      regions: _demoVpsRegions,
      plans: _demoVpsPlans,
    );
  }

  @override
  Future<List<CloudVpsInstance>> listCloudVpsInstances() async {
    _checkNotDisposed();
    return List<CloudVpsInstance>.unmodifiable(_cloudVpsInstances);
  }

  @override
  Future<CloudVpsOrderResult> createCloudVpsOrder(
    CloudVpsOrderRequest request,
  ) async {
    _checkNotDisposed();
    if (_cloudVpsInstances.length >= 5) {
      throw const ApiException(409, '契約上限（5台）に達しています');
    }
    final plan = _demoVpsPlans.firstWhere(
      (p) => p.id == request.planId,
      orElse: () => throw ApiException(400, '未知のプランです: ${request.planId}'),
    );
    final region = _demoVpsRegions.firstWhere(
      (r) => r.code == request.region,
      orElse: () => throw ApiException(400, '未知のリージョンです: ${request.region}'),
    );
    final template = _templates.firstWhere(
      (t) => t.id == request.templateId,
      orElse: () => _templates.first,
    );

    final now = DateTime.now().toUtc();
    final vpsId = _nextId('vps');
    final hostId = _nextId('host');
    final srvId = _nextId('srv');
    final short = vpsId.replaceAll('_', '');
    final hostName = '${region.code}-$short.gameforge.cloud';
    final ipv4 = '203.0.113.${30 + (_seq % 200)}';
    final label = request.name.trim().isEmpty
        ? '${plan.name} (${region.name})'
        : request.name.trim();
    final connectAddress = '$hostName:${template.defaultPort}';

    final host = HostNode(
      id: hostId,
      name: '[VPS] $label',
      baseUrl: 'https://$hostName:8443',
      region: region.code,
      tags: ['cloud-vps', 'dedicated', 'vultr', region.code],
      isLocal: false,
      status: 'online',
      latencyMs: 18,
      dockerAvailable: true,
      createdAt: now,
    );
    _hosts.insert(0, host);

    final server = GameServer(
      id: srvId,
      name: label,
      templateId: template.id,
      templateName: template.name,
      category: template.category,
      hostId: hostId,
      status: request.autoStart ? 'running' : 'stopped',
      serverRuntimeType: 'mock',
      containerId: 'vps-$short',
      connectAddress: connectAddress,
      port: template.defaultPort,
      protocol: template.protocol,
      dockerImage: template.dockerImage,
      dockerTag: template.defaultTag,
      maxPlayers: template.defaultMaxPlayers,
      onlinePlayers: 0,
      memoryLimitMb: plan.memoryGb * 1024,
      cpuLimitCores: plan.vcpu.toDouble(),
      cpuPercent: request.autoStart ? 12.5 : 0,
      memoryUsedMb: request.autoStart ? plan.memoryGb * 220 : 0,
      config: ServerConfig(
        properties: Map<String, String>.from(template.defaultProperties),
        envVars: Map<String, String>.from(template.defaultEnv),
        volumeMounts: const [],
        startupCommand: '',
        whitelistEnabled: false,
        whitelist: const [],
        autoSleep: const AutoSleepConfig(),
      ),
      lastActivityAt: now,
      createdAt: now,
      updatedAt: now,
    );
    _servers[srvId] = server;
    _players[srvId] = [];
    _ops[srvId] = {};
    _metricsHistory[srvId] = [];
    _backups[srvId] = [];
    _logs[srvId] = [
      ConsoleLogEntry(
        id: _nextId('log'),
        timestamp: now,
        level: 'system',
        message: '[CloudVPS] 専用VPS「$label」(${plan.name} / ${region.name}) を自動構築しました。',
      ),
    ];

    final inst = CloudVpsInstance(
      id: vpsId,
      userId: _defaultDemoUserId,
      name: label,
      provider: 'vultr',
      providerMode: 'simulated',
      externalId: 'sim-vultr-$short',
      planId: plan.id,
      planName: plan.name,
      region: region.code,
      regionName: region.name,
      templateId: template.id,
      templateName: template.name,
      status: request.autoStart ? 'active' : 'stopped',
      ipv4: ipv4,
      hostname: hostName,
      gamePort: template.defaultPort,
      connectAddress: connectAddress,
      hostNodeId: hostId,
      serverId: srvId,
      vcpu: plan.vcpu,
      memoryGb: plan.memoryGb,
      storageGb: plan.storageGb,
      wholesaleUsd: plan.wholesaleUsd,
      retailJpy: plan.retailJpy,
      marginJpy: plan.marginJpy,
      billingChannel: request.billingChannel,
      billingStatus: 'active',
      nextBillingAt: now.add(const Duration(days: 30)),
      sshDisabled: true,
      cloudInitPreview: _buildDemoCloudInit(
        label,
        template.id,
        template.defaultPort,
      ),
      createdAt: now,
      updatedAt: now,
    );
    _cloudVpsInstances.insert(0, inst);

    return CloudVpsOrderResult(
      instance: inst,
      host: host,
      server: server,
      checkoutMode: 'simulated',
    );
  }

  @override
  Future<CloudVpsInstance> powerCloudVpsInstance(
    String id,
    String action,
  ) async {
    _checkNotDisposed();
    final idx = _cloudVpsInstances.indexWhere((e) => e.id == id);
    if (idx == -1) {
      throw ApiException(404, '専用VPSが見つかりません: $id');
    }
    final cur = _cloudVpsInstances[idx];
    final nextStatus = action == 'stop' ? 'stopped' : 'active';
    final updated = cur.copyWith(
      status: nextStatus,
      updatedAt: DateTime.now().toUtc(),
    );
    _cloudVpsInstances[idx] = updated;

    final srv = _servers[cur.serverId];
    if (srv != null) {
      _servers[cur.serverId] = srv.copyWith(
        status: action == 'stop' ? 'stopped' : 'running',
        cpuPercent: action == 'stop' ? 0 : 12.0,
        memoryUsedMb: action == 'stop' ? 0 : srv.memoryUsedMb,
        onlinePlayers: action == 'stop' ? 0 : srv.onlinePlayers,
        updatedAt: DateTime.now().toUtc(),
      );
    }
    return updated;
  }

  @override
  Future<void> cancelCloudVpsInstance(String id) async {
    _checkNotDisposed();
    final idx = _cloudVpsInstances.indexWhere((e) => e.id == id);
    if (idx == -1) {
      throw ApiException(404, '専用VPSが見つかりません: $id');
    }
    final removed = _cloudVpsInstances.removeAt(idx);
    // Preserve seeded demo server/host if the sample Tokyo VPS record is canceled.
    if (removed.serverId != 'srv_mc_survival') {
      _servers.remove(removed.serverId);
      _logs.remove(removed.serverId);
      _metricsHistory.remove(removed.serverId);
      _backups.remove(removed.serverId);
      _worlds.remove(removed.serverId);
      _content.remove(removed.serverId);
    }
    if (removed.hostNodeId != 'host_tokyo') {
      _hosts.removeWhere((h) => h.id == removed.hostNodeId);
    }
  }

  @override
  Future<LanRoomState> getRoomState(String serverId) async {
    _checkNotDisposed();
    final server = _requireServer(serverId);
    final now = DateTime.now().toUtc();
    return LanRoomState(
      isSupported: true,
      isRunning: server.isRunning,
      roomCode: 'DEMO42',
      serverName: server.name,
      hostAddress: server.connectAddress,
      localIp: '192.168.1.50',
      port: server.port,
      wsUrl: server.connectAddress.startsWith('ws://')
          ? server.connectAddress
          : 'ws://192.168.1.50:${server.port}/ws',
      infoUrl: 'http://192.168.1.50:${server.port}/info',
      state: server.isRunning ? 'waiting' : 'idle',
      players: [
        RoomPlayer(
          id: 'host',
          name: 'Host (Demo)',
          isHost: true,
          isReady: true,
          joinedAt: now.subtract(const Duration(minutes: 5)),
        ),
      ],
      messages: [
        RoomMessage(
          id: _nextId('msg'),
          sender: 'system',
          text: 'デモLANルーム状態です。端末内ローカルルーム機能は「LANルーム」タブから実際に起動できます。',
          timestamp: now,
          type: 'system',
        ),
      ],
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    for (final controller in _consoleControllers.values) {
      if (!controller.isClosed) {
        controller.close();
      }
    }
    _consoleControllers.clear();
  }
}
