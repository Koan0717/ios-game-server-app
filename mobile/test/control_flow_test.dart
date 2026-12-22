import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/models/models.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/demo_backend_service.dart';
import 'package:gameforge_app/core/services/game_server_repository.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:gameforge_app/core/theme/app_theme.dart';
import 'package:gameforge_app/core/utils/command_failure.dart';
import 'package:gameforge_app/features/lan_room/lan_room_screen.dart';
import 'package:gameforge_app/features/server_detail/server_detail_screen.dart';
import 'package:gameforge_app/features/server_detail/widgets/metrics_chart.dart';
import 'package:gameforge_app/features/server_detail/widgets/qr_share_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _FailingCommandRepository extends DemoGameServerRepository {
  _FailingCommandRepository() : super(enableLiveUpdates: false);

  @override
  Future<CommandResult> sendCommand(String id, String command) async {
    throw const ApiException(409, 'server is not running');
  }
}

class _WebStubLanNotifier extends LocalLanServerNotifier {
  @override
  LanRoomState build() {
    return const LanRoomState(
      isSupported: false,
      isRunning: false,
      state: 'idle',
    );
  }
}

Future<StorageService> _createLoggedInDemoStorage() async {
  final storage = StorageService.inMemory();
  await storage.setAppMode(AppMode.demo);
  await storage.setToken('demo-jwt-token-gameforge');
  await storage.setUserProfile(
    UserProfile(
      id: 'usr_demo_admin',
      email: DemoGameServerRepository.demoEmail,
      displayName: 'Demo Admin',
      createdAt: DateTime.utc(2026, 12, 1),
    ),
  );
  return storage;
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Widget home,
  required StorageService storage,
  DemoGameServerRepository? repo,
  bool overrideWebLan = false,
}) async {
  final effectiveRepo =
      repo ?? DemoGameServerRepository(enableLiveUpdates: false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        repositoryProvider.overrideWithValue(effectiveRepo),
        if (overrideWebLan)
          localLanServerProvider.overrideWith(_WebStubLanNotifier.new),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _verticalScrollable() {
  return find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
}

void main() {
  testWidgets('ServerDetailScreen overview, metrics, players, and QR dialog at 390x844',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
      storage: storage,
      repo: repo,
    );

    expect(find.text('マイクラ サバイバル鯖'), findsOneWidget);
    expect(find.text('稼働中'), findsWidgets);
    expect(find.text('モック'), findsOneWidget);
    expect(find.text('起動'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('再起動'), findsOneWidget);
    expect(find.text('削除'), findsOneWidget);
    expect(find.text('192.168.1.50:25565'), findsOneWidget);
    expect(find.text('CPU使用率'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('メモリ使用量'),
      250,
      scrollable: _verticalScrollable().first,
    );
    expect(find.text('メモリ使用量'), findsOneWidget);
    expect(find.byType(MetricsChart), findsWidgets);

    // Scroll to online players
    await tester.scrollUntilVisible(
      find.text('Steve_JP'),
      250,
      scrollable: _verticalScrollable().first,
    );
    expect(find.text('Steve_JP'), findsOneWidget);
    expect(find.text('Alex_K'), findsOneWidget);
    expect(find.text('Kenta'), findsOneWidget);

    // Scroll back up to QR share button
    await tester.scrollUntilVisible(
      find.text('QRコード共有'),
      -250,
      scrollable: _verticalScrollable().first,
    );
    await tester.tap(find.text('QRコード共有'));
    await tester.pumpAndSettle();

    expect(find.byType(QrShareDialog), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('アドレスをコピー'), findsOneWidget);
    expect(find.text('招待テキストをコピー'), findsOneWidget);

    await tester.tap(find.byTooltip('閉じる'));
    await tester.pumpAndSettle();
    expect(find.byType(QrShareDialog), findsNothing);
  });

  testWidgets('ServerDetailScreen console tab renders logs and sends commands',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
      storage: storage,
      repo: repo,
    );

    await tester.tap(find.text('コンソール'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Starting Minecraft server'), findsOneWidget);

    // Send "list" via quick command chip
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    expect(find.text('> list'), findsOneWidget);
    expect(
      find.textContaining('There are 3 of a max of 20 players online'),
      findsOneWidget,
    );

    // Send "help" via input field
    final input = find.byType(TextField);
    await tester.enterText(input, 'help');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text('> help'), findsOneWidget);
    expect(find.textContaining('利用可能なコマンド'), findsOneWidget);

    // Command history up arrow restores last command
    await tester.tap(find.byTooltip('前のコマンド'));
    await tester.pump();
    final fieldWidget = tester.widget<TextField>(input);
    expect(fieldWidget.controller?.text, 'help');
  });

  testWidgets('ServerDetailScreen console keeps a failed command visible',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = _FailingCommandRepository();
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
      storage: storage,
      repo: repo,
    );
    await tester.tap(find.text('コンソール'));
    await tester.pumpAndSettle();

    final input = find.byType(TextField);
    await tester.enterText(input, 'say hello');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    // Failure is written into the console (command + reason with status code)...
    expect(find.textContaining('コマンド失敗: say hello'), findsOneWidget);
    expect(find.textContaining('HTTP 409: server is not running'), findsWidgets);
    // ...a snack bar is shown...
    expect(find.textContaining('コマンド送信エラー'), findsOneWidget);
    // ...and the typed command is restored for a retry.
    expect(tester.widget<TextField>(input).controller?.text, 'say hello');
  });

  test('describeCommandFailure formats status code and message', () {
    expect(
      describeCommandFailure(const ApiException(409, 'server is not running')),
      'HTTP 409: server is not running',
    );
    expect(
      describeCommandFailure(const ApiException(0, 'ネットワークエラー: refused')),
      'ネットワークエラー: refused',
    );
    expect(describeCommandFailure(StateError('boom')), contains('boom'));
    final entry = commandFailureEntry('stop', const ApiException(500, 'x'));
    expect(entry.level, 'error');
    expect(entry.message, contains('stop'));
    expect(entry.message, contains('HTTP 500: x'));
  });

  testWidgets('ServerDetailScreen config tab toggles whitelist, adds player, and saves',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
      storage: storage,
      repo: repo,
    );

    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();

    expect(find.text('server.properties'), findsOneWidget);
    expect(find.text('環境変数 (envVars)'), findsOneWidget);

    final listScroll = _verticalScrollable().first;
    await tester.scrollUntilVisible(
      find.text('ホワイトリストを有効にする'),
      300,
      scrollable: listScroll,
    );
    expect(find.text('ホワイトリスト管理'), findsOneWidget);

    // Toggle whitelist switch off and back on
    final whitelistSwitch = find.widgetWithText(
      SwitchListTile,
      'ホワイトリストを有効にする',
    );
    await tester.tap(whitelistSwitch);
    await tester.pumpAndSettle();
    await tester.tap(whitelistSwitch);
    await tester.pumpAndSettle();

    // Add a player to the whitelist
    final playerField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'プレイヤー名を入力',
    );
    await tester.scrollUntilVisible(
      playerField,
      150,
      scrollable: listScroll,
    );
    await tester.enterText(playerField, 'TestHero_JP');
    await tester.tap(find.widgetWithText(FilledButton, '追加'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(Chip, 'TestHero_JP'), findsOneWidget);

    // Verify auto-sleep section exists
    await tester.scrollUntilVisible(
      find.text('自動スリープ（省コスト）設定'),
      250,
      scrollable: listScroll,
    );
    expect(find.text('自動スリープ（省コスト）設定'), findsOneWidget);

    // Save config
    await tester.tap(find.text('設定を保存'));
    await tester.pumpAndSettle();

    expect(find.text('設定を保存しました'), findsOneWidget);
    final updatedServer = await repo.getServer('srv_mc_survival');
    expect(updatedServer.config.whitelist, contains('TestHero_JP'));
    expect(updatedServer.config.whitelistEnabled, isTrue);
  });

  testWidgets('ServerDetailScreen backups tab creates a new backup',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
      storage: storage,
      repo: repo,
    );

    await tester.tap(find.text('バックアップ'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('今すぐバックアップ作成'));
    await tester.pumpAndSettle();

    final dialogField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogField, 'テスト前バックアップ');
    await tester.tap(find.widgetWithText(FilledButton, '作成'));
    await tester.pumpAndSettle();

    expect(find.text('テスト前バックアップ'), findsOneWidget);
    expect(find.text('バックアップ「テスト前バックアップ」を作成しました'), findsOneWidget);
  });

  testWidgets('LanRoomScreen renders Web unsupported notice cleanly at 390x844',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const LanRoomScreen(),
      storage: storage,
      repo: repo,
      overrideWebLan: true,
    );

    expect(find.text('LANルームサーバー'), findsOneWidget);
    expect(find.text('非対応'), findsOneWidget);
    expect(find.text('Webブラウザ版の制限について'), findsOneWidget);
    expect(find.text('ルーム設定'), findsOneWidget);
    expect(find.text('ルームを開始'), findsOneWidget);
  });

  testWidgets('LanRoomScreen starts room, chats, starts game, and stops cleanly at 390x844',
      (WidgetTester tester) async {
    _usePhoneViewport(tester);
    final storage = await _createLoggedInDemoStorage();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await _pumpApp(
      tester,
      home: const LanRoomScreen(),
      storage: storage,
      repo: repo,
    );

    expect(find.text('LANルームサーバー'), findsOneWidget);
    expect(find.text('ルーム設定'), findsOneWidget);

    // Use port 0 (auto-assign) so tests never collide with occupied ports
    final portField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'ポート',
    );
    await tester.enterText(portField, '0');
    await tester.pump();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(LanRoomScreen)),
    );

    await tester.tap(find.text('ルームを開始'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        if (container.read(localLanServerProvider).isRunning) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();

    expect(find.text('ルームを停止'), findsOneWidget);
    expect(find.text('ルームコード'), findsOneWidget);
    expect(find.text('QRコード共有'), findsOneWidget);

    final listScroll = _verticalScrollable().first;
    await tester.scrollUntilVisible(
      find.text('ゲーム開始ブロードキャスト'),
      250,
      scrollable: listScroll,
    );
    await tester.tap(find.text('ゲーム開始ブロードキャスト'));
    await tester.pumpAndSettle();
    expect(find.text('待機状態にリセット'), findsOneWidget);
    expect(find.text('ゲーム中'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('ロビーチャット'),
      250,
      scrollable: listScroll,
    );
    final chatField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'チャットを送信…',
    );
    ScaffoldMessenger.of(tester.element(find.byType(LanRoomScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await tester.ensureVisible(chatField);
    await tester.enterText(chatField, 'こんにちはLAN!');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(find.text('こんにちはLAN!'), findsOneWidget);

    // Stop room cleanly before test ends
    await tester.scrollUntilVisible(
      find.text('ルームを停止'),
      -400,
      scrollable: listScroll,
    );
    await tester.tap(find.text('ルームを停止'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        if (!container.read(localLanServerProvider).isRunning) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('ルームを開始'), findsOneWidget);
  });
}
