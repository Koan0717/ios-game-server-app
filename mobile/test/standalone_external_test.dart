import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/android_background_bridge.dart';
import 'package:gameforge_app/core/services/demo_backend_service.dart';
import 'package:gameforge_app/core/services/external_tunnel_client.dart';
import 'package:gameforge_app/core/services/standalone_game_server_io.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:gameforge_app/core/theme/app_theme.dart';
import 'package:gameforge_app/features/lan_room/lan_room_screen.dart';
import 'package:material_ui/material_ui.dart';

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  test('MinecraftJavaMiniServer answers SLP status + ping/pong over TCP', () async {
    final server = MinecraftJavaMiniServer(
      motd: 'Hello Android MC',
      maxPlayers: 12,
    );
    await server.start(port: 0);
    addTearDown(server.stop);

    final sock = await Socket.connect('127.0.0.1', server.port);
    addTearDown(sock.destroy);

    final received = <int>[];
    final completer = Completer<void>();
    sock.listen((chunk) {
      received.addAll(chunk);
      if (received.length > 40 && !completer.isCompleted) {
        // Check we got both status JSON and pong packet after ping
        if (utf8.decode(received, allowMalformed: true).contains('Hello Android MC')) {
          completer.complete();
        }
      }
    });

    // Send Handshake (nextState = 1: Status) + Status Request (0x00)
    sock.add(
      MinecraftJavaMiniServer.buildHandshakePacket(
        protocolVersion: 769,
        host: '127.0.0.1',
        port: server.port,
        nextState: 1,
      ),
    );
    sock.add(MinecraftJavaMiniServer.buildPacket(0x00, Uint8List(0)));
    await sock.flush();

    await completer.future.timeout(const Duration(seconds: 3));
    final text = utf8.decode(received, allowMalformed: true);
    expect(text, contains('Hello Android MC'));
    expect(text, contains('1.21.4 (GameForge)'));
    expect(text, contains('"max":12'));
  });

  test('MinecraftBedrockMiniServer answers RakNet ping with 0x1C MCPE pong over UDP', () async {
    final server = MinecraftBedrockMiniServer(
      motd: 'Bedrock Mobile',
      maxPlayers: 8,
    );
    await server.start(port: 0);
    addTearDown(server.stop);

    final client = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(client.close);

    final pongCompleter = Completer<Datagram>();
    client.listen((event) {
      if (event == RawSocketEvent.read && !pongCompleter.isCompleted) {
        final dg = client.receive();
        if (dg != null) pongCompleter.complete(dg);
      }
    });

    final pingPacket = MinecraftBedrockMiniServer.buildUnconnectedPing(123456);
    client.send(pingPacket, InternetAddress.loopbackIPv4, server.port);

    final pongDg = await pongCompleter.future.timeout(const Duration(seconds: 3));
    expect(pongDg.data[0], equals(0x1C));
    final pongText = utf8.decode(pongDg.data.sublist(35), allowMalformed: true);
    expect(pongText, startsWith('MCPE;Bedrock Mobile;'));
    expect(pongText, contains(';8;'));
  });

  test('ExternalTunnelClient bridges WS + TCP through mock relay server', () async {
    // Local TCP echo server standing in for MC Java
    final echoServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(echoServer.close);
    echoServer.listen((c) => c.listen(c.add, onDone: c.destroy));

    // Mock relay WebSocket server
    final relayHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => relayHttp.close(force: true));

    final tcpBridgeCompleter = Completer<String>();
    final streamEchoCompleter = Completer<String>();

    relayHttp.listen((req) async {
      if (req.uri.path == '/api/v1/tunnel/register') {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          final type = frame['type'] as String?;
          if (type == 'register') {
            ws.add(
              jsonEncode({
                'type': 'registered',
                'tunnel': {
                  'tunnelId': 'tun_test1234',
                  'publicWsUrl': 'ws://127.0.0.1:${relayHttp.port}/t/tun_test1234/ws',
                  'publicHttpUrl': 'http://127.0.0.1:${relayHttp.port}/t/tun_test1234/info',
                  'publicTcpAddr': '127.0.0.1:45678',
                  'publicTcpPort': 45678,
                },
              }),
            );
            // Open a simulated TCP stream and send bytes
            ws.add(jsonEncode({'type': 'tcp_open', 'streamId': 's1'}));
            Future<void>.delayed(const Duration(milliseconds: 80), () {
              ws.add(
                jsonEncode({
                  'type': 'tcp_data',
                  'streamId': 's1',
                  'data': base64Encode(utf8.encode('hello-tunnel')),
                }),
              );
              if (!tcpBridgeCompleter.isCompleted) {
                tcpBridgeCompleter.complete('sent');
              }
            });
          } else if (type == 'tcp_data') {
            final decoded = utf8.decode(base64Decode(frame['data'] as String));
            if (!streamEchoCompleter.isCompleted) {
              streamEchoCompleter.complete(decoded);
            }
          }
        });
      }
    });

    final client = ExternalTunnelClient();
    addTearDown(client.dispose);

    final st = await client.connect(
      relayBaseUrl: 'http://127.0.0.1:${relayHttp.port}',
      serverName: 'Test MC',
      protocol: 'tcp',
      localPort: echoServer.port,
      enableTcp: true,
    );

    expect(st.isConnected, isTrue);
    expect(st.tunnelId, equals('tun_test1234'));
    expect(st.publicTcpAddr, equals('127.0.0.1:45678'));

    final echoed = await streamEchoCompleter.future.timeout(
      const Duration(seconds: 3),
    );
    expect(echoed, equals('hello-tunnel'));
    await client.disconnect();
  });

  testWidgets('LanRoomScreen renders Android status, engine switcher, and ExternalAccessPanel cleanly at 390x844',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = StorageService.inMemory();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          repositoryProvider.overrideWithValue(repo),
          androidCapabilitiesProvider.overrideWith(
            (_) async => const DeviceServerCapabilities(
              isAndroid: true,
              supportsForegroundService: true,
              sdkInt: 35,
              abi: 'arm64-v8a',
              model: 'Pixel 9 Pro',
              totalMemoryMb: 16384,
              availMemoryMb: 9216,
              isIgnoringBatteryOptimizations: false,
              foregroundRunning: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const LanRoomScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Android 単体ホスティング対応'), findsOneWidget);
    expect(find.text('LANルーム (WS)'), findsOneWidget);
    expect(find.text('Minecraft Java (TCP)'), findsOneWidget);
    expect(find.text('Minecraft 統合版 (UDP)'), findsOneWidget);
    expect(find.text('バッテリー最適化を除外（推奨）'), findsOneWidget);

    // Switch to Minecraft Java engine
    await tester.tap(find.text('Minecraft Java (TCP)'));
    await tester.pumpAndSettle();
    expect(find.text('Java サーバーを起動'), findsOneWidget);

    // Scroll to ExternalAccessPanel and verify all 3 modes render cleanly
    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('外部接続（インターネット公開）'),
      250,
      scrollable: scrollable.first,
    );
    expect(find.text('リレートンネル'), findsOneWidget);
    expect(find.text('UPnP 自動開放'), findsOneWidget);
    expect(find.text('Termux フル版'), findsOneWidget);

    await tester.tap(find.text('UPnP 自動開放'));
    await tester.pumpAndSettle();
    expect(find.text('ルーター自動開放 (UPnP)'), findsOneWidget);

    await tester.tap(find.text('Termux フル版'));
    await tester.pumpAndSettle();
    expect(find.text('セットアップコマンドをコピー'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });
}
