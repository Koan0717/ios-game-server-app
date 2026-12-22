import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/models/models.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/demo_backend_service.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:gameforge_app/core/theme/app_theme.dart';
import 'package:gameforge_app/features/server_detail/server_detail_screen.dart';
import 'package:gameforge_app/features/server_detail/widgets/server_internal_tab.dart';
import 'package:material_ui/material_ui.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  testWidgets('ServerDetailScreen Java 内部管理 tab manages worlds, MODs, and Files shared folder at 390x844',
      (WidgetTester tester) async {
    _setViewport(tester, const Size(390, 844));
    final storage = StorageService.inMemory();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          repositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const ServerDetailScreen(serverId: 'srv_mc_survival'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('内部管理'));
    await tester.pumpAndSettle();

    expect(find.text('ワールド管理（切替・新規・バックアップ）'), findsOneWidget);
    expect(find.text('MOD (.jar)'), findsOneWidget);
    expect(find.text('リソースパック (.zip)'), findsOneWidget);
    expect(find.text('データパック (.zip)'), findsOneWidget);

    // Create a new world
    await tester.tap(find.text('新規ワールド作成'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'season2');
    await tester.tap(find.text('作成'));
    await tester.pumpAndSettle();
    expect(find.text('season2'), findsOneWidget);

    // Dismiss creation SnackBar before tapping lower button
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Open shared folder sheet & add sample MOD
    final scrollable = find.descendant(
      of: find.byType(ServerInternalTab),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.scrollUntilVisible(
      find.text('共有フォルダから取込'),
      250,
      scrollable: scrollable.first,
    );
    await tester.ensureVisible(find.text('共有フォルダから取込'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('共有フォルダから取込'));
    await tester.pumpAndSettle();
    expect(find.textContaining('GameForge → mods'), findsOneWidget);
    await tester.ensureVisible(find.text('サンプルパックを追加（テスト）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルパックを追加（テスト）'));
    await tester.pumpAndSettle();

    expect(find.text('sample_optimizer.jar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ServerInternalTab Bedrock mode renders BP/RP tabs, toggles pack, and switches worlds at 390x844',
      (WidgetTester tester) async {
    _setViewport(tester, const Size(390, 844));
    final storage = StorageService.inMemory();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    final bedrockSrv = await repo.createServer(
      const CreateServerRequest(
        name: 'Bedrock Realm',
        templateId: 'minecraft-bedrock',
        port: 19132,
        maxPlayers: 10,
        memoryLimitMb: 2048,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          repositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(body: ServerInternalTab(server: bedrockSrv)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BP ビヘイビアパック'), findsOneWidget);
    expect(find.text('RP リソースパック'), findsOneWidget);
    expect(find.text('sky_island'), findsOneWidget);

    // Switch active world to sky_island
    await tester.tap(find.text('切替'));
    await tester.pumpAndSettle();
    expect(find.text('ワールドを「sky_island」に切り替えました'), findsOneWidget);

    // Toggle BP switch and verify RP tab
    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('Custom Tools BP'),
      250,
      scrollable: scrollable.first,
    );
    expect(find.text('Custom Tools BP'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('RP リソースパック'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RP リソースパック'));
    await tester.pumpAndSettle();
    expect(find.text('Cozy Clear UI RP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
