import 'package:material_ui/material_ui.dart';

import '../../../core/services/android_background_bridge.dart';
import '../../../core/theme/app_theme.dart';

/// Shown on Android while the notification permission (POST_NOTIFICATIONS) is
/// missing: without it the foreground-service notification is hidden and the
/// user cannot tell that a server is running. Offers the system dialog while it
/// can still be shown, otherwise a shortcut to the app's notification settings.
class NotificationPermissionBanner extends StatefulWidget {
  const NotificationPermissionBanner({super.key});

  @override
  State<NotificationPermissionBanner> createState() =>
      _NotificationPermissionBannerState();
}

class _NotificationPermissionBannerState
    extends State<NotificationPermissionBanner> with WidgetsBindingObserver {
  NotificationPermission _status = NotificationPermission.granted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have changed the setting in system settings.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final status = await AndroidBackgroundBridge.getNotificationPermission();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _onPressed() async {
    if (_status.needsSettings) {
      await AndroidBackgroundBridge.openNotificationSettings();
      return;
    }
    final status = await AndroidBackgroundBridge.requestNotificationPermission();
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    if (_status.isGranted) return const SizedBox.shrink();
    final needsSettings = _status.needsSettings;
    return Container(
      key: const ValueKey('notification-permission-banner'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.starting.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.starting.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '通知が許可されていません',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.starting,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            needsSettings
                ? 'サーバー稼働中の通知が表示されません。設定から通知を許可してください。'
                : 'サーバー稼働中であることを通知でお知らせするため、通知の許可が必要です。',
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _onPressed,
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: AppColors.starting,
              side: BorderSide(color: AppColors.starting.withValues(alpha: 0.5)),
            ),
            icon: Icon(
              needsSettings
                  ? Icons.settings_rounded
                  : Icons.notifications_active_rounded,
              size: 15,
            ),
            label: Text(
              needsSettings ? '通知設定を開く' : '通知を許可',
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}
