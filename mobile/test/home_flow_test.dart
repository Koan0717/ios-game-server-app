import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/app.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:material_ui/material_ui.dart';

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpAppAndEnterDemo(WidgetTester tester) async {
  final storage = StorageService.inMemory();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [storageServiceProvider.overrideWithValue(storage)],
      child: const GameForgeApp(),
    ),
  );
  await tester.pumpAndSettle();

  expect(find.text('デモモードで今すぐ試す（サーバー不要）'), findsOneWidget);
  await tester.tap(find.text('デモモードで今すぐ試す（サーバー不要）'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'AuthScreen demo CTA enters Dashboard with 3 seeded servers (no overflow)',
    (WidgetTester tester) async {
      _setPhoneViewport(tester);
      await _pumpAppAndEnterDemo(tester);

      expect(find.text('マイクラ サバイバル鯖'), findsOneWidget);
      expect(find.text('パルワールド フレンド鯖'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Factorio 自動化工場'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Factorio 自動化工場'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Wizard 3-step flow shows custom-docker fields and creates a new server',
    (WidgetTester tester) async {
      _setPhoneViewport(tester);
      await _pumpAppAndEnterDemo(tester);

      await tester.tap(find.text('サーバー作成'));
      await tester.pumpAndSettle();

      // Step 1: pick Custom Docker template
      final customTemplateFinder = find.text('Custom Docker');
      await tester.scrollUntilVisible(
        customTemplateFinder,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(customTemplateFinder);
      await tester.pumpAndSettle();

      await tester.tap(find.text('次へ'));
      await tester.pumpAndSettle();

      // Step 2: verify Custom Docker controls render cleanly
      expect(find.text('Custom Docker 設定'), findsOneWidget);
      expect(find.text('Docker イメージ'), findsOneWidget);
      expect(find.text('環境変数 (ENV)'), findsOneWidget);
      expect(find.text('ボリュームマウント'), findsOneWidget);

      await tester.tap(find.text('次へ'));
      await tester.pumpAndSettle();

      // Step 3: summary & create only
      expect(find.text('構成サマリー'), findsOneWidget);
      expect(find.text('作成して起動'), findsOneWidget);
      expect(find.text('作成のみ'), findsOneWidget);

      await tester.tap(find.text('作成のみ'));
      await tester.pumpAndSettle();

      // Navigated to ServerDetailScreen for the created server
      expect(find.text('Custom Docker サーバー'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hosts and Settings tabs render cleanly at 390x844 with zero overflow',
    (WidgetTester tester) async {
      _setPhoneViewport(tester);
      await _pumpAppAndEnterDemo(tester);

      // Unreleased paid Cloud VPS tab must be hidden in default builds.
      expect(find.text('クラウドVPS'), findsNothing);

      // Hosts tab
      await tester.tap(find.text('ホスト'));
      await tester.pumpAndSettle();

      expect(find.text('ホスト管理'), findsOneWidget);
      expect(find.text('内蔵デモホスト'), findsOneWidget);
      expect(find.text('自宅PC (Docker)'), findsOneWidget);
      expect(find.text('Tokyo VPS'), findsOneWidget);
      expect(find.text('すべて確認'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Settings tab
      await tester.tap(find.text('設定'));
      await tester.pumpAndSettle();

      expect(find.text('Demo Admin'), findsOneWidget);
      expect(find.text('ライブバックエンド接続'), findsOneWidget);
      expect(find.text('新規サーバーのデフォルト自動スリープ'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('ログアウト'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('docker compose up -d'), findsOneWidget);
      expect(find.text('ログアウト'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
