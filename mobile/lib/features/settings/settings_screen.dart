import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/demo_backend_service.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/widgets/game_ui_helpers.dart';
import '../windows_studio/windows_studio_screen.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

/// App settings screen for profile, Demo/Live mode switching, default Auto-Sleep, and diagnostics.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  static const String _dockerComposeCmd = 'docker compose up -d';

  Future<void> _toggleLiveMode(bool enableLive) async {
    final targetMode = enableLive ? AppMode.remote : AppMode.demo;
    if (enableLive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('ライブバックエンドへ切り替え'),
            content: const Text(
              'デモモードを終了してログアウトし、実際のGoバックエンドへのログイン画面へ戻ります。よろしいですか？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('キャンセル'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('切り替える'),
              ),
            ],
          );
        },
      );
      if (confirmed != true) return;
      await ref.read(appModeProvider.notifier).setMode(targetMode);
      await ref.read(authProvider.notifier).logout();
    } else {
      await ref.read(appModeProvider.notifier).setMode(AppMode.demo);
      await ref.read(authProvider.notifier).login(
            DemoGameServerRepository.demoEmail,
            DemoGameServerRepository.demoPassword,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('デモモードに切り替えました')),
      );
    }
  }

  Future<void> _editBaseUrl(String currentUrl) async {
    final controller = TextEditingController(text: currentUrl);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('バックエンドURLを編集'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            inputFormatters: AsciiInput.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Base URL',
              hintText: 'http://192.168.1.50:8080',
              helperText: '半角英数字で入力してください',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text.trim()),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (result != null && result.isNotEmpty) {
      await ref.read(activeBaseUrlProvider.notifier).setBaseUrl(result);
      ref.invalidate(healthProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('接続先URLを更新しました')),
      );
    }
  }

  Future<void> _copyCommand() async {
    await Clipboard.setData(const ClipboardData(text: _dockerComposeCmd));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('起動コマンドをコピーしました')),
    );
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('ログアウトしますか？'),
          content: const Text('現在のセッションを終了してログイン画面へ戻ります。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('ログアウト'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      await ref.read(authProvider.notifier).logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).value;
    final mode = ref.watch(appModeProvider);
    final baseUrl = ref.watch(activeBaseUrlProvider);
    final autoSleep = ref.watch(defaultAutoSleepProvider);
    final healthAsync = ref.watch(healthProvider);
    final isDemo = mode == AppMode.demo;

    final displayName = user?.displayName.isNotEmpty == true
        ? user!.displayName
        : 'ゲスト';
    final email = user?.email ?? '-';
    final initial = displayName.substring(0, 1).toUpperCase();

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // User Profile Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppColors.primary.withValues(alpha: 0.3),
                          AppColors.accent.withValues(alpha: 0.3),
                        ],
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.5),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      initial,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: (isDemo
                                    ? AppColors.sleeping
                                    : AppColors.running)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: (isDemo
                                      ? AppColors.sleeping
                                      : AppColors.running)
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            isDemo ? 'デモモード' : 'ライブバックエンド',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isDemo
                                  ? AppColors.sleeping
                                  : AppColors.running,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Connection Mode Switch
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(
                    isDemo ? Icons.science_rounded : Icons.cloud_done_rounded,
                    color: isDemo ? AppColors.sleeping : AppColors.running,
                  ),
                  title: const Text('ライブバックエンド接続'),
                  subtitle: Text(
                    isDemo
                        ? '現在はオフラインのデモシミュレータで動作中です'
                        : 'GoバックエンドAPIとリアルタイム通信中です',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: !isDemo,
                  onChanged: _toggleLiveMode,
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('設定中のバックエンドURL'),
                  subtitle: Text(
                    baseUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.consoleStyleWithColor(
                      AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  trailing: TextButton(
                    onPressed: () => _editBaseUrl(baseUrl),
                    child: const Text('編集'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Default Auto-Sleep Settings
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.bedtime_rounded,
                        size: 20,
                        color: AppColors.sleeping,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '新規サーバーのデフォルト自動スリープ',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('自動スリープを有効にする'),
                    subtitle: const Text(
                      '無人状態が続いたときに自動で省電力スリープへ移行します',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: autoSleep.enabled,
                    onChanged: (enabled) {
                      ref
                          .read(defaultAutoSleepProvider.notifier)
                          .update(autoSleep.copyWith(enabled: enabled));
                    },
                  ),
                  if (autoSleep.enabled) ...[
                    Row(
                      children: [
                        const Text(
                          'アイドル待機時間',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${autoSleep.idleMinutes} 分',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: autoSleep.idleMinutes.clamp(5, 120).toDouble(),
                      min: 5,
                      max: 120,
                      divisions: 23,
                      label: '${autoSleep.idleMinutes}分',
                      onChanged: (value) {
                        ref
                            .read(defaultAutoSleepProvider.notifier)
                            .update(
                              autoSleep.copyWith(idleMinutes: value.round()),
                            );
                      },
                    ),
                    const Divider(),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('夜間スケジュール停止'),
                      subtitle: const Text(
                        '指定した時間帯は自動でスリープを維持します',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: autoSleep.scheduleEnabled,
                      onChanged: (enabled) {
                        ref
                            .read(defaultAutoSleepProvider.notifier)
                            .update(
                              autoSleep.copyWith(scheduleEnabled: enabled),
                            );
                      },
                    ),
                    if (autoSleep.scheduleEnabled)
                      Row(
                        children: [
                          Expanded(
                            child: _HourDropdown(
                              label: '開始時刻',
                              value: autoSleep.sleepStartHour.clamp(0, 23),
                              onChanged: (hour) {
                                ref
                                    .read(defaultAutoSleepProvider.notifier)
                                    .update(
                                      autoSleep.copyWith(sleepStartHour: hour),
                                    );
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _HourDropdown(
                              label: '終了時刻',
                              value: autoSleep.sleepEndHour.clamp(0, 23),
                              onChanged: (hour) {
                                ref
                                    .read(defaultAutoSleepProvider.notifier)
                                    .update(
                                      autoSleep.copyWith(sleepEndHour: hour),
                                    );
                              },
                            ),
                          ),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Platform & Diagnostics Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.troubleshoot_rounded,
                        size: 20,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'プラットフォーム・接続診断',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  healthAsync.when(
                    loading: () => const Text(
                      'バックエンド診断を取得中…',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    error: (e, _) => Text(
                      'バックエンド未応答: $e',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.error,
                      ),
                    ),
                    data: (health) => Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _DiagChip(label: '状態', value: health.status),
                        _DiagChip(label: 'モード', value: health.runtimeMode),
                        _DiagChip(
                          label: 'Docker',
                          value: health.dockerAvailable ? '利用可能' : '未使用',
                        ),
                        _DiagChip(
                          label: 'リソース',
                          value:
                              '${formatMemoryMb(health.totalMemoryMb)} / ${health.cpuCores}コア',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const _DiagnosticNote(
                    icon: Icons.phone_iphone_rounded,
                    title: 'iOS ローカルネットワーク権限',
                    body:
                        '同一Wi-Fi内のホストやLANルームへ接続する際、iOS初回起動時に「ローカルネットワーク」へのアクセスを許可してください。',
                  ),
                  const SizedBox(height: 10),
                  const _DiagnosticNote(
                    icon: Icons.android_rounded,
                    title: 'Android LAN / クリアテキスト通信',
                    body:
                        'エミュレータからは http://10.0.2.2:8080、実機からはPCのLAN IP（例: http://192.168.1.50:8080）を指定してください。HTTP LAN接続は許可済みです。',
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'バックエンド起動コマンド',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _dockerComposeCmd,
                            style: AppTheme.consoleStyleWithColor(
                              AppColors.primary,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'コマンドをコピー',
                          visualDensity: VisualDensity.compact,
                          onPressed: _copyCommand,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Windows Server Studio Entry Card
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.desktop_windows_rounded,
                color: AppColors.primary,
              ),
              title: const Text(
                'Windows サーバー構築スタジオを開く',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'RAM / -Xms / -Xmx 割り当て・Forge/NeoForge start.bat 生成',
                style: TextStyle(fontSize: 11.5),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WindowsStudioScreen(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),

          // Logout Button
          OutlinedButton.icon(
            onPressed: _confirmLogout,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: BorderSide(color: AppColors.error.withValues(alpha: 0.45)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('ログアウト'),
          ),
        ],
      ),
    );
  }
}

class _HourDropdown extends StatelessWidget {
  const _HourDropdown({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isExpanded: true,
          isDense: true,
          dropdownColor: AppColors.surfaceHigh,
          items: List.generate(24, (hour) {
            return DropdownMenuItem<int>(
              value: hour,
              child: Text('${hour.toString().padLeft(2, '0')}:00'),
            );
          }),
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }
}

class _DiagChip extends StatelessWidget {
  const _DiagChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(fontSize: 11.5, color: AppColors.textPrimary),
      ),
    );
  }
}

class _DiagnosticNote extends StatelessWidget {
  const _DiagnosticNote({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: AppColors.textSecondary),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
