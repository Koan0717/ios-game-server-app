import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/feature_flags.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../cloud_vps/cloud_vps_screen.dart';
import '../hosts/hosts_screen.dart';
import '../lan_room/lan_room_screen.dart';
import '../settings/settings_screen.dart';
import '../windows_studio/windows_studio_screen.dart';
import 'dashboard_screen.dart';

/// Responsive authenticated shell:
/// - Extended/compact sidebar [NavigationRail] with brand header on Windows and wide tablets/desktops
/// - Clean bottom [NavigationBar] on iOS/Android phones
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final cloudVpsEnabled = ref.watch(cloudVpsEnabledProvider);
    final selectedIndex = ref.watch(selectedHomeTabProvider);
    final mode = ref.watch(appModeProvider);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final useSidebar = isWindowsDesktop || screenWidth >= AppTheme.desktopBreakpoint;
    final extendedSidebar = screenWidth >= AppTheme.wideDesktopBreakpoint;

    void selectTab(int index) {
      ref.read(selectedHomeTabProvider.notifier).select(index);
    }

    final hostsIndex = (isWindowsDesktop ? 1 : 0) + (cloudVpsEnabled ? 3 : 2);

    final pages = <Widget>[
      if (isWindowsDesktop) const WindowsStudioScreen(),
      DashboardScreen(onOpenHostsTab: () => selectTab(hostsIndex)),
      const LanRoomScreen(),
      if (cloudVpsEnabled) const CloudVpsScreen(),
      const HostsScreen(),
      const SettingsScreen(),
    ];

    final navItems = <({IconData icon, IconData selectedIcon, String label})>[
      if (isWindowsDesktop)
        (
          icon: Icons.desktop_windows_outlined,
          selectedIcon: Icons.desktop_windows_rounded,
          label: 'Windows構築',
        ),
      (
        icon: Icons.dns_outlined,
        selectedIcon: Icons.dns_rounded,
        label: 'サーバー',
      ),
      (
        icon: Icons.wifi_tethering_outlined,
        selectedIcon: Icons.wifi_tethering_rounded,
        label: '端末サーバー',
      ),
      if (cloudVpsEnabled)
        (
          icon: Icons.cloud_outlined,
          selectedIcon: Icons.cloud_rounded,
          label: 'クラウドVPS',
        ),
      (
        icon: Icons.hub_outlined,
        selectedIcon: Icons.hub_rounded,
        label: 'ホスト',
      ),
      (
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: '設定',
      ),
    ];

    final safeIndex = selectedIndex.clamp(0, navItems.length - 1);

    if (useSidebar) {
      final isDemo = mode == AppMode.demo;
      return Scaffold(
        body: Row(
          children: [
            Container(
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(right: BorderSide(color: AppColors.border)),
              ),
              child: NavigationRail(
                extended: extendedSidebar,
                minWidth: 80,
                minExtendedWidth: 212,
                backgroundColor: Colors.transparent,
                selectedIndex: safeIndex,
                onDestinationSelected: selectTab,
                labelType: extendedSidebar
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                leading: Padding(
                  padding: EdgeInsets.fromLTRB(
                    extendedSidebar ? 12 : 0,
                    14,
                    extendedSidebar ? 12 : 0,
                    18,
                  ),
                  child: extendedSidebar
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _BrandLogo(size: 36),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'GameForge',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: (isDemo
                                            ? AppColors.accent
                                            : AppColors.running)
                                        .withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    isDemo ? 'デモモード' : 'ライブ接続',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: isDemo
                                          ? AppColors.accent
                                          : AppColors.running,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        )
                      : _BrandLogo(size: 38),
                ),
                destinations: navItems
                    .map(
                      (item) => NavigationRailDestination(
                        icon: Icon(item.icon),
                        selectedIcon: Icon(item.selectedIcon),
                        label: Text(item.label),
                      ),
                    )
                    .toList(),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: safeIndex,
                children: pages,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(
        index: safeIndex,
        children: pages,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: NavigationBar(
          selectedIndex: safeIndex,
          onDestinationSelected: selectTab,
          destinations: navItems
              .map(
                (item) => NavigationDestination(
                  icon: Icon(item.icon),
                  selectedIcon: Icon(item.selectedIcon),
                  label: item.label,
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}

class _BrandLogo extends StatelessWidget {
  const _BrandLogo({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primary.withValues(alpha: 0.28),
            AppColors.accent.withValues(alpha: 0.28),
          ],
        ),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.5),
          width: 1.2,
        ),
      ),
      child: Icon(
        Icons.dns_rounded,
        color: AppColors.primary,
        size: size * 0.54,
      ),
    );
  }
}
