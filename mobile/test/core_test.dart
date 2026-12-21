import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/models/models.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/api_client.dart';
import 'package:gameforge_app/core/services/demo_backend_service.dart';
import 'package:gameforge_app/core/services/game_server_repository.dart';
import 'package:gameforge_app/core/services/local_lan_server.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Models JSON round-trip', () {
    final now = DateTime.utc(2026, 12, 21, 18, 0, 0);

    test('HealthStatus, AuthSession, HostNode, HostPingResult', () {
      final health = HealthStatus(
        status: 'ok',
        version: '1.0.0',
        runtimeMode: 'docker',
        dockerAvailable: true,
        hostname: 'node-01',
        os: 'linux',
        arch: 'amd64',
        totalMemoryMb: 16384,
        cpuCores: 8,
        activeServers: 3,
      );
      expect(HealthStatus.fromJson(health.toJson()).hostname, 'node-01');
      expect(HealthStatus.fromJson(health.toJson()).dockerAvailable, isTrue);

      final user = UserProfile(
        id: 'u1',
        email: 'demo@gameforge.app',
        displayName: 'Demo Admin',
        createdAt: now,
      );
      final session = AuthSession(token: 'jwt-123', user: user);
      final decodedSession = AuthSession.fromJson(session.toJson());
      expect(decodedSession.token, 'jwt-123');
      expect(decodedSession.user.displayName, 'Demo Admin');
      expect(decodedSession.user.createdAt, now);

      final host = HostNode(
        id: 'h1',
        name: 'Tokyo VPS',
        baseUrl: 'https://tokyo.example.com',
        apiKey: 'secret',
        region: 'ap-northeast-1',
        tags: const ['cloud', 'prod'],
        isLocal: false,
        status: 'online',
        latencyMs: 22,
        dockerAvailable: true,
        createdAt: now,
      );
      final decodedHost = HostNode.fromJson(host.toJson());
      expect(decodedHost.tags, ['cloud', 'prod']);
      expect(decodedHost.latencyMs, 22);
      expect(decodedHost.isOnline, isTrue);

      const ping = HostPingResult(
        reachable: true,
        latencyMs: 18,
        runtimeMode: 'docker',
        dockerAvailable: true,
      );
      expect(HostPingResult.fromJson(ping.toJson()).latencyMs, 18);
    });

    test('GameTemplate, GameServer, ServerConfig, AutoSleepConfig', () {
      const template = GameTemplate(
        id: 'minecraft-java',
        name: 'Minecraft Java',
        category: 'sandbox',
        description: 'Java edition',
        iconKey: 'minecraft',
        dockerImage: 'itzg/minecraft-server',
        defaultTag: 'latest',
        defaultPort: 25565,
        protocol: 'tcp',
        minMemoryMb: 1024,
        recommendedMemoryMb: 4096,
        defaultMaxPlayers: 20,
        supportsRcon: true,
        supportsWhitelist: true,
        configFields: [
          ConfigFieldSpec(
            key: 'difficulty',
            label: '難易度',
            type: 'select',
            defaultValue: 'normal',
            options: ['easy', 'normal', 'hard'],
            description: '難易度',
          ),
        ],
        defaultEnv: {'EULA': 'TRUE'},
        defaultProperties: {'pvp': 'true'},
      );
      final decodedTemplate = GameTemplate.fromJson(template.toJson());
      expect(decodedTemplate.configFields.single.options, ['easy', 'normal', 'hard']);
      expect(decodedTemplate.defaultEnv['EULA'], 'TRUE');

      const config = ServerConfig(
        properties: {'motd': 'Hello'},
        envVars: {'MEMORY': '4G'},
        volumeMounts: ['/data:/data'],
        startupCommand: './start.sh',
        whitelistEnabled: true,
        whitelist: ['Steve', 'Alex'],
        autoSleep: AutoSleepConfig(
          enabled: true,
          idleMinutes: 15,
          scheduleEnabled: true,
          sleepStartHour: 1,
          sleepEndHour: 6,
        ),
      );
      final server = GameServer(
        id: 'srv_1',
        name: 'Test Server',
        templateId: 'minecraft-java',
        templateName: 'Minecraft Java',
        category: 'sandbox',
        hostId: 'host_1',
        status: 'running',
        serverRuntimeType: 'docker',
        containerId: 'cid123',
        connectAddress: '127.0.0.1:25565',
        port: 25565,
        protocol: 'tcp',
        dockerImage: 'itzg/minecraft-server',
        dockerTag: 'latest',
        maxPlayers: 20,
        onlinePlayers: 2,
        memoryLimitMb: 4096,
        cpuLimitCores: 2.0,
        cpuPercent: 31.5,
        memoryUsedMb: 2048,
        config: config,
        lastActivityAt: now,
        createdAt: now,
        updatedAt: now,
      );
      final decodedServer = GameServer.fromJson(server.toJson());
      expect(decodedServer.config.whitelist, ['Steve', 'Alex']);
      expect(decodedServer.config.autoSleep.idleMinutes, 15);
      expect(decodedServer.memoryPercent, closeTo(0.5, 0.001));
      expect(decodedServer.copyWith(status: 'stopped').isStopped, isTrue);

      const req = CreateServerRequest(
        name: 'Custom App',
        templateId: 'custom-docker',
        hostId: 'host_1',
        port: 9000,
        maxPlayers: 8,
        memoryLimitMb: 1024,
        cpuLimitCores: 1.5,
        dockerImage: 'nginx:alpine',
        dockerTag: 'latest',
        volumeMounts: ['/srv:/srv'],
        startupCommand: 'nginx -g "daemon off;"',
      );
      final decodedReq = CreateServerRequest.fromJson(req.toJson());
      expect(decodedReq.dockerImage, 'nginx:alpine');
      expect(decodedReq.volumeMounts, ['/srv:/srv']);
    });

    test('Metrics, Logs, Backups, Room models, ConsoleStreamEvent', () {
      final point = MetricsPoint(
        timestamp: now,
        cpuPercent: 45.2,
        memoryUsedMb: 1500,
        memoryLimitMb: 4096,
        onlinePlayers: 3,
        tps: 19.9,
      );
      final player = OnlinePlayer(
        name: 'Steve',
        uuid: 'uuid-1',
        joinedAt: now,
        pingMs: 19,
        isOp: true,
      );
      final snapshot = ServerMetricsSnapshot(
        current: point,
        history: [point],
        players: [player],
      );
      final decodedSnap = ServerMetricsSnapshot.fromJson(snapshot.toJson());
      expect(decodedSnap.players.single.isOp, isTrue);
      expect(decodedSnap.history.single.tps, 19.9);

      final logEntry = ConsoleLogEntry(
        id: 'l1',
        timestamp: now,
        level: 'warn',
        message: 'Low memory',
      );
      expect(ConsoleLogEntry.fromJson(logEntry.toJson()).level, 'warn');

      final backup = BackupRecord(
        id: 'b1',
        serverId: 's1',
        label: 'Manual',
        sizeBytes: 1048576,
        createdAt: now,
        filePath: '/data/backups/s1/b1.tar.gz',
      );
      expect(BackupRecord.fromJson(backup.toJson()).formattedSize, '1.0 MB');

      final room = LanRoomState(
        isSupported: true,
        isRunning: true,
        roomCode: 'ABC234',
        serverName: 'Lobby',
        hostAddress: '192.168.1.2:8765',
        localIp: '192.168.1.2',
        port: 8765,
        wsUrl: 'ws://192.168.1.2:8765/ws',
        infoUrl: 'http://192.168.1.2:8765/info',
        state: 'waiting',
        players: [
          RoomPlayer(id: 'p1', name: 'Host', isHost: true, isReady: true, joinedAt: now),
        ],
        messages: [
          RoomMessage(id: 'm1', sender: 'Host', text: 'Hi!', timestamp: now, type: 'chat'),
        ],
      );
      final decodedRoom = LanRoomState.fromJson(room.toJson());
      expect(decodedRoom.roomCode, 'ABC234');
      expect(decodedRoom.players.single.isHost, isTrue);
      expect(decodedRoom.messages.single.text, 'Hi!');

      final logEvent = ConsoleStreamEvent.log(logEntry);
      final metricsEvent = ConsoleStreamEvent.metrics(point, [player]);
      final statusEvent = ConsoleStreamEvent.status('running');
      expect(ConsoleStreamEvent.fromJson(logEvent.toJson()).entry?.message, 'Low memory');
      expect(ConsoleStreamEvent.fromJson(metricsEvent.toJson()).data?.cpuPercent, 45.2);
      expect(ConsoleStreamEvent.fromJson(metricsEvent.toJson()).players?.single.name, 'Steve');
      expect(ConsoleStreamEvent.fromJson(statusEvent.toJson()).status, 'running');
    });
  });

  group('RemoteGameServerRepository', () {
    test('converts http/https to ws/wss and attaches Bearer token', () async {
      String? seenAuth;
      final client = MockClient((request) async {
        seenAuth = request.headers['Authorization'];
        if (request.url.path == '/api/v1/health') {
          return http.Response(
            jsonEncode({
              'status': 'ok',
              'version': '1.0.0',
              'runtimeMode': 'docker',
              'dockerAvailable': true,
              'hostname': 'host',
              'os': 'linux',
              'arch': 'amd64',
              'totalMemoryMb': 8192,
              'cpuCores': 4,
              'activeServers': 1,
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/auth/me') {
          return http.Response(
            jsonEncode({
              'user': {
                'id': 'u1',
                'email': 'demo@gameforge.app',
                'displayName': 'Demo Admin',
                'createdAt': '2026-12-21T00:00:00Z',
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'not found'}), 404);
      });

      final repo = RemoteGameServerRepository(
        baseUrl: 'https://game.example.com/',
        token: 'my-jwt',
        client: client,
      );
      addTearDown(repo.dispose);

      expect(
        repo.buildConsoleWsUri('srv_1').toString(),
        'wss://game.example.com/api/v1/servers/srv_1/console?token=my-jwt',
      );
      repo.setBaseUrl('http://192.168.1.10:8080');
      expect(
        repo.buildConsoleWsUri('srv_1').toString(),
        'ws://192.168.1.10:8080/api/v1/servers/srv_1/console?token=my-jwt',
      );

      final health = await repo.getHealth();
      expect(health.dockerAvailable, isTrue);

      final me = await repo.getMe();
      expect(me.email, 'demo@gameforge.app');
      expect(seenAuth, 'Bearer my-jwt');

      await expectLater(
        () => repo.getServer('missing'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 404)),
      );
    });
  });

  group('DemoGameServerRepository lifecycle', () {
    late DemoGameServerRepository repo;

    setUp(() {
      repo = DemoGameServerRepository(enableLiveUpdates: false);
    });

    tearDown(() {
      repo.dispose();
    });

    test('seeds 8 templates, 3 hosts, and 3 starter servers', () async {
      final templates = await repo.listTemplates();
      expect(templates.length, 8);
      expect(
        templates.map((t) => t.id).toSet(),
        containsAll([
          'minecraft-java',
          'minecraft-bedrock',
          'palworld',
          'terraria',
          'valheim',
          'factorio',
          'custom-docker',
          'lan-room',
        ]),
      );

      final hosts = await repo.listHosts();
      expect(hosts.length, 3);
      expect(hosts.map((h) => h.name), containsAll(['内蔵デモホスト', '自宅PC (Docker)', 'Tokyo VPS']));

      final servers = await repo.listServers();
      expect(servers.length, 3);
      expect(servers.any((s) => s.status == 'running' && s.onlinePlayers == 3), isTrue);
      expect(servers.any((s) => s.status == 'sleeping'), isTrue);
      expect(servers.any((s) => s.status == 'stopped'), isTrue);
    });

    test('auth login, wrong creds rejection, and register', () async {
      final session = await repo.login(
        email: DemoGameServerRepository.demoEmail,
        password: DemoGameServerRepository.demoPassword,
      );
      expect(session.user.displayName, 'Demo Admin');

      await expectLater(
        () => repo.login(email: DemoGameServerRepository.demoEmail, password: 'bad'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      final registered = await repo.register(
        email: 'player@example.com',
        password: 'password123',
        displayName: 'Player One',
      );
      expect(registered.user.email, 'player@example.com');
    });

    test('create -> start -> command -> config/whitelist -> backup/restore -> stop -> delete', () async {
      final created = await repo.createServer(
        const CreateServerRequest(
          name: 'Test MC Server',
          templateId: 'minecraft-java',
          maxPlayers: 10,
          memoryLimitMb: 2048,
          cpuLimitCores: 2.0,
        ),
      );
      expect(created.status, 'stopped');

      final events = <ConsoleStreamEvent>[];
      final sub = repo.consoleStream(created.id).listen(events.add);

      final started = await repo.startServer(created.id);
      expect(started.status, 'running');

      final helpRes = await repo.sendCommand(created.id, 'help');
      expect(helpRes.output, contains('whitelist'));

      final sayRes = await repo.sendCommand(created.id, 'say こんにちは');
      expect(sayRes.output, '[Server] こんにちは');

      await repo.sendCommand(created.id, 'whitelist on');
      await repo.sendCommand(created.id, 'whitelist add Alice');
      final wlList = await repo.sendCommand(created.id, 'whitelist list');
      expect(wlList.output, contains('Alice'));

      final cfg = await repo.getConfig(created.id);
      expect(cfg.whitelistEnabled, isTrue);
      expect(cfg.whitelist, contains('Alice'));

      final updatedCfgRes = await repo.updateConfig(
        created.id,
        cfg.copyWith(
          properties: {...cfg.properties, 'motd': 'Updated MOTD'},
          autoSleep: cfg.autoSleep.copyWith(idleMinutes: 15),
        ),
      );
      expect(updatedCfgRes.config.properties['motd'], 'Updated MOTD');
      expect(updatedCfgRes.server.config.autoSleep.idleMinutes, 15);

      final backup = await repo.createBackup(created.id, label: 'Before raid');
      expect((await repo.listBackups(created.id)).single.id, backup.id);
      final restoreRes = await repo.restoreBackup(created.id, backup.id);
      expect(restoreRes.message, contains('Before raid'));
      await repo.deleteBackup(created.id, backup.id);
      expect(await repo.listBackups(created.id), isEmpty);

      final stopped = await repo.stopServer(created.id);
      expect(stopped.status, 'stopped');

      final logs = await repo.getLogs(created.id);
      expect(logs.any((l) => l.message.contains('whitelist add Alice')), isTrue);

      await Future<void>.delayed(Duration.zero);
      expect(events.any((e) => e.type == 'status' && e.status == 'running'), isTrue);
      expect(events.any((e) => e.type == 'log'), isTrue);

      await sub.cancel();
      await repo.deleteServer(created.id);
      await expectLater(
        () => repo.getServer(created.id),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 404)),
      );
    });

    test('supports custom-docker and lan-room template creation', () async {
      final custom = await repo.createServer(
        const CreateServerRequest(
          name: 'CS2 Container',
          templateId: 'custom-docker',
          port: 27015,
          maxPlayers: 10,
          memoryLimitMb: 4096,
          dockerImage: 'cm2network/cs2',
          dockerTag: 'latest',
          volumeMounts: ['/data/cs2:/home/steam/cs2-dedicated'],
          startupCommand: '+map de_dust2',
        ),
      );
      expect(custom.dockerImage, 'cm2network/cs2');
      expect(custom.port, 27015);
      expect(custom.config.startupCommand, '+map de_dust2');

      final lan = await repo.createServer(
        const CreateServerRequest(
          name: 'Party Room',
          templateId: 'lan-room',
          maxPlayers: 8,
          memoryLimitMb: 128,
        ),
      );
      expect(lan.serverRuntimeType, 'room');
      expect(lan.protocol, 'ws');
      final roomState = await repo.getRoomState(lan.id);
      expect(roomState.roomCode, isNotEmpty);
    });
  });

  group('StorageService & Providers', () {
    test('persists settings in SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();

      await storage.setAppMode(AppMode.remote);
      await storage.setToken('jwt-abc');
      await storage.setActiveHostId('host_tokyo');
      await storage.setActiveBaseUrl('https://api.example.com');
      await storage.setDefaultAutoSleep(
        const AutoSleepConfig(
          enabled: true,
          idleMinutes: 45,
          scheduleEnabled: true,
          sleepStartHour: 1,
          sleepEndHour: 6,
        ),
      );

      expect(storage.getAppMode(), AppMode.remote);
      expect(storage.getToken(), 'jwt-abc');
      expect(storage.getActiveHostId(), 'host_tokyo');
      expect(storage.getActiveBaseUrl(), 'https://api.example.com');
      expect(storage.getDefaultAutoSleep().idleMinutes, 45);
    });

    test('Riverpod providers expose demo data and dispose cleanly', () async {
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService.inMemory()),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(appModeProvider), AppMode.demo);
      final hosts = await container.read(hostsProvider.future);
      expect(hosts.length, 3);
      final templates = await container.read(templatesProvider.future);
      expect(templates.length, 8);
      final servers = await container.read(serversProvider.future);
      expect(servers.length, 3);

      final detail = await container.read(
        serverDetailProvider('srv_mc_survival').future,
      );
      expect(detail.name, 'マイクラ サバイバル鯖');
    });
  });

  group('LocalLanServer loopback HTTP + WebSocket', () {
    test('serves /info and broadcasts join, chat, ready, start, and reset', () async {
      final server = LocalLanServer();
      addTearDown(() => server.dispose());

      expect(server.isSupported, isTrue);
      final started = await server.start(
        serverName: 'テストLANルーム',
        hostName: 'HostPlayer',
        port: 0,
      );
      expect(started.isRunning, isTrue);
      expect(started.roomCode.length, 6);
      expect(started.port, greaterThan(0));

      // Verify GET /info over loopback HTTP.
      final infoResp = await http.get(
        Uri.parse('http://127.0.0.1:${started.port}/info'),
      );
      expect(infoResp.statusCode, HttpStatus.ok);
      final infoJson = jsonDecode(utf8.decode(infoResp.bodyBytes)) as Map<String, dynamic>;
      expect(infoJson['roomCode'], started.roomCode);
      expect(infoJson['serverName'], 'テストLANルーム');
      expect(infoJson['state'], 'waiting');

      // Connect real WebSocket loopback test player.
      final client = await server.connectLoopbackTestPlayer('Alice');
      addTearDown(client.close);

      final received = <Map<String, dynamic>>[];
      final doneChat = Completer<void>();
      final doneStart = Completer<void>();
      final doneReset = Completer<void>();
      final sub = client.messages.listen((frame) {
        received.add(frame);
        if (frame['type'] == 'message' &&
            (frame['message'] as Map?)?['text'] == 'よろしく！' &&
            !doneChat.isCompleted) {
          doneChat.complete();
        }
        if (frame['type'] == 'event' &&
            frame['event'] == 'start' &&
            !doneStart.isCompleted) {
          doneStart.complete();
        }
        if (frame['type'] == 'event' &&
            frame['event'] == 'reset' &&
            !doneReset.isCompleted) {
          doneReset.complete();
        }
      });
      addTearDown(sub.cancel);

      // Wait briefly for join state sync.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.currentState.players.any((p) => p.name == 'Alice'), isTrue);

      // Ready toggle via WebSocket client.
      await client.toggleReady(isReady: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final alice = server.currentState.players.firstWhere((p) => p.name == 'Alice');
      expect(alice.isReady, isTrue);

      // Chat broadcast via WebSocket client.
      await client.sendChat('よろしく！');
      await doneChat.future.timeout(const Duration(seconds: 3));

      // Start & reset game broadcast.
      await server.startGame();
      await doneStart.future.timeout(const Duration(seconds: 3));
      expect(server.currentState.state, 'in_game');

      await server.resetGame();
      await doneReset.future.timeout(const Duration(seconds: 3));
      expect(server.currentState.state, 'waiting');
      expect(
        server.currentState.players.firstWhere((p) => p.name == 'Alice').isReady,
        isFalse,
      );

      expect(received.any((f) => f['type'] == 'welcome'), isTrue);
    });
  });
}
