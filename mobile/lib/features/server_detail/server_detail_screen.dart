import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_failure.dart';
import '../lan_room/lan_room_screen.dart';
import 'widgets/metrics_chart.dart';
import 'widgets/qr_share_dialog.dart';
import 'widgets/server_internal_tab.dart';

String _formatEndpoint(String connectAddress, int port) {
  final trimmed = connectAddress.trim();
  if (trimmed.isEmpty) return port > 0 ? ':$port' : '未設定';
  if (port <= 0) return trimmed;
  if (trimmed.contains('://') || trimmed.endsWith(':$port')) return trimmed;
  final colonIdx = trimmed.lastIndexOf(':');
  if (colonIdx > 0 && !trimmed.contains(']')) {
    final after = trimmed.substring(colonIdx + 1);
    if (int.tryParse(after) != null) return trimmed;
  }
  return '$trimmed:$port';
}

String _runtimeLabel(String runtimeType) {
  switch (runtimeType.toLowerCase()) {
    case 'docker':
      return 'Docker';
    case 'room':
      return 'ルーム';
    case 'mock':
    default:
      return 'モック';
  }
}

IconData _runtimeIcon(String runtimeType) {
  switch (runtimeType.toLowerCase()) {
    case 'docker':
      return Icons.widgets_rounded;
    case 'room':
      return Icons.wifi_tethering_rounded;
    case 'mock':
    default:
      return Icons.memory_rounded;
  }
}

String _relativeTime(DateTime dateTime) {
  if (dateTime.millisecondsSinceEpoch <= 0) return '記録なし';
  final diff = DateTime.now().toUtc().difference(dateTime.toUtc());
  if (diff.inSeconds < 60) return 'たった今';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分前';
  if (diff.inHours < 24) return '${diff.inHours}時間前';
  if (diff.inDays < 7) return '${diff.inDays}日前';
  return DateFormat('yyyy/MM/dd HH:mm').format(dateTime.toLocal());
}

void _showSnackBar(BuildContext context, String message, {bool isError = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? AppColors.error.withValues(alpha: 0.9)
            : AppColors.surfaceHigh,
      ),
    );
}

class ServerDetailScreen extends ConsumerStatefulWidget {
  const ServerDetailScreen({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<ServerDetailScreen> createState() => _ServerDetailScreenState();
}

class _ServerDetailScreenState extends ConsumerState<ServerDetailScreen> {
  String? _liveStatus;

  void _refreshAll() {
    ref.read(serverDetailProvider(widget.serverId).notifier).refresh();
    ref.invalidate(serverMetricsProvider(widget.serverId));
    ref.invalidate(serverLogsProvider(widget.serverId));
    ref.read(serverBackupsProvider(widget.serverId).notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final serverAsync = ref.watch(serverDetailProvider(widget.serverId));

    ref.listen<AsyncValue<ConsoleStreamEvent>>(
      serverConsoleStreamProvider(widget.serverId),
      (_, next) {
        final event = next.value;
        if (event == null) return;
        if (event.type == 'status' &&
            event.status != null &&
            event.status!.isNotEmpty) {
          if (mounted && _liveStatus != event.status) {
            setState(() => _liveStatus = event.status);
          }
        }
      },
    );

    return serverAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('サーバー詳細')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('サーバー詳細')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 48,
                  color: AppColors.error,
                ),
                const SizedBox(height: 12),
                Text(
                  'サーバー情報の取得に失敗しました',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  err.toString(),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _refreshAll,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('再読み込み'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (server) {
        final effectiveStatus =
            (_liveStatus != null && _liveStatus != server.status)
                ? (_liveStatus == 'starting' || _liveStatus == 'stopping'
                    ? _liveStatus!
                    : server.status)
                : server.status;
        final statusColor = AppColors.statusColor(effectiveStatus);
        final statusLabel = AppColors.statusLabel(effectiveStatus);

        return DefaultTabController(
          length: 5,
          child: Scaffold(
            appBar: AppBar(
              titleSpacing: 4,
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      server.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusPill(label: statusLabel, color: statusColor),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: '更新',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: _refreshAll,
                ),
              ],
              bottom: const TabBar(
                labelPadding: EdgeInsets.symmetric(horizontal: 2),
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
                tabs: [
                  Tab(text: '概要'),
                  Tab(text: 'コンソール'),
                  Tab(text: '内部管理'),
                  Tab(text: '設定'),
                  Tab(text: 'バックアップ'),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _OverviewTab(
                  server: server,
                  onActionDone: () {
                    if (mounted) {
                      setState(() => _liveStatus = null);
                    }
                  },
                ),
                _ConsoleTab(serverId: server.id),
                ServerInternalTab(server: server),
                _ConfigTab(server: server),
                _BackupsTab(serverId: server.id),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 1: Overview (概要)
// ---------------------------------------------------------------------------

class _OverviewTab extends ConsumerStatefulWidget {
  const _OverviewTab({
    required this.server,
    required this.onActionDone,
  });

  final GameServer server;
  final VoidCallback onActionDone;

  @override
  ConsumerState<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends ConsumerState<_OverviewTab> {
  static const int _maxPoints = 40;

  bool _powerBusy = false;
  bool _playerActionBusy = false;
  String? _lastServerId;
  List<MetricsPoint> _liveHistory = const [];
  List<OnlinePlayer>? _livePlayers;

  @override
  void initState() {
    super.initState();
    _lastServerId = widget.server.id;
  }

  @override
  void didUpdateWidget(covariant _OverviewTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) {
      _lastServerId = widget.server.id;
      _liveHistory = const [];
      _livePlayers = null;
    }
  }

  Future<void> _runPowerAction(String label, Future<void> Function() action) async {
    if (_powerBusy) return;
    setState(() => _powerBusy = true);
    try {
      await action();
      widget.onActionDone();
      ref.invalidate(serverMetricsProvider(widget.server.id));
      ref.invalidate(serverLogsProvider(widget.server.id));
      if (mounted) {
        _showSnackBar(context, '$labelが完了しました');
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(context, '$labelに失敗しました: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _powerBusy = false);
      }
    }
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('サーバーを削除'),
        content: Text(
          '「${widget.server.name}」を削除しますか？\nこの操作は取り消せません。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _powerBusy = true);
    try {
      await ref.read(serverDetailProvider(widget.server.id).notifier).delete();
      if (!mounted) return;
      _showSnackBar(context, 'サーバーを削除しました');
      await Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) {
        setState(() => _powerBusy = false);
        _showSnackBar(context, '削除に失敗しました: $e', isError: true);
      }
    }
  }

  Future<void> _dispatchPlayerCommand(String command, String feedback) async {
    if (_playerActionBusy) return;
    setState(() => _playerActionBusy = true);
    try {
      final result = await ref
          .read(serverDetailProvider(widget.server.id).notifier)
          .sendCommand(command);
      ref.invalidate(serverMetricsProvider(widget.server.id));
      ref.invalidate(serverLogsProvider(widget.server.id));
      if (mounted) {
        _showSnackBar(
          context,
          result.output.isNotEmpty ? result.output : feedback,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          context,
          'コマンド実行に失敗しました: ${describeCommandFailure(e)}',
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _playerActionBusy = false);
      }
    }
  }

  Future<void> _confirmKick(OnlinePlayer player) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('プレイヤーをキック'),
        content: Text('「${player.name}」をサーバーからキックしますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('キック'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _dispatchPlayerCommand(
      'kick ${player.name}',
      '${player.name} をキックしました',
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final metricsAsync = ref.watch(serverMetricsProvider(server.id));

    ref.listen<AsyncValue<ConsoleStreamEvent>>(
      serverConsoleStreamProvider(server.id),
      (_, next) {
        final event = next.value;
        if (event == null || !mounted) return;
        if (event.type == 'metrics' && event.data != null) {
          setState(() {
            final baseHistory = _liveHistory.isNotEmpty
                ? _liveHistory
                : (metricsAsync.value?.history ?? const <MetricsPoint>[]);
            final updated = [...baseHistory, event.data!];
            if (updated.length > _maxPoints) {
              updated.removeRange(0, updated.length - _maxPoints);
            }
            _liveHistory = updated;
            if (event.players != null) {
              _livePlayers = event.players;
            }
          });
        }
      },
    );

    final snapshot = metricsAsync.value;
    final history = _liveHistory.isNotEmpty
        ? _liveHistory
        : (snapshot?.history ?? const <MetricsPoint>[]);
    final players = _livePlayers ?? (snapshot?.players ?? const <OnlinePlayer>[]);
    final currentPoint = history.isNotEmpty ? history.last : snapshot?.current;

    final cpuValues = history.map((p) => p.cpuPercent).toList();
    final memValues = history.map((p) => p.memoryUsedMb.toDouble()).toList();
    final currentTps = currentPoint?.tps ?? (server.isRunning ? 20.0 : 0.0);
    final endpoint = _formatEndpoint(server.connectAddress, server.port);
    final statusColor = AppColors.statusColor(server.status);
    final notifier = ref.read(serverDetailProvider(server.id).notifier);

    return RefreshIndicator(
      onRefresh: () async {
        await notifier.refresh();
        if (_lastServerId == server.id) {
          setState(() {
            _liveHistory = const [];
            _livePlayers = null;
          });
        }
        ref.invalidate(serverMetricsProvider(server.id));
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          // 1. Status hero banner
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  statusColor.withValues(alpha: 0.22),
                  AppColors.surface,
                ],
              ),
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: statusColor.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: statusColor.withValues(alpha: 0.6),
                            blurRadius: 8,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        AppColors.statusLabel(server.status),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _runtimeIcon(server.serverRuntimeType),
                            size: 13,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _runtimeLabel(server.serverRuntimeType),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  server.templateName.isNotEmpty
                      ? server.templateName
                      : server.templateId,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (server.dockerImage.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${server.dockerImage}:${server.dockerTag}',
                    style: AppTheme.consoleStyleWithColor(
                      AppColors.textSecondary,
                      fontSize: 11.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    _MetaHint(
                      icon: Icons.schedule_rounded,
                      text: '最終アクティビティ: ${_relativeTime(server.lastActivityAt)}',
                    ),
                    _MetaHint(
                      icon: Icons.memory_rounded,
                      text: '${server.memoryLimitMb} MB / ${server.cpuLimitCores.toStringAsFixed(server.cpuLimitCores == server.cpuLimitCores.roundToDouble() ? 0 : 1)} コア',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2. Power controls row
          Row(
            children: [
              Expanded(
                child: _PowerActionButton(
                  icon: Icons.play_arrow_rounded,
                  label: '起動',
                  color: AppColors.running,
                  enabled:
                      !_powerBusy && !server.isRunning && !server.isTransitioning,
                  onTap: () => _runPowerAction('起動', notifier.start),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PowerActionButton(
                  icon: Icons.stop_rounded,
                  label: '停止',
                  color: AppColors.starting,
                  enabled:
                      !_powerBusy && !server.isStopped && !server.isTransitioning,
                  onTap: () => _runPowerAction('停止', notifier.stop),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PowerActionButton(
                  icon: Icons.restart_alt_rounded,
                  label: '再起動',
                  color: AppColors.primary,
                  enabled:
                      !_powerBusy && !server.isStopped && !server.isTransitioning,
                  onTap: () => _runPowerAction('再起動', notifier.restart),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PowerActionButton(
                  icon: Icons.delete_outline_rounded,
                  label: '削除',
                  color: AppColors.error,
                  enabled: !_powerBusy,
                  onTap: _confirmDelete,
                ),
              ),
            ],
          ),
          if (_powerBusy) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 2),
          ],
          const SizedBox(height: 14),

          // 3. LAN Room notice card
          if (server.isLanRoom) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(
                  color: AppColors.accent.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.wifi_tethering_rounded,
                        color: AppColors.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'LANルームモード',
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '同じWi-Fiネットワーク上の端末からWebSocket URLまたはQRコードで直接参加できます。端末内ローカルホストを使う場合はLANルーム画面を開いてください。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const LanRoomScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.meeting_room_rounded, size: 18),
                      label: const Text('LANルーム画面を開く'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // 4. Connection info card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.lan_rounded,
                      size: 16,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '接続情報',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        server.protocol.toUpperCase(),
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    endpoint,
                    style: AppTheme.consoleStyleWithColor(
                      AppColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: endpoint));
                          if (!context.mounted) return;
                          _showSnackBar(context, '接続アドレスをコピーしました');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('コピー'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          showQrShareDialog(
                            context,
                            title: server.name,
                            connectAddress: endpoint,
                            protocol: server.protocol,
                            subtitle: server.templateName,
                          );
                        },
                        icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                        label: const Text('QRコード共有'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 5. Live Metrics section
          Row(
            children: [
              const Icon(
                Icons.insights_rounded,
                size: 16,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'リアルタイムメトリクス',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatChip(
                icon: Icons.speed_rounded,
                label: 'TPS',
                value: currentTps.toStringAsFixed(1),
                color: _tpsColor(currentTps, server.isRunning),
              ),
              _StatChip(
                icon: Icons.people_rounded,
                label: 'プレイヤー',
                value: '${players.length} / ${server.maxPlayers}',
                color: AppColors.primary,
              ),
              _StatChip(
                icon: Icons.storage_rounded,
                label: 'メモリ',
                value:
                    '${currentPoint?.memoryUsedMb ?? server.memoryUsedMb} MB',
                color: AppColors.accent,
              ),
            ],
          ),
          const SizedBox(height: 10),
          MetricsChart(
            title: 'CPU使用率',
            values: cpuValues,
            unit: '%',
            color: AppColors.primary,
            maxValue: 100,
            fractionDigits: 1,
            icon: Icons.developer_board_rounded,
            subtitle:
                '割当 ${server.cpuLimitCores.toStringAsFixed(server.cpuLimitCores == server.cpuLimitCores.roundToDouble() ? 0 : 1)} コア',
            emptyLabel: server.isRunning ? 'データ収集中…' : 'サーバー停止中',
          ),
          const SizedBox(height: 10),
          MetricsChart(
            title: 'メモリ使用量',
            values: memValues,
            unit: 'MB',
            color: AppColors.accent,
            maxValue: server.memoryLimitMb.toDouble(),
            fractionDigits: 0,
            icon: Icons.memory_rounded,
            subtitle: '上限 ${server.memoryLimitMb} MB',
            emptyLabel: server.isRunning ? 'データ収集中…' : 'サーバー停止中',
          ),
          const SizedBox(height: 16),

          // 6. Online Players list
          Row(
            children: [
              const Icon(
                Icons.group_rounded,
                size: 16,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'オンラインプレイヤー (${players.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (players.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.person_off_outlined,
                    size: 28,
                    color: AppColors.textMuted,
                  ),
                  SizedBox(height: 6),
                  Text(
                    '現在オンラインのプレイヤーはいません',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                  ),
                ],
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < players.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _PlayerRow(
                      player: players[i],
                      busy: _playerActionBusy,
                      onToggleOp: () {
                        final p = players[i];
                        final cmd = p.isOp ? 'deop ${p.name}' : 'op ${p.name}';
                        _dispatchPlayerCommand(
                          cmd,
                          p.isOp
                              ? '${p.name} のOP権限を解除しました'
                              : '${p.name} にOP権限を付与しました',
                        );
                      },
                      onKick: () => _confirmKick(players[i]),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Color _tpsColor(double tps, bool isRunning) {
    if (!isRunning) return AppColors.textMuted;
    if (tps >= 18.0) return AppColors.running;
    if (tps >= 14.0) return AppColors.starting;
    return AppColors.error;
  }
}

class _MetaHint extends StatelessWidget {
  const _MetaHint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: AppColors.textSecondary),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5),
        ),
      ],
    );
  }
}

class _PowerActionButton extends StatelessWidget {
  const _PowerActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = enabled ? color : AppColors.textMuted;
    return Material(
      color: enabled
          ? color.withValues(alpha: 0.14)
          : AppColors.surface.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: enabled
                  ? color.withValues(alpha: 0.45)
                  : AppColors.border.withValues(alpha: 0.6),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: effectiveColor, size: 22),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: effectiveColor,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({
    required this.player,
    required this.busy,
    required this.onToggleOp,
    required this.onKick,
  });

  final OnlinePlayer player;
  final bool busy;
  final VoidCallback onToggleOp;
  final VoidCallback onKick;

  Color get _pingColor {
    if (player.pingMs <= 50) return AppColors.running;
    if (player.pingMs <= 120) return AppColors.starting;
    return AppColors.error;
  }

  @override
  Widget build(BuildContext context) {
    final initial = player.name.isNotEmpty ? player.name[0].toUpperCase() : '?';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: player.isOp
                ? AppColors.starting.withValues(alpha: 0.2)
                : AppColors.primary.withValues(alpha: 0.16),
            child: Text(
              initial,
              style: TextStyle(
                color: player.isOp ? AppColors.starting : AppColors.primary,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        player.name,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (player.isOp) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.starting.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text(
                          'OP',
                          style: TextStyle(
                            color: AppColors.starting,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${player.pingMs} ms',
                  style: TextStyle(
                    color: _pingColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor:
                  player.isOp ? AppColors.textSecondary : AppColors.starting,
              backgroundColor: AppColors.surfaceHigh,
            ),
            onPressed: busy ? null : onToggleOp,
            child: Text(
              player.isOp ? 'Deop' : 'Op',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: AppColors.error,
              backgroundColor: AppColors.error.withValues(alpha: 0.12),
            ),
            onPressed: busy ? null : onKick,
            child: const Text(
              'Kick',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 2: Console (コンソール)
// ---------------------------------------------------------------------------

class _ConsoleTab extends ConsumerStatefulWidget {
  const _ConsoleTab({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_ConsoleTab> createState() => _ConsoleTabState();
}

class _ConsoleTabState extends ConsumerState<_ConsoleTab> {
  static const int _maxLogs = 500;
  static const List<String> _quickCommands = [
    'list',
    'help',
    'save-all',
    'say Hello!',
  ];

  final TextEditingController _cmdController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<ConsoleLogEntry> _entries = [];
  final Set<String> _seenIds = {};
  final List<String> _history = [];

  int _historyIndex = -1;
  bool _autoScroll = true;
  bool _sending = false;
  bool _hydrated = false;

  @override
  void dispose() {
    _cmdController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _mergeEntries(Iterable<ConsoleLogEntry> incoming) {
    var added = false;
    for (final entry in incoming) {
      if (_seenIds.add(entry.id)) {
        _entries.add(entry);
        added = true;
      }
    }
    if (added) {
      if (_entries.length > _maxLogs) {
        final removeCount = _entries.length - _maxLogs;
        for (var i = 0; i < removeCount; i++) {
          _seenIds.remove(_entries[i].id);
        }
        _entries.removeRange(0, removeCount);
      }
      _scheduleScrollToBottom();
    }
  }

  void _scheduleScrollToBottom() {
    if (!_autoScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendCommand([String? overrideCommand]) async {
    final raw = (overrideCommand ?? _cmdController.text).trim();
    if (raw.isEmpty || _sending) return;

    if (overrideCommand == null) {
      _cmdController.clear();
    }
    setState(() {
      _sending = true;
      if (_history.isEmpty || _history.last != raw) {
        _history.add(raw);
      }
      _historyIndex = _history.length;
    });

    try {
      await ref
          .read(serverDetailProvider(widget.serverId).notifier)
          .sendCommand(raw);
      final latestLogs = await ref
          .read(repositoryProvider)
          .getLogs(widget.serverId, tail: 50);
      if (mounted) {
        setState(() => _mergeEntries(latestLogs));
      }
      ref.invalidate(serverMetricsProvider(widget.serverId));
    } catch (e) {
      if (mounted) {
        // Keep the failure in the console (the command echo and the reason) and
        // give the typed command back so it can be retried.
        setState(() {
          _mergeEntries([commandFailureEntry(raw, e)]);
          if (overrideCommand == null && _cmdController.text.isEmpty) {
            _cmdController.value = TextEditingValue(
              text: raw,
              selection: TextSelection.collapsed(offset: raw.length),
            );
          }
        });
        _showSnackBar(
          context,
          'コマンド送信エラー: ${describeCommandFailure(e)}',
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  void _navigateHistory(int delta) {
    if (_history.isEmpty) return;
    final nextIndex = (_historyIndex + delta).clamp(0, _history.length);
    setState(() => _historyIndex = nextIndex);
    if (nextIndex == _history.length) {
      _cmdController.clear();
    } else {
      final value = _history[nextIndex];
      _cmdController.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  Future<void> _copyAllLogs() async {
    if (_entries.isEmpty) {
      _showSnackBar(context, 'コピーするログがありません');
      return;
    }
    final text = _entries
        .map((e) {
          final ts = DateFormat('HH:mm:ss').format(e.timestamp.toLocal());
          return '[$ts] [${_levelBadge(e.level)}] ${e.message}';
        })
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnackBar(context, '${_entries.length}件のログをコピーしました');
  }

  String _levelBadge(String level) {
    switch (level.toLowerCase()) {
      case 'warn':
      case 'warning':
        return 'WARN';
      case 'error':
        return 'ERROR';
      case 'cmd':
        return 'CMD';
      case 'system':
        return 'SYS';
      case 'info':
      default:
        return 'INFO';
    }
  }

  @override
  Widget build(BuildContext context) {
    final logsAsync = ref.watch(serverLogsProvider(widget.serverId));
    final streamAsync = ref.watch(serverConsoleStreamProvider(widget.serverId));

    if (!_hydrated && logsAsync.hasValue) {
      _hydrated = true;
      _mergeEntries(logsAsync.value!);
    }

    ref.listen<AsyncValue<List<ConsoleLogEntry>>>(
      serverLogsProvider(widget.serverId),
      (_, next) {
        final data = next.value;
        if (data != null && mounted) {
          setState(() {
            _hydrated = true;
            _mergeEntries(data);
          });
        }
      },
    );

    ref.listen<AsyncValue<ConsoleStreamEvent>>(
      serverConsoleStreamProvider(widget.serverId),
      (_, next) {
        final event = next.value;
        if (event != null && event.type == 'log' && event.entry != null) {
          if (mounted) {
            setState(() => _mergeEntries([event.entry!]));
          }
        }
      },
    );

    final isLive = streamAsync.hasValue || !streamAsync.hasError;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        children: [
          // Toolbar
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (isLive ? AppColors.running : AppColors.starting)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: (isLive ? AppColors.running : AppColors.starting)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: isLive ? AppColors.running : AppColors.starting,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      isLive ? 'LIVE' : '接続中',
                      style: TextStyle(
                        color: isLive ? AppColors.running : AppColors.starting,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: _autoScroll ? '自動スクロール: ON' : '自動スクロール: OFF',
                onPressed: () {
                  setState(() => _autoScroll = !_autoScroll);
                  if (_autoScroll) _scheduleScrollToBottom();
                },
                icon: Icon(
                  _autoScroll
                      ? Icons.vertical_align_bottom_rounded
                      : Icons.pause_circle_outline_rounded,
                  size: 20,
                  color:
                      _autoScroll ? AppColors.primary : AppColors.textSecondary,
                ),
                visualDensity: VisualDensity.compact,
              ),
              TextButton.icon(
                onPressed: _copyAllLogs,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.copy_all_rounded, size: 17),
                label: const Text('コピー', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Terminal log view
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFF070B14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: logsAsync.isLoading && _entries.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                      ? const Center(
                          child: Text(
                            'ログはまだありません',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(12),
                          itemCount: _entries.length,
                          itemBuilder: (context, index) {
                            final entry = _entries[index];
                            final color = AppColors.logLevelColor(entry.level);
                            final ts = DateFormat('HH:mm:ss')
                                .format(entry.timestamp.toLocal());
                            final badge = _levelBadge(entry.level);

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2.5),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ts,
                                    style: AppTheme.consoleStyleWithColor(
                                      AppColors.textMuted,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 44,
                                    alignment: Alignment.center,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      badge,
                                      style: AppTheme.consoleStyleWithColor(
                                        color,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      entry.message,
                                      style: AppTheme.consoleStyleWithColor(
                                        color,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
          const SizedBox(height: 8),

          // Quick command chips
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _quickCommands.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final cmd = _quickCommands[index];
                return ActionChip(
                  label: Text(
                    cmd,
                    style: AppTheme.consoleStyleWithColor(
                      AppColors.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _sending ? null : () => _sendCommand(cmd),
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          // Command input bar
          Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 22,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '前のコマンド',
                      icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 18),
                      onPressed: _history.isEmpty
                          ? null
                          : () => _navigateHistory(-1),
                    ),
                  ),
                  SizedBox(
                    width: 28,
                    height: 22,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '次のコマンド',
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                      ),
                      onPressed: _history.isEmpty
                          ? null
                          : () => _navigateHistory(1),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: _cmdController,
                  enabled: !_sending,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.textPrimary,
                    fontSize: 13,
                  ),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendCommand(),
                  decoration: InputDecoration(
                    prefixText: '> ',
                    prefixStyle: AppTheme.consoleStyleWithColor(
                      AppColors.primary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                    hintText: 'コマンドを入力 (例: list, help)',
                    hintStyle: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12.5,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                width: 44,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _sending ? null : () => _sendCommand(),
                  child: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.bg,
                          ),
                        )
                      : const Icon(Icons.send_rounded, size: 19),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 3: Config (設定)
// ---------------------------------------------------------------------------

class _KvItem {
  _KvItem(this.key, String initialValue)
      : controller = TextEditingController(text: initialValue);

  final String key;
  final TextEditingController controller;

  void dispose() => controller.dispose();
}

class _ConfigTab extends ConsumerStatefulWidget {
  const _ConfigTab({required this.server});

  final GameServer server;

  @override
  ConsumerState<_ConfigTab> createState() => _ConfigTabState();
}

class _ConfigTabState extends ConsumerState<_ConfigTab> {
  final List<_KvItem> _properties = [];
  final List<_KvItem> _envVars = [];
  final List<String> _volumeMounts = [];
  final List<String> _whitelist = [];

  final TextEditingController _startupCmdController = TextEditingController();
  final TextEditingController _whitelistInputController = TextEditingController();
  final TextEditingController _volumeInputController = TextEditingController();

  bool _whitelistEnabled = false;
  AutoSleepConfig _autoSleep = const AutoSleepConfig();
  bool _dirty = false;
  bool _saving = false;
  String? _loadedServerId;

  @override
  void initState() {
    super.initState();
    _loadFromConfig(widget.server.id, widget.server.config);
  }

  @override
  void didUpdateWidget(covariant _ConfigTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id ||
        (!_dirty && oldWidget.server.config != widget.server.config)) {
      _loadFromConfig(widget.server.id, widget.server.config);
    }
  }

  void _disposeKvLists() {
    for (final item in _properties) {
      item.dispose();
    }
    _properties.clear();
    for (final item in _envVars) {
      item.dispose();
    }
    _envVars.clear();
  }

  void _loadFromConfig(String serverId, ServerConfig config) {
    _disposeKvLists();
    _loadedServerId = serverId;
    for (final entry in config.properties.entries) {
      _properties.add(_KvItem(entry.key, entry.value));
    }
    for (final entry in config.envVars.entries) {
      _envVars.add(_KvItem(entry.key, entry.value));
    }
    _volumeMounts
      ..clear()
      ..addAll(config.volumeMounts);
    _startupCmdController.text = config.startupCommand;
    _whitelistEnabled = config.whitelistEnabled;
    _whitelist
      ..clear()
      ..addAll(config.whitelist);
    _autoSleep = config.autoSleep;
    _dirty = false;
  }

  @override
  void dispose() {
    _disposeKvLists();
    _startupCmdController.dispose();
    _whitelistInputController.dispose();
    _volumeInputController.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty) {
      setState(() => _dirty = true);
    }
  }

  Future<void> _showAddKvDialog({
    required String title,
    required String keyHint,
    required String valueHint,
    required List<_KvItem> targetList,
  }) async {
    final result = await showDialog<({String key, String value})>(
      context: context,
      builder: (_) => _AddKvDialog(
        title: title,
        keyHint: keyHint,
        valueHint: valueHint,
      ),
    );

    if (result == null || result.key.isEmpty || !mounted) return;
    setState(() {
      final existingIdx =
          targetList.indexWhere((item) => item.key == result.key);
      if (existingIdx >= 0) {
        targetList[existingIdx].controller.text = result.value;
      } else {
        targetList.add(_KvItem(result.key, result.value));
      }
      _dirty = true;
    });
  }

  void _addWhitelistPlayer() {
    final name = _whitelistInputController.text.trim();
    if (name.isEmpty) return;
    if (_whitelist.contains(name)) {
      _showSnackBar(context, '$name は既に追加されています');
      return;
    }
    setState(() {
      _whitelist.add(name);
      _whitelistInputController.clear();
      _dirty = true;
    });
  }

  void _addVolumeMount() {
    final mount = _volumeInputController.text.trim();
    if (mount.isEmpty) return;
    setState(() {
      _volumeMounts.add(mount);
      _volumeInputController.clear();
      _dirty = true;
    });
  }

  Future<void> _saveConfig() async {
    if (_saving) return;
    setState(() => _saving = true);

    final propsMap = <String, String>{};
    for (final item in _properties) {
      propsMap[item.key] = item.controller.text;
    }
    final envMap = <String, String>{};
    for (final item in _envVars) {
      envMap[item.key] = item.controller.text;
    }

    final nextConfig = ServerConfig(
      properties: propsMap,
      envVars: envMap,
      volumeMounts: List<String>.of(_volumeMounts),
      startupCommand: _startupCmdController.text.trim(),
      whitelistEnabled: _whitelistEnabled,
      whitelist: List<String>.of(_whitelist),
      autoSleep: _autoSleep,
    );

    try {
      await ref
          .read(serverDetailProvider(_loadedServerId ?? widget.server.id).notifier)
          .updateConfig(nextConfig);
      if (mounted) {
        setState(() => _dirty = false);
        _showSnackBar(context, '設定を保存しました');
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(context, '設定の保存に失敗しました: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              // 1. server.properties
              _SectionCard(
                icon: Icons.tune_rounded,
                title: 'server.properties',
                trailing: TextButton.icon(
                  onPressed: () => _showAddKvDialog(
                    title: 'プロパティを追加',
                    keyHint: '例: max-tick-time',
                    valueHint: '例: 60000',
                    targetList: _properties,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('追加', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                child: _properties.isEmpty
                    ? const Text(
                        'プロパティは設定されていません',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12.5,
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < _properties.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _KvEditorRow(
                              item: _properties[i],
                              onChanged: (_) => _markDirty(),
                              onDelete: () {
                                setState(() {
                                  _properties[i].dispose();
                                  _properties.removeAt(i);
                                  _dirty = true;
                                });
                              },
                            ),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: 14),

              // 2. Environment Variables
              _SectionCard(
                icon: Icons.data_object_rounded,
                title: '環境変数 (envVars)',
                trailing: TextButton.icon(
                  onPressed: () => _showAddKvDialog(
                    title: '環境変数を追加',
                    keyHint: '例: MEMORY',
                    valueHint: '例: 4G',
                    targetList: _envVars,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('追加', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                child: _envVars.isEmpty
                    ? const Text(
                        '環境変数は設定されていません',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12.5,
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < _envVars.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            _KvEditorRow(
                              item: _envVars[i],
                              onChanged: (_) => _markDirty(),
                              onDelete: () {
                                setState(() {
                                  _envVars[i].dispose();
                                  _envVars.removeAt(i);
                                  _dirty = true;
                                });
                              },
                            ),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: 14),

              // 3. Volume Mounts & Startup Command (collapsible)
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                  side: const BorderSide(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Theme(
                  data: Theme.of(context).copyWith(
                    dividerColor: Colors.transparent,
                  ),
                  child: ExpansionTile(
                    leading: const Icon(
                      Icons.folder_copy_outlined,
                      size: 18,
                      color: AppColors.accent,
                    ),
                    title: const Text(
                      'ボリューム & 起動コマンド',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'マウント ${_volumeMounts.length}件',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '起動コマンド',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _startupCmdController,
                        style: AppTheme.consoleStyleWithColor(
                          AppColors.textPrimary,
                          fontSize: 12,
                        ),
                        maxLines: 2,
                        onChanged: (_) => _markDirty(),
                        decoration: const InputDecoration(
                          hintText: '例: java -Xmx4G -jar server.jar nogui',
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'ボリュームマウント',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (var i = 0; i < _volumeMounts.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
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
                                    _volumeMounts[i],
                                    style: AppTheme.consoleStyleWithColor(
                                      AppColors.textPrimary,
                                      fontSize: 11.5,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: AppColors.textSecondary,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    setState(() {
                                      _volumeMounts.removeAt(i);
                                      _dirty = true;
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _volumeInputController,
                              style: AppTheme.consoleStyleWithColor(
                                AppColors.textPrimary,
                                fontSize: 12,
                              ),
                              onSubmitted: (_) => _addVolumeMount(),
                              decoration: const InputDecoration(
                                hintText: '/host/path:/container/path',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: _addVolumeMount,
                            child: const Text('追加'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // 4. Whitelist management
              _SectionCard(
                icon: Icons.verified_user_outlined,
                title: 'ホワイトリスト管理',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'ホワイトリストを有効にする',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      subtitle: const Text(
                        '登録されたプレイヤーのみ接続を許可',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      value: _whitelistEnabled,
                      onChanged: (value) {
                        setState(() {
                          _whitelistEnabled = value;
                          _dirty = true;
                        });
                      },
                    ),
                    const Divider(height: 16),
                    if (_whitelist.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text(
                          '登録プレイヤーなし',
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12.5,
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final player in _whitelist)
                              Chip(
                                avatar: const Icon(
                                  Icons.person_rounded,
                                  size: 14,
                                  color: AppColors.primary,
                                ),
                                label: Text(player),
                                deleteIcon: const Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                ),
                                onDeleted: () {
                                  setState(() {
                                    _whitelist.remove(player);
                                    _dirty = true;
                                  });
                                },
                              ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _whitelistInputController,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _addWhitelistPlayer(),
                            decoration: const InputDecoration(
                              hintText: 'プレイヤー名を入力',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: _addWhitelistPlayer,
                          child: const Text('追加'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // 5. Auto-Sleep (cost saving) settings
              _SectionCard(
                icon: Icons.bedtime_outlined,
                title: '自動スリープ（省コスト）設定',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '自動スリープを有効にする',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      subtitle: const Text(
                        'プレイヤー不在時に自動でスリープ状態へ移行',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      value: _autoSleep.enabled,
                      onChanged: (value) {
                        setState(() {
                          _autoSleep = _autoSleep.copyWith(enabled: value);
                          _dirty = true;
                        });
                      },
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Text(
                          'アイドル待機時間',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_autoSleep.idleMinutes} 分',
                          style: const TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      min: 5,
                      max: 120,
                      divisions: 23,
                      value: _autoSleep.idleMinutes.clamp(5, 120).toDouble(),
                      label: '${_autoSleep.idleMinutes}分',
                      onChanged: _autoSleep.enabled
                          ? (value) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  idleMinutes: value.round(),
                                );
                                _dirty = true;
                              });
                            }
                          : null,
                    ),
                    const Divider(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '時間帯スケジュールを有効にする',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      subtitle: const Text(
                        '指定した深夜時間帯に自動でスリープ',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      value: _autoSleep.scheduleEnabled,
                      onChanged: _autoSleep.enabled
                          ? (value) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  scheduleEnabled: value,
                                );
                                _dirty = true;
                              });
                            }
                          : null,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _HourDropdown(
                            label: 'スリープ開始',
                            value: _autoSleep.sleepStartHour.clamp(0, 23),
                            enabled: _autoSleep.enabled &&
                                _autoSleep.scheduleEnabled,
                            onChanged: (hour) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  sleepStartHour: hour,
                                );
                                _dirty = true;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _HourDropdown(
                            label: '復帰（終了）',
                            value: _autoSleep.sleepEndHour.clamp(0, 23),
                            enabled: _autoSleep.enabled &&
                                _autoSleep.scheduleEnabled,
                            onChanged: (hour) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  sleepEndHour: hour,
                                );
                                _dirty = true;
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Sticky bottom save bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                if (_dirty) ...[
                  OutlinedButton(
                    onPressed: _saving
                        ? null
                        : () {
                            setState(() {
                              _loadFromConfig(
                                widget.server.id,
                                widget.server.config,
                              );
                            });
                          },
                    child: const Text('破棄'),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _saveConfig,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.bg,
                            ),
                          )
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(_saving ? '保存中…' : '設定を保存'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

class _KvEditorRow extends StatelessWidget {
  const _KvEditorRow({
    required this.item,
    required this.onChanged,
    required this.onDelete,
  });

  final _KvItem item;
  final ValueChanged<String> onChanged;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: TextField(
            controller: item.controller,
            onChanged: onChanged,
            style: AppTheme.consoleStyleWithColor(
              AppColors.textPrimary,
              fontSize: 12.5,
            ),
            decoration: InputDecoration(
              labelText: item.key,
              labelStyle: AppTheme.consoleStyleWithColor(
                AppColors.primary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: '${item.key} を削除',
          icon: const Icon(
            Icons.delete_outline_rounded,
            size: 19,
            color: AppColors.textSecondary,
          ),
          visualDensity: VisualDensity.compact,
          onPressed: onDelete,
        ),
      ],
    );
  }
}

class _HourDropdown extends StatelessWidget {
  const _HourDropdown({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        enabled: enabled,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isExpanded: true,
          dropdownColor: AppColors.surfaceHigh,
          onChanged: enabled
              ? (next) {
                  if (next != null) onChanged(next);
                }
              : null,
          items: [
            for (var h = 0; h < 24; h++)
              DropdownMenuItem<int>(
                value: h,
                child: Text(
                  '${h.toString().padLeft(2, '0')}:00',
                  style: const TextStyle(fontSize: 13.5),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 4: Backups (バックアップ)
// ---------------------------------------------------------------------------

class _BackupsTab extends ConsumerStatefulWidget {
  const _BackupsTab({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_BackupsTab> createState() => _BackupsTabState();
}

class _BackupsTabState extends ConsumerState<_BackupsTab> {
  bool _busy = false;

  Future<void> _showCreateBackupDialog() async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) => const _CreateBackupDialog(),
    );

    if (label == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final created = await ref
          .read(serverBackupsProvider(widget.serverId).notifier)
          .createBackup(label: label.isEmpty ? null : label);
      if (mounted) {
        _showSnackBar(context, 'バックアップ「${created.label}」を作成しました');
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(context, 'バックアップ作成に失敗しました: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmRestore(BackupRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('バックアップを復元'),
        content: Text(
          '「${record.label}」(${record.formattedSize}) を復元しますか？\n現在のデータは上書きされる場合があります。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('復元する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await ref
          .read(serverBackupsProvider(widget.serverId).notifier)
          .restoreBackup(record.id);
      ref.invalidate(serverDetailProvider(widget.serverId));
      if (mounted) {
        _showSnackBar(
          context,
          result.message.isNotEmpty ? result.message : 'バックアップを復元しました',
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(context, '復元に失敗しました: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmDeleteBackup(BackupRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('バックアップを削除'),
        content: Text('「${record.label}」を削除しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref
          .read(serverBackupsProvider(widget.serverId).notifier)
          .deleteBackup(record.id);
      if (mounted) {
        _showSnackBar(context, 'バックアップを削除しました');
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(context, '削除に失敗しました: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final backupsAsync = ref.watch(serverBackupsProvider(widget.serverId));
    final dateFmt = DateFormat('yyyy/MM/dd HH:mm');

    return RefreshIndicator(
      onRefresh: () =>
          ref.read(serverBackupsProvider(widget.serverId).notifier).refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.backup_rounded,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'ワールドバックアップ',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (backupsAsync.hasValue)
                      Text(
                        '${backupsAsync.value!.length} 件',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _showCreateBackupDialog,
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.bg,
                            ),
                          )
                        : const Icon(Icons.add_circle_outline_rounded, size: 18),
                    label: const Text('今すぐバックアップ作成'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          backupsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (err, _) => Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                'バックアップ一覧の取得に失敗しました: $err',
                style: const TextStyle(color: AppColors.error, fontSize: 13),
              ),
            ),
            data: (backups) {
              if (backups.isEmpty) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 32,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Column(
                    children: [
                      Icon(
                        Icons.archive_outlined,
                        size: 36,
                        color: AppColors.textMuted,
                      ),
                      SizedBox(height: 8),
                      Text(
                        'バックアップはまだありません',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < backups.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _BackupCard(
                      record: backups[i],
                      formattedDate: dateFmt.format(
                        backups[i].createdAt.toLocal(),
                      ),
                      busy: _busy,
                      onRestore: () => _confirmRestore(backups[i]),
                      onDelete: () => _confirmDeleteBackup(backups[i]),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _BackupCard extends StatelessWidget {
  const _BackupCard({
    required this.record,
    required this.formattedDate,
    required this.busy,
    required this.onRestore,
    required this.onDelete,
  });

  final BackupRecord record;
  final String formattedDate;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.archive_rounded,
                  size: 18,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.label,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formattedDate,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  record.formattedSize,
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (record.filePath.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              record.filePath,
              style: AppTheme.consoleStyleWithColor(
                AppColors.textMuted,
                fontSize: 10.5,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : onRestore,
                  icon: const Icon(Icons.restore_rounded, size: 17),
                  label: const Text('復元'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: BorderSide(
                      color: AppColors.error.withValues(alpha: 0.45),
                    ),
                  ),
                  onPressed: busy ? null : onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 17),
                  label: const Text('削除'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddKvDialog extends StatefulWidget {
  const _AddKvDialog({
    required this.title,
    required this.keyHint,
    required this.valueHint,
  });

  final String title;
  final String keyHint;
  final String valueHint;

  @override
  State<_AddKvDialog> createState() => _AddKvDialogState();
}

class _AddKvDialogState extends State<_AddKvDialog> {
  final TextEditingController _keyController = TextEditingController();
  final TextEditingController _valueController = TextEditingController();

  @override
  void dispose() {
    _keyController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop((
      key: _keyController.text.trim(),
      value: _valueController.text,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _keyController,
            decoration: InputDecoration(
              labelText: 'キー',
              hintText: widget.keyHint,
            ),
            autofocus: true,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _valueController,
            decoration: InputDecoration(
              labelText: '値',
              hintText: widget.valueHint,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('追加'),
        ),
      ],
    );
  }
}

class _CreateBackupDialog extends StatefulWidget {
  const _CreateBackupDialog();

  @override
  State<_CreateBackupDialog> createState() => _CreateBackupDialogState();
}

class _CreateBackupDialogState extends State<_CreateBackupDialog> {
  final TextEditingController _controller = TextEditingController(
    text: '手動バックアップ',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('バックアップを作成'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(
          labelText: 'ラベル',
          hintText: '例: アプデ前バックアップ',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('作成'),
        ),
      ],
    );
  }
}

