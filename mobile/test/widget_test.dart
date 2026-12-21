import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/app.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/storage_service.dart';

void main() {
  testWidgets('GameForgeApp renders AuthScreen smoke test', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService.inMemory()),
        ],
        child: const GameForgeApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('GameForge'), findsOneWidget);
    expect(find.text('デモモードで今すぐ試す（サーバー不要）'), findsOneWidget);
  });
}
