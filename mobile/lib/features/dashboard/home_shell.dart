import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers/app_providers.dart';
import '../cloud_vps/cloud_vps_screen.dart';
import '../hosts/hosts_screen.dart';
import '../lan_room/lan_room_screen.dart';
import '../settings/settings_screen.dart';
import '../windows_studio/windows_studio_screen.dart';
import 'dashboard_screen.dart';

/// Main authenticated shell with 5-destination bottom [NavigationBar] on mobile/Web
/// and a 6-destination [NavigationRail] including Windows Server Studio on Windows desktop.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final selectedIndex = ref.watch(selectedHomeTabProvider);
    void selectTab(int index) {
      ref.read(selectedHomeTabProvider.notifier).select(index);
    }

    if (isWindowsDesktop) {
      final safeIndex = selectedIndex.clamp(0, 5);
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: safeIndex,
              onDestinationSelected: selectTab,
              labelType: NavigationRailLabelType.all,
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.desktop_windows_outlined),
                  selectedIcon: Icon(Icons.desktop_windows_rounded),
                  label: Text('Windows構築'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.dns_outlined),
                  selectedIcon: Icon(Icons.dns_rounded),
                  label: Text('サーバー'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.wifi_tethering_outlined),
                  selectedIcon: Icon(Icons.wifi_tethering_rounded),
                  label: Text('端末サーバー'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.cloud_outlined),
                  selectedIcon: Icon(Icons.cloud_rounded),
                  label: Text('クラウドVPS'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.hub_outlined),
                  selectedIcon: Icon(Icons.hub_rounded),
                  label: Text('ホスト'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: Text('設定'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: IndexedStack(
                index: safeIndex,
                children: [
                  const WindowsStudioScreen(),
                  DashboardScreen(onOpenHostsTab: () => selectTab(4)),
                  const LanRoomScreen(),
                  const CloudVpsScreen(),
                  const HostsScreen(),
                  const SettingsScreen(),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final mobileIndex = selectedIndex.clamp(0, 4);
    return Scaffold(
      body: IndexedStack(
        index: mobileIndex,
        children: [
          DashboardScreen(onOpenHostsTab: () => selectTab(3)),
          const LanRoomScreen(),
          const CloudVpsScreen(),
          const HostsScreen(),
          const SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: mobileIndex,
        onDestinationSelected: selectTab,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dns_outlined),
            selectedIcon: Icon(Icons.dns_rounded),
            label: 'サーバー',
          ),
          NavigationDestination(
            icon: Icon(Icons.wifi_tethering_outlined),
            selectedIcon: Icon(Icons.wifi_tethering_rounded),
            label: '端末サーバー',
          ),
          NavigationDestination(
            icon: Icon(Icons.cloud_outlined),
            selectedIcon: Icon(Icons.cloud_rounded),
            label: 'クラウドVPS',
          ),
          NavigationDestination(
            icon: Icon(Icons.hub_outlined),
            selectedIcon: Icon(Icons.hub_rounded),
            label: 'ホスト',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: '設定',
          ),
        ],
      ),
    );
  }
}
