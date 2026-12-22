import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameforge_app/core/models/host_pairing.dart';
import 'package:gameforge_app/core/models/minecraft_presets.dart';
import 'package:gameforge_app/core/providers/app_providers.dart';
import 'package:gameforge_app/core/services/android_background_bridge.dart';
import 'package:gameforge_app/core/services/demo_backend_service.dart';
import 'package:gameforge_app/core/services/storage_service.dart';
import 'package:gameforge_app/core/services/windows_host_service_io.dart';
import 'package:gameforge_app/core/theme/app_theme.dart';
import 'package:gameforge_app/features/hosts/hosts_screen.dart';
import 'package:gameforge_app/features/lan_room/lan_room_screen.dart';
import 'package:gameforge_app/features/windows_studio/windows_studio_screen.dart';
import 'package:gameforge_app/features/wizard/create_server_wizard_screen.dart';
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
  test('minecraft_presets recommends matching Java versions and generates JVM/Termux/Windows scripts', () {
    expect(kMinecraftVersionPresets.length, greaterThanOrEqualTo(25));
    expect(recommendedJavaForMcVersion('1.21.5'), JavaRuntimeVersion.java21);
    expect(recommendedJavaForMcVersion('1.21.4'), JavaRuntimeVersion.java21);
    expect(recommendedJavaForMcVersion('1.20.6'), JavaRuntimeVersion.java21);
    expect(recommendedJavaForMcVersion('LATEST'), JavaRuntimeVersion.java21);
    expect(recommendedJavaForMcVersion('1.20.1'), JavaRuntimeVersion.java17);
    expect(recommendedJavaForMcVersion('1.19.4'), JavaRuntimeVersion.java17);
    expect(recommendedJavaForMcVersion('1.17.1'), JavaRuntimeVersion.java17);
    expect(recommendedJavaForMcVersion('1.16.5'), JavaRuntimeVersion.java11);
    expect(recommendedJavaForMcVersion('1.15.2'), JavaRuntimeVersion.java8);
    expect(recommendedJavaForMcVersion('1.12.2'), JavaRuntimeVersion.java8);
    expect(recommendedJavaForMcVersion('1.8.9'), JavaRuntimeVersion.java8);
    expect(recommendedJavaForMcVersion('1.7.10'), JavaRuntimeVersion.java8);

    final jvm = buildJvmArgs(minMb: 2048, maxMb: 6144, useAikar: true);
    expect(jvm, contains('-Xms2048M'));
    expect(jvm, contains('-Xmx6144M'));
    expect(jvm, contains('-XX:+UseG1GC'));

    final neoScript = buildTermuxModScript(
      loader: MinecraftModLoader.neoforge,
      javaVersion: JavaRuntimeVersion.java21,
      mcVersion: '1.21.1',
      minMb: 1024,
      maxMb: 2048,
    );
    expect(neoScript, contains('openjdk-21'));
    expect(neoScript, contains('NeoForge 1.21.1'));
    expect(neoScript, contains('-Xmx2048M'));

    final forgeOldScript = buildTermuxModScript(
      loader: MinecraftModLoader.forge,
      javaVersion: JavaRuntimeVersion.java8,
      mcVersion: '1.12.2',
      minMb: 1024,
      maxMb: 2048,
    );
    expect(forgeOldScript, contains('openjdk-8'));
    expect(forgeOldScript, contains('Forge 1.12.2'));

    final bat = buildWindowsStartBat(
      loader: MinecraftModLoader.forge,
      javaVersion: JavaRuntimeVersion.java17,
      mcVersion: '1.20.1',
      minMb: 2048,
      maxMb: 4096,
    );
    expect(bat, contains('win_args.txt'));
    expect(bat, contains('@user_jvm_args.txt'));
  });

  test('WindowsHostService.prepareWorkspace generates eula, properties, JVM args, start.bat, manifest, and mods/', () async {
    final tmp = Directory.systemTemp.createTempSync('gameforge_win_test_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final svc = WindowsHostService();
    addTearDown(svc.dispose);

    final cfg = WindowsLocalServerConfig(
      serverName: 'Forge Mod World',
      serverDir: tmp.path,
      modLoader: MinecraftModLoader.neoforge,
      mcVersion: '1.21.1',
      javaVersion: JavaRuntimeVersion.java21,
      modrinthSlugs: 'sodium,jei',
      port: 25565,
      maxPlayers: 12,
      memoryMinMb: 2048,
      memoryMaxMb: 6144,
      useAikarFlags: true,
    );
    final path = await svc.prepareWorkspace(cfg);
    expect(path, equals(tmp.path));

    final sep = Platform.pathSeparator;
    expect(Directory('$path${sep}mods').existsSync(), isTrue);
    expect(File('$path${sep}eula.txt').readAsStringSync(), contains('eula=true'));
    expect(File('$path${sep}server.properties').readAsStringSync(), contains('server-port=25565'));

    final jvm = File('$path${sep}user_jvm_args.txt').readAsStringSync();
    expect(jvm, contains('-Xms2048M'));
    expect(jvm, contains('-Xmx6144M'));
    expect(jvm, contains('-XX:+UseG1GC'));

    final bat = File('$path${sep}start.bat').readAsStringSync();
    expect(bat, contains('win_args.txt'));
    expect(bat, contains('@user_jvm_args.txt'));

    final manifest = File('$path${sep}gameforge-server.json').readAsStringSync();
    expect(manifest, contains('"modLoader": "NEOFORGE"'));
    expect(manifest, contains('"modrinthSlugs": "sodium,jei"'));
  });

  testWidgets('CreateServerWizardScreen renders Forge/NeoForge and auto-selects recommended Java version at 390x844',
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
          home: const CreateServerWizardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Select Minecraft Java template in Step 1 and advance to Step 2
    await tester.tap(find.text('Minecraft Java'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('次へ'));
    await tester.pumpAndSettle();

    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('Java バージョン & MOD サーバー設定'),
      250,
      scrollable: scrollable.first,
    );
    expect(find.text('Java バージョン & MOD サーバー設定'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('NeoForge'),
      150,
      scrollable: scrollable.first,
    );
    await tester.tap(find.text('NeoForge'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('1.20.1 (MOD定番)'),
      150,
      scrollable: scrollable.first,
    );
    await tester.tap(find.text('1.20.1 (MOD定番)'));
    await tester.pumpAndSettle();

    // 1.20.1 should auto-recommend Java 17
    expect(find.text('Java 17 (推奨)'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Modrinth MOD スラッグ (カンマ区切り・任意)'),
      200,
      scrollable: scrollable.first,
    );
    expect(find.text('Modrinth MOD スラッグ (カンマ区切り・任意)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WindowsStudioScreen renders cleanly at 1280x800 and 390x844 with RAM presets and build action',
      (WidgetTester tester) async {
    final storage = StorageService.inMemory();
    final repo = DemoGameServerRepository(enableLiveUpdates: false);
    addTearDown(repo.dispose);

    for (final size in const [Size(1280, 800), Size(390, 844)]) {
      _setViewport(tester, size);
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey('win-${size.width.toInt()}'),
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            repositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const WindowsStudioScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PC ハードウェア & Java 環境'), findsOneWidget);
      final scrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('メモリー (RAM) / CPU 割り当て'),
        200,
        scrollable: scrollable.first,
      );
      expect(find.text('8 GB'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('1.12〜1.7'),
        200,
        scrollable: scrollable.first,
      );
      await tester.ensureVisible(find.text('1.12〜1.7'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.12〜1.7'));
      await tester.pumpAndSettle();
      expect(find.text('1.7.10 (クラシックMOD)'), findsOneWidget);
      await tester.ensureVisible(find.text('1.7.10 (クラシックMOD)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.7.10 (クラシックMOD)'));
      await tester.pumpAndSettle();
      expect(find.text('カスタム MC バージョン入力 (任意)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('構成ファイル生成 (start.bat / user_jvm_args.txt)'),
        250,
        scrollable: scrollable.first,
      );
      expect(find.text('NeoForge'), findsOneWidget);
      expect(find.text('Forge'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('ExternalAccessPanel hides Termux フル版 on iOS and shows MOD / PC連携',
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
          androidCapabilitiesProvider.overrideWith(
            (_) async => const DeviceServerCapabilities(
              isAndroid: false,
              isIos: true,
              supportsForegroundService: true,
              sdkInt: 0,
              abi: 'arm64',
              model: 'iPhone 16 Pro',
              totalMemoryMb: 8192,
              availMemoryMb: 4096,
              isIgnoringBatteryOptimizations: true,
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

    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('MOD / PC連携'),
      250,
      scrollable: scrollable.first,
    );
    expect(find.text('MOD / PC連携'), findsOneWidget);
    expect(find.text('Termux フル版'), findsNothing);

    await tester.ensureVisible(find.text('MOD / PC連携'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MOD / PC連携'));
    await tester.pumpAndSettle();
    expect(find.text('Java / MOD サーバーを作成 (PC / VPS)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('HostPairingPayload roundtrips gameforge://pair URI, JSON, URL, and bare Tailscale IP', () {
    const payload = HostPairingPayload(
      name: '自宅PC (Main)',
      baseUrl: 'http://100.84.19.72:8080/',
      region: 'tailscale',
      tags: ['windows', 'tailscale'],
      mode: 'native',
    );
    final uri = payload.toPairingUri();
    expect(uri, startsWith('gameforge://pair?'));

    final parsed = HostPairingPayload.tryParse(uri);
    expect(parsed, isNotNull);
    expect(parsed!.name, '自宅PC (Main)');
    expect(parsed.baseUrl, 'http://100.84.19.72:8080');
    expect(parsed.region, 'tailscale');
    expect(parsed.tags, ['windows', 'tailscale']);

    final fromBare = HostPairingPayload.tryParse('100.84.19.72');
    expect(fromBare, isNotNull);
    expect(fromBare!.baseUrl, 'http://100.84.19.72:8080');
    expect(fromBare.region, 'tailscale');

    final fromLan = HostPairingPayload.tryParse('http://192.168.1.24:8080');
    expect(fromLan, isNotNull);
    expect(fromLan!.region, 'home-lan');

    final fromJson = HostPairingPayload.tryParse(
      '{"name":"Home Win","baseUrl":"https://gf.example.com","region":"cloudflare"}',
    );
    expect(fromJson, isNotNull);
    expect(fromJson!.name, 'Home Win');
    expect(fromJson.baseUrl, 'https://gf.example.com');
    expect(HostPairingPayload.tryParse('   '), isNull);
  });

  testWidgets('WindowsStudioScreen syncs server to backend and opens pairing QR dialog cleanly',
      (WidgetTester tester) async {
    _setViewport(tester, const Size(1280, 800));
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
          home: const WindowsStudioScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('バックエンドへ登録（スマホ遠隔操作）'),
      250,
      scrollable: scrollable.first,
    );
    await tester.ensureVisible(find.text('バックエンドへ登録（スマホ遠隔操作）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('バックエンドへ登録（スマホ遠隔操作）'));
    await tester.pumpAndSettle();

    expect(find.textContaining('スマホ遠隔操作 同期済み:'), findsOneWidget);

    await tester.ensureVisible(find.text('スマホ連携 QR / コード表示'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('スマホ連携 QR / コード表示'));
    await tester.pumpAndSettle();

    expect(find.text('スマホ連携 QR / コード'), findsOneWidget);
    expect(find.text('連携コードをコピー'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HostsScreen imports Windows pairing code cleanly at 390x844',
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
          home: const HostsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Windows 連携コードで追加'), findsOneWidget);
    await tester.tap(find.text('Windows 連携コードで追加'));
    await tester.pumpAndSettle();

    const uri =
        'gameforge://pair?name=HomeWinPC&url=http%3A%2F%2F100.84.19.72%3A8080&region=tailscale&mode=native';
    await tester.enterText(find.byType(TextField).first, uri);
    await tester.pumpAndSettle();

    expect(find.text('登録プレビュー: HomeWinPC'), findsOneWidget);
    await tester.tap(find.text('連携して追加'));
    await tester.pumpAndSettle();

    final scrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('HomeWinPC'),
      250,
      scrollable: scrollable.first,
    );
    expect(find.text('HomeWinPC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
