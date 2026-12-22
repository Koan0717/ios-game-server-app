import 'package:material_ui/material_ui.dart';

import '../../../core/services/android_background_bridge.dart';
import '../../../core/theme/app_theme.dart';
import 'notification_permission_banner.dart';

/// Displays live Android / iOS standalone hosting protection, keep-awake control,
/// and hardware telemetry (CPU, temperature/thermal, battery, RAM, storage).
class DeviceTelemetryCard extends StatelessWidget {
  const DeviceTelemetryCard({
    super.key,
    required this.caps,
    required this.serverActive,
    required this.onRefresh,
    required this.onToggleKeepAwake,
  });

  final DeviceServerCapabilities caps;
  final bool serverActive;
  final VoidCallback onRefresh;
  final ValueChanged<bool> onToggleKeepAwake;

  @override
  Widget build(BuildContext context) {
    final isAndroid = caps.isAndroid;
    final isIos = caps.isIos;
    final isHot = caps.isHot;
    final accentColor = isHot
        ? AppColors.error
        : (isAndroid || isIos)
            ? (serverActive ? AppColors.running : AppColors.primary)
            : AppColors.textSecondary;

    final title = isAndroid
        ? 'Android 単体ホスティング対応'
        : isIos
            ? 'iOS 単体ホスティング対応'
            : '端末単体ホスティング';

    final hasTelemetry = isAndroid ||
        isIos ||
        caps.totalMemoryMb > 0 ||
        caps.storageTotalGb > 0 ||
        caps.cpuCores > 0;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(
          color: isHot
              ? AppColors.error.withValues(alpha: 0.6)
              : (serverActive && (isAndroid || isIos))
                  ? AppColors.running.withValues(alpha: 0.45)
                  : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isAndroid
                    ? Icons.phone_android_rounded
                    : isIos
                        ? Icons.phone_iphone_rounded
                        : Icons.smartphone_rounded,
                size: 18,
                color: accentColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (isAndroid || isIos)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isHot
                        ? '高温注意'
                        : serverActive
                            ? (isAndroid ? 'バックグラウンド保護ON' : 'スリープ防止ON')
                            : '待機中',
                    style: TextStyle(
                      color: accentColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              IconButton(
                onPressed: onRefresh,
                tooltip: '更新',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.refresh_rounded,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            isAndroid
                ? 'ForegroundService + WakeLock + WiFiLock でアプリ切替・画面OFF時もサーバーを維持します。(${caps.model} / ${caps.abi})'
                : isIos
                    ? 'iOS でも「画面スリープ防止」を ON にすれば端末単体サーバーとして稼働できます（バックグラウンド移行時は OS の猶予時間内のみ維持）。(${caps.model})'
                    : 'Android / iOS 実機では CPU・温度・メモリ・ストレージ容量のリアルタイム監視と端末維持保護が有効になります。',
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),

          if (hasTelemetry) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    icon: Icons.memory_rounded,
                    label: 'CPU',
                    value: caps.cpuPercent > 0
                        ? '${caps.cpuPercent.toStringAsFixed(1)}%'
                        : (caps.cpuCores > 0 ? '${caps.cpuCores} コア' : '計測中'),
                    sub: _buildCpuSub(caps),
                    ratio: caps.cpuPercent > 0
                        ? (caps.cpuPercent / 100.0).clamp(0.0, 1.0)
                        : null,
                    barColor: AppColors.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    icon: Icons.thermostat_rounded,
                    label: '温度 / 電池',
                    value: _buildTempHeadline(caps),
                    sub: _buildTempSub(caps),
                    ratio: caps.batteryLevel >= 0
                        ? (caps.batteryLevel / 100.0).clamp(0.0, 1.0)
                        : null,
                    barColor: isHot ? AppColors.error : AppColors.running,
                    highlightError: isHot,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    icon: Icons.developer_board_rounded,
                    label: 'メモリ (RAM)',
                    value: caps.totalMemoryMb > 0
                        ? '${(caps.usedMemoryMb / 1024).toStringAsFixed(1)} / ${(caps.totalMemoryMb / 1024).toStringAsFixed(1)} GB'
                        : '取得不可',
                    sub: caps.totalMemoryMb > 0
                        ? '空き ${(caps.availMemoryMb / 1024).toStringAsFixed(1)} GB'
                        : null,
                    ratio: caps.totalMemoryMb > 0 ? caps.memoryUsageRatio : null,
                    barColor: caps.memoryUsageRatio > 0.85
                        ? AppColors.starting
                        : AppColors.accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    icon: Icons.storage_rounded,
                    label: 'ストレージ容量',
                    value: caps.storageTotalGb > 0
                        ? '${caps.storageFreeGb.toStringAsFixed(1)} GB 空き'
                        : '取得不可',
                    sub: caps.storageTotalGb > 0
                        ? '合計 ${caps.storageTotalGb.toStringAsFixed(1)} GB'
                        : null,
                    ratio:
                        caps.storageTotalGb > 0 ? caps.storageUsageRatio : null,
                    barColor: caps.storageUsageRatio > 0.9
                        ? AppColors.error
                        : AppColors.running,
                  ),
                ),
              ],
            ),
          ],

          if (isIos) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.wb_sunny_outlined,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '画面スリープ防止（iOS 稼働維持）',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Switch(
                    value: caps.keepAwakeEnabled,
                    onChanged: onToggleKeepAwake,
                  ),
                ],
              ),
            ),
          ],

          if (isAndroid) const NotificationPermissionBanner(),

          if (isAndroid && !caps.isIgnoringBatteryOptimizations) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () =>
                  AndroidBackgroundBridge.openBatteryOptimizationSettings(),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.starting,
                side: BorderSide(
                  color: AppColors.starting.withValues(alpha: 0.5),
                ),
              ),
              icon: const Icon(Icons.battery_saver_rounded, size: 15),
              label: const Text(
                'バッテリー最適化を除外（推奨）',
                style: TextStyle(fontSize: 11.5),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _buildCpuSub(DeviceServerCapabilities c) {
    final parts = <String>[
      if (c.cpuCores > 0) '${c.cpuCores} core',
      if (c.cpuFreqMhz > 0) '${c.cpuFreqMhz} MHz',
    ];
    return parts.isEmpty ? c.abi : parts.join(' • ');
  }

  String _buildTempHeadline(DeviceServerCapabilities c) {
    if (c.cpuTempC != null) {
      return 'CPU ${c.cpuTempC!.toStringAsFixed(1)}°C';
    }
    if (c.batteryTempC != null) {
      return '電池 ${c.batteryTempC!.toStringAsFixed(1)}°C';
    }
    return c.thermalLabel;
  }

  String _buildTempSub(DeviceServerCapabilities c) {
    final parts = <String>[
      if (c.cpuTempC != null && c.batteryTempC != null)
        '電池 ${c.batteryTempC!.toStringAsFixed(1)}°C',
      if (c.cpuTempC == null && c.batteryTempC == null)
        'サーマル状態',
      if (c.batteryLevel >= 0)
        '${c.batteryLevel}%${c.isCharging ? ' (充電中)' : ''}',
    ];
    return parts.join(' • ');
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.label,
    required this.value,
    this.sub,
    this.ratio,
    required this.barColor,
    this.highlightError = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? sub;
  final double? ratio;
  final Color barColor;
  final bool highlightError;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlightError
              ? AppColors.error.withValues(alpha: 0.5)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: barColor),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: highlightError ? AppColors.error : AppColors.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (sub != null && sub!.isNotEmpty) ...[
            const SizedBox(height: 1),
            Text(
              sub!,
              style: const TextStyle(
                fontSize: 10.5,
                color: AppColors.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (ratio != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                backgroundColor: AppColors.surfaceHigh,
                color: barColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
