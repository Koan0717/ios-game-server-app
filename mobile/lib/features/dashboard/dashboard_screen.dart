import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/game_server_repository.dart';
import '../../core/theme/app_theme.dart';
import '../server_detail/server_detail_screen.dart';
import '../wizard/create_server_wizard_screen.dart';
import 'widgets/game_ui_helpers.dart';

enum _ServerFilter {
  all('すべて'),
  running('稼働中'),
  sleeping('スリープ'),
  stopped('停止中'),
  minecraft('Minecraft'),
  custom('カスタム');

  const _ServerFilter(this.label);
  final String label;

  bool matches(GameServer server) {
    switch (this) {
      case _ServerFilter.all:
        return true;
      case _ServerFilter.running:
        return server.isRunning || server.status == 'starting';
      case _ServerFilter.sleeping:
        return server.isSleeping;
      case _ServerFilter.stopped:
        return server.isStopped || server.status == 'error';
      case _ServerFilter.minecraft:
        return server.templateId.startsWith('minecraft');
      case _ServerFilter.custom:
        return server.category == 'custom' ||
            server.templateId == 'custom-docker';
    }
  }
}

/// Primary dashboard showing KPI summary, filters, and managed game server cards.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key, this.onOpenHostsTab});

  final VoidCallback? onOpenHostsTab;

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  _ServerFilter _activeFilter = _ServerFilter.all;
  final Set<String> _busyServerIds = <String>{};

  Future<void> _runServerAction({
    required GameServer server,
    required String actionLabel,
    required Future<GameServer> Function() action,
  }) async {
    if (_busyServerIds.contains(server.id)) return;
    setState(() {
      _busyServerIds.add(server.id);
    });
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('「${server.name}」を$actionLabelしました')),
      );
    } catch (e) {
      if (!mounted) return;
      final message = e is ApiException ? e.message : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error.withValues(alpha: 0.92),
          content: Text('$actionLabelに失敗しました: $message'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyServerIds.remove(server.id);
        });
      }
    }
  }

  Future<void> _openHostPicker(List<HostNode> hosts, HostNode? activeHost) async {
    final mode = ref.read(appModeProvider);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.hub_rounded, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Text(
                      '接続ホストを選択',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    if (widget.onOpenHostsTab != null)
                      TextButton(
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          widget.onOpenHostsTab!();
                        },
                        child: const Text('ホスト管理'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (hosts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text(
                      '登録済みのホストがありません。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: hosts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final host = hosts[index];
                        final isSelected = host.id == activeHost?.id;
                        final statusColor = AppColors.statusColor(host.status);
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: isSelected
                                  ? AppColors.primary
                                  : AppColors.border,
                            ),
                          ),
                          tileColor: isSelected
                              ? AppColors.primary.withValues(alpha: 0.1)
                              : AppColors.surfaceHigh,
                          leading: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          title: Text(
                            host.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            host.baseUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: isSelected
                              ? const Icon(
                                  Icons.check_circle_rounded,
                                  color: AppColors.primary,
                                )
                              : Text(
                                  host.latencyMs > 0
                                      ? '${host.latencyMs}ms'
                                      : '',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                          onTap: () async {
                            await ref
                                .read(activeHostIdProvider.notifier)
                                .setActiveHostId(host.id);
                            if (mode == AppMode.remote &&
                                (host.baseUrl.startsWith('http://') ||
                                    host.baseUrl.startsWith('https://'))) {
                              await ref
                                  .read(activeBaseUrlProvider.notifier)
                                  .setBaseUrl(host.baseUrl);
                            }
                            if (sheetContext.mounted) {
                              Navigator.of(sheetContext).pop();
                            }
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openCreateWizard() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const CreateServerWizardScreen(),
      ),
    );
  }

  void _openServerDetail(GameServer server) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServerDetailScreen(serverId: server.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(appModeProvider);
    final hostsAsync = ref.watch(hostsProvider);
    final hosts = hostsAsync.value ?? const <HostNode>[];
    final activeHost = ref.watch(activeHostProvider);
    final serversAsync = ref.watch(serversProvider);

    final hostLookup = <String, HostNode>{
      for (final host in hosts) host.id: host,
    };

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.45),
                ),
              ),
              child: const Icon(
                Icons.dns_rounded,
                size: 17,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'GameForge',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            const SizedBox(width: 8),
            Flexible(
              child: _HostSelectorPill(
                hostName: activeHost?.name ?? 'ホスト未選択',
                status: activeHost?.status ?? 'unknown',
                onTap: () => _openHostPicker(hosts, activeHost),
              ),
            ),
            const SizedBox(width: 6),
            _ModeBadge(mode: mode),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            ref.read(serversProvider.notifier).refresh(),
            ref.read(hostsProvider.notifier).refresh(),
          ]);
        },
        child: serversAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => _ErrorStateView(
            error: error,
            onRetry: () => ref.read(serversProvider.notifier).refresh(),
          ),
          data: (servers) {
            final filtered = servers
                .where((s) => _activeFilter.matches(s))
                .toList();

            final runningCount = servers.where((s) => s.isRunning).length;
            final totalPlayers = servers.fold<int>(
              0,
              (sum, s) => sum + (s.isRunning ? s.onlinePlayers : 0),
            );
            final totalMemMb = servers.fold<int>(
              0,
              (sum, s) => sum + s.memoryLimitMb,
            );
            final totalCpuCores = servers.fold<double>(
              0,
              (sum, s) => sum + s.cpuLimitCores,
            );

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                _KpiSummarySection(
                  runningCount: runningCount,
                  totalServers: servers.length,
                  totalPlayers: totalPlayers,
                  totalMemoryMb: totalMemMb,
                  totalCpuCores: totalCpuCores,
                ),
                const SizedBox(height: 10),
                _ExternalStatusBar(
                  onTap: () =>
                      ref.read(selectedHomeTabProvider.notifier).select(1),
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _ServerFilter.values.map((filter) {
                      final selected = _activeFilter == filter;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          label: Text(filter.label),
                          selected: selected,
                          onSelected: (_) {
                            setState(() {
                              _activeFilter = filter;
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 14),
                if (servers.isEmpty)
                  _EmptyStateCard(
                    icon: Icons.dns_outlined,
                    title: 'サーバーがまだありません',
                    subtitle: '右下の「サーバー作成」からMinecraftやPalworldなどのサーバーを構築しましょう。',
                    buttonLabel: '最初のサーバーを作成',
                    onAction: _openCreateWizard,
                  )
                else if (filtered.isEmpty)
                  _EmptyStateCard(
                    icon: Icons.filter_alt_off_rounded,
                    title: '条件に一致するサーバーがありません',
                    subtitle: 'フィルタを「すべて」に戻すと登録済みの全サーバーを表示できます。',
                    buttonLabel: 'フィルタを解除',
                    onAction: () {
                      setState(() {
                        _activeFilter = _ServerFilter.all;
                      });
                    },
                  )
                else
                  ...filtered.map((server) {
                    final hostName = hostLookup[server.hostId]?.name;
                    final isBusy = _busyServerIds.contains(server.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _ServerCard(
                        server: server,
                        hostName: hostName,
                        isBusy: isBusy,
                        onTap: () => _openServerDetail(server),
                        onStart: () => _runServerAction(
                          server: server,
                          actionLabel: '起動',
                          action: () => ref
                              .read(serversProvider.notifier)
                              .startServer(server.id),
                        ),
                        onStop: () => _runServerAction(
                          server: server,
                          actionLabel: '停止',
                          action: () => ref
                              .read(serversProvider.notifier)
                              .stopServer(server.id),
                        ),
                        onRestart: () => _runServerAction(
                          server: server,
                          actionLabel: '再起動',
                          action: () => ref
                              .read(serversProvider.notifier)
                              .restartServer(server.id),
                        ),
                      ),
                    );
                  }),
              ],
            );
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'dashboard_create_server_fab',
        onPressed: _openCreateWizard,
        icon: const Icon(Icons.add_rounded),
        label: const Text('サーバー作成'),
      ),
    );
  }
}

class _HostSelectorPill extends StatelessWidget {
  const _HostSelectorPill({
    required this.hostName,
    required this.status,
    required this.onTap,
  });

  final String hostName;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dotColor = AppColors.statusColor(status);
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 138),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  hostName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 15,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeBadge extends StatelessWidget {
  const _ModeBadge({required this.mode});

  final AppMode mode;

  @override
  Widget build(BuildContext context) {
    final isDemo = mode == AppMode.demo;
    final color = isDemo ? AppColors.sleeping : AppColors.running;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        isDemo ? 'デモ' : 'ライブ',
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}

class _KpiSummarySection extends StatelessWidget {
  const _KpiSummarySection({
    required this.runningCount,
    required this.totalServers,
    required this.totalPlayers,
    required this.totalMemoryMb,
    required this.totalCpuCores,
  });

  final int runningCount;
  final int totalServers;
  final int totalPlayers;
  final int totalMemoryMb;
  final double totalCpuCores;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 560;
        final runningCard = _KpiCard(
          icon: Icons.power_settings_new_rounded,
          iconColor: AppColors.running,
          label: '稼働中サーバー',
          value: '$runningCount',
          subtext: '/ $totalServers 台',
        );
        final playersCard = _KpiCard(
          icon: Icons.groups_rounded,
          iconColor: AppColors.primary,
          label: '合計プレイヤー',
          value: '$totalPlayers',
          subtext: '人オンライン',
        );
        final resourcesCard = _KpiCard(
          icon: Icons.memory_rounded,
          iconColor: AppColors.accent,
          label: '割り当てリソース',
          value: formatMemoryMb(totalMemoryMb),
          subtext: '/ ${formatCpuCores(totalCpuCores)}',
        );

        if (isWide) {
          return Row(
            children: [
              Expanded(child: runningCard),
              const SizedBox(width: 10),
              Expanded(child: playersCard),
              const SizedBox(width: 10),
              Expanded(child: resourcesCard),
            ],
          );
        }

        return Column(
          children: [
            Row(
              children: [
                Expanded(child: runningCard),
                const SizedBox(width: 10),
                Expanded(child: playersCard),
              ],
            ),
            const SizedBox(height: 10),
            resourcesCard,
          ],
        );
      },
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.subtext,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String subtext;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 4,
                  children: [
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                        height: 1.15,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        subtext,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({
    required this.server,
    required this.hostName,
    required this.isBusy,
    required this.onTap,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
  });

  final GameServer server;
  final String? hostName;
  final bool isBusy;
  final VoidCallback onTap;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final endpoint = formatServerEndpoint(server);
    final cpuRatio = (server.cpuPercent / 100.0).clamp(0.0, 1.0);
    final memRatio = server.memoryPercent;
    final canStart =
        !isBusy &&
        !server.isRunning &&
        !server.isTransitioning;
    final canStop =
        !isBusy &&
        (server.isRunning || server.isSleeping);
    final canRestart = !isBusy && server.isRunning;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GameIconBadge(
                    iconKey: server.templateId,
                    category: server.category,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          server.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          hostName != null
                              ? '${server.templateName} • $hostName'
                              : server.templateName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusPill(status: server.status),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceHigh,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.link_rounded,
                          size: 13,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 195),
                          child: Text(
                            endpoint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.consoleStyleWithColor(
                              AppColors.textPrimary,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: server.isLanRoom
                          ? AppColors.sleeping.withValues(alpha: 0.16)
                          : AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      server.isLanRoom
                          ? 'LANルーム'
                          : server.protocol.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: server.isLanRoom
                            ? AppColors.sleeping
                            : AppColors.primary,
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.people_alt_rounded,
                        size: 14,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${server.onlinePlayers}/${server.maxPlayers}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _ResourceMiniBar(
                      label: 'CPU',
                      valueText: '${server.cpuPercent.toStringAsFixed(1)}%',
                      progress: cpuRatio,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _ResourceMiniBar(
                      label: 'RAM',
                      valueText:
                          '${formatMemoryMb(server.memoryUsedMb)} / ${formatMemoryMb(server.memoryLimitMb)}',
                      progress: memRatio,
                      color: AppColors.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (server.config.autoSleep.enabled)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.bedtime_outlined,
                          size: 14,
                          color: AppColors.sleeping,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '自動スリープ ${server.config.autoSleep.idleMinutes}分',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    )
                  else
                    const Text(
                      '常時稼働モード',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  const Spacer(),
                  if (isBusy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else ...[
                    IconButton(
                      tooltip: '起動',
                      visualDensity: VisualDensity.compact,
                      onPressed: canStart ? onStart : null,
                      icon: const Icon(Icons.play_arrow_rounded),
                      color: AppColors.running,
                    ),
                    IconButton(
                      tooltip: '停止',
                      visualDensity: VisualDensity.compact,
                      onPressed: canStop ? onStop : null,
                      icon: const Icon(Icons.stop_rounded),
                      color: AppColors.error,
                    ),
                    IconButton(
                      tooltip: '再起動',
                      visualDensity: VisualDensity.compact,
                      onPressed: canRestart ? onRestart : null,
                      icon: const Icon(Icons.restart_alt_rounded),
                      color: AppColors.starting,
                    ),
                  ],
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: AppColors.textMuted,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResourceMiniBar extends StatelessWidget {
  const _ResourceMiniBar({
    required this.label,
    required this.valueText,
    required this.progress,
    required this.color,
  });

  final String label;
  final String valueText;
  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                valueText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: AppColors.surfaceHigh,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.buttonLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String buttonLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          children: [
            Icon(icon, size: 42, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onAction,
              child: Text(buttonLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorStateView extends StatelessWidget {
  const _ErrorStateView({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 64),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 40,
                  color: AppColors.error,
                ),
                const SizedBox(height: 12),
                Text(
                  'サーバー一覧の取得に失敗しました',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  error.toString(),
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('再試行'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ExternalStatusBar extends ConsumerWidget {
  const _ExternalStatusBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extState = ref.watch(externalEndpointsProvider);
    final tunnel = ref.watch(externalTunnelProvider);
    final upnp = ref.watch(upnpPortMapperProvider);

    final onlineCount = extState.onlineCount +
        (tunnel.isConnected ? 1 : 0) +
        (upnp.isMapped ? 1 : 0);
    final offlineCount = extState.offlineCount;
    final hasAny = extState.endpoints.isNotEmpty ||
        extState.tailscaleIp != null ||
        tunnel.isConnected ||
        upnp.isMapped;

    final Color dotColor;
    final String summary;
    if (onlineCount > 0) {
      dotColor = AppColors.running;
      final parts = <String>[
        if (extState.onlineCount > 0) '外部${extState.onlineCount}件OK',
        if (tunnel.isConnected) 'リレー公開中',
        if (upnp.isMapped) 'UPnP開放中',
        if (extState.tailscaleIp != null) 'Tailscale接続中',
      ];
      summary = '外部接続: ${parts.join('・')}';
    } else if (offlineCount > 0) {
      dotColor = AppColors.error;
      summary = '外部接続: $offlineCount件 未接続（タップで確認）';
    } else if (hasAny) {
      dotColor = AppColors.starting;
      summary = '外部接続: 設定済み（タップして疎通確認）';
    } else {
      dotColor = AppColors.textMuted;
      summary = '外部接続: playit.gg / Tailscale / リレー未設定';
    }

    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: onlineCount > 0
              ? AppColors.running.withValues(alpha: 0.45)
              : offlineCount > 0
                  ? AppColors.error.withValues(alpha: 0.45)
                  : AppColors.border,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  summary,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
