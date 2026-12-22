import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/app.dart';
import 'package:gameforge_app/core/feature_flags.dart';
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

Future<void> _enterDemoAndOpenCloudVps(WidgetTester tester) async {
  final storage = StorageService.inMemory();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storage),
        // Unreleased feature: enabled explicitly for this test only.
        cloudVpsEnabledProvider.overrideWithValue(true),
      ],
      child: const GameForgeApp(),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('デモモードで今すぐ試す（サーバー不要）'));
  await tester.pumpAndSettle();

  await tester.tap(find.text('クラウドVPS'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'CloudVpsScreen renders Method A tab, toggles margin breakdown, provisions, controls power, and cancels at 390x844',
    (WidgetTester tester) async {
      _setPhoneViewport(tester);
      await _enterDemoAndOpenCloudVps(tester);

      expect(find.text('クラウドVPS（方式A）'), findsOneWidget);
      expect(find.text('方式A：専用VPS 1台仲介'), findsOneWidget);
      expect(find.text('Tokyo MOD専用VPS'), findsOneWidget);
      expect(find.text('SSH無効・専用分離'), findsOneWidget);

      final scrollable = find.byType(Scrollable).first;

      // Toggle operator margin breakdown
      await tester.scrollUntilVisible(
        find.text('運営マージン内訳を表示'),
        260,
        scrollable: scrollable,
      );
      await tester.ensureVisible(find.text('運営マージン内訳を表示'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('運営マージン内訳を表示'));
      await tester.pumpAndSettle();
      expect(find.textContaining('原価 \$'), findsWidgets);

      // Select MOD 8GB plan and enter server name
      await tester.scrollUntilVisible(
        find.text('専用VPS MOD特化 8GB'),
        -220,
        scrollable: scrollable,
      );
      await tester.tap(find.text('専用VPS MOD特化 8GB'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byType(TextField),
        -240,
        scrollable: scrollable,
      );
      await tester.enterText(find.byType(TextField), 'MOD専用クラウド');
      await tester.pumpAndSettle();

      // Order & provision
      final orderBtn = find.text('専用VPSを契約して自動構築（¥5,280/月）');
      await tester.scrollUntilVisible(orderBtn, 260, scrollable: scrollable);
      await tester.ensureVisible(orderBtn);
      await tester.pumpAndSettle();
      await tester.tap(orderBtn);
      await tester.pumpAndSettle();

      // Dismiss SnackBar so upper cards are unobstructed
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Scroll back up to verify new dedicated VPS card appeared
      await tester.scrollUntilVisible(
        find.text('MOD専用クラウド'),
        -320,
        scrollable: scrollable,
      );
      expect(find.text('MOD専用クラウド'), findsOneWidget);

      // Stop the newly created VPS
      await tester.ensureVisible(find.text('停止').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('停止').first);
      await tester.pumpAndSettle();
      expect(find.text('停止中'), findsWidgets);

      // Open cloud-init dialog
      await tester.tap(find.text('cloud-init').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('ssh_pwauth: false'), findsOneWidget);
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();

      // Cancel & destroy the first VPS
      await tester.ensureVisible(find.text('解約・破棄').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('解約・破棄').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('解約・破棄する'));
      await tester.pumpAndSettle();

      expect(find.text('MOD専用クラウド'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
