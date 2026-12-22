import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gameforge_app/core/services/android_background_bridge.dart';
import 'package:gameforge_app/features/lan_room/widgets/notification_permission_banner.dart';

const _channel = MethodChannel('dev.koan0717.gameforge/android_server');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The override must be cleared inside the test body (before invariants run).
  void android() => debugDefaultTargetPlatformOverride = TargetPlatform.android;
  void reset() => debugDefaultTargetPlatformOverride = null;

  late List<String> calls;
  String status = 'granted';

  setUp(() {
    calls = [];
    status = 'granted';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getNotificationPermission':
          return status;
        case 'requestNotificationPermission':
          status = 'granted';
          return status;
        case 'openNotificationSettings':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('parse maps native strings and defaults to granted', () {
    expect(NotificationPermission.parse('denied'), NotificationPermission.denied);
    expect(NotificationPermission.parse('permanentlyDenied').needsSettings, true);
    expect(NotificationPermission.parse('blocked').needsSettings, true);
    expect(NotificationPermission.parse(null).isGranted, true);
    expect(NotificationPermission.denied.needsSettings, false);
  });

  test('bridge is a no-op (granted) off Android', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(reset);
    expect(await AndroidBackgroundBridge.getNotificationPermission(),
        NotificationPermission.granted);
    expect(calls, isEmpty);
  });

  Future<void> pump(WidgetTester t) => t.pumpWidget(
        const MaterialApp(home: Scaffold(body: NotificationPermissionBanner())),
      );

  testWidgets('banner is hidden when permission is granted', (t) async {
    android();
    addTearDown(reset);
    await pump(t);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('notification-permission-banner')),
        findsNothing);
  });

  testWidgets('denied: banner requests permission and disappears', (t) async {
    android();
    addTearDown(reset);
    status = 'denied';
    await pump(t);
    await t.pumpAndSettle();
    expect(find.text('通知を許可'), findsOneWidget);
    await t.tap(find.text('通知を許可'));
    await t.pumpAndSettle();
    expect(calls, contains('requestNotificationPermission'));
    expect(find.byKey(const ValueKey('notification-permission-banner')),
        findsNothing);
  });

  testWidgets('permanentlyDenied: banner opens notification settings', (t) async {
    android();
    addTearDown(reset);
    status = 'permanentlyDenied';
    await pump(t);
    await t.pumpAndSettle();
    expect(find.text('通知設定を開く'), findsOneWidget);
    await t.tap(find.text('通知設定を開く'));
    await t.pumpAndSettle();
    expect(calls, contains('openNotificationSettings'));
    expect(calls, isNot(contains('requestNotificationPermission')));
  });
}
