import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../server_detail/server_detail_screen.dart';

String _formatYen(int amount) {
  final s = amount.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final pos = s.length - i;
    buf.write(s[i]);
    if (pos > 1 && pos % 3 == 1) buf.write(',');
  }
  return amount < 0 ? '-¥$buf' : '¥$buf';
}

String _billingLabel(String channel) {
  switch (channel) {
    case 'apple_iap':
      return 'App Store (15%)';
    case 'google_play':
      return 'Google Play (15%)';
    default:
      return 'Stripe Web (3.6%)';
  }
}

double _billingFeeRate(String channel) {
  switch (channel) {
    case 'apple_iap':
    case 'google_play':
      return 0.15;
    default:
      return 0.036;
  }
}

/// Dedicated VPS brokerage tab (方式A: 1-to-1 dedicated VPS per contract).
class CloudVpsScreen extends ConsumerStatefulWidget {
  const CloudVpsScreen({super.key});

  @override
  ConsumerState<CloudVpsScreen> createState() => _CloudVpsScreenState();
}

class _CloudVpsScreenState extends ConsumerState<CloudVpsScreen> {
  final TextEditingController _nameController = TextEditingController();
  String _selectedTemplateId = 'minecraft-java';
  String _selectedRegion = 'nrt';
  String _selectedPlanId = 'vps_std_4g';
  String _selectedBillingChannel = 'stripe_web';
  bool _showMarginBreakdown = false;
  bool _isOrdering = false;
  String? _busyInstanceId;

  static const _templates = <({String id, String label})>[
    (id: 'minecraft-java', label: 'Minecraft Java'),
    (id: 'minecraft-bedrock', label: '統合版 Bedrock'),
    (id: 'palworld', label: 'Palworld'),
    (id: 'factorio', label: 'Factorio'),
  ];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError
              ? AppColors.error.withValues(alpha: 0.92)
              : AppColors.surfaceHigh,
        ),
      );
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _toast('$label をコピーしました');
  }

  Future<void> _order(CloudVpsCatalog catalog) async {
    if (_isOrdering) return;
    final plan = catalog.plans.firstWhere(
      (p) => p.id == _selectedPlanId,
      orElse: () => catalog.plans.first,
    );
    final region = catalog.regions.firstWhere(
      (r) => r.code == _selectedRegion,
      orElse: () => catalog.regions.first,
    );
    final name = _nameController.text.trim().isEmpty
        ? '${plan.name} (${region.name})'
        : _nameController.text.trim();

    setState(() => _isOrdering = true);
    try {
      final result = await ref
          .read(cloudVpsInstancesProvider.notifier)
          .createOrder(
            CloudVpsOrderRequest(
              name: name,
              planId: plan.id,
              region: region.code,
              templateId: _selectedTemplateId,
              billingChannel: _selectedBillingChannel,
              autoStart: true,
            ),
          );
      _nameController.clear();
      _toast(
        '専用VPS「${result.instance.name}」を構築しました（${result.instance.connectAddress}）',
      );
    } catch (e) {
      _toast('構築に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isOrdering = false);
    }
  }

  Future<void> _power(CloudVpsInstance inst, String action) async {
    setState(() => _busyInstanceId = inst.id);
    try {
      await ref
          .read(cloudVpsInstancesProvider.notifier)
          .powerAction(inst.id, action);
      final label = action == 'stop'
          ? '停止しました'
          : action == 'reboot'
              ? '再起動しました'
              : '起動しました';
      _toast('「${inst.name}」を$label');
    } catch (e) {
      _toast('電源操作に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyInstanceId = null);
    }
  }

  Future<void> _confirmCancel(CloudVpsInstance inst) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('専用VPSを解約・破棄'),
        content: Text(
          '「${inst.name}」の専用VPSと紐づくサーバー・ホストを削除します。\n'
          '本番運用では解約前にワールドバックアップを推奨します。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('解約・破棄する'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyInstanceId = inst.id);
    try {
      await ref
          .read(cloudVpsInstancesProvider.notifier)
          .cancelInstance(inst.id);
      _toast('「${inst.name}」を解約・破棄しました');
    } catch (e) {
      _toast('解約に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyInstanceId = null);
    }
  }

  void _showCloudInitDialog(CloudVpsInstance inst) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${inst.name} cloud-init'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              inst.cloudInitPreview.isEmpty
                  ? '# cloud-init preview unavailable'
                  : inst.cloudInitPreview,
              style: AppTheme.consoleStyleWithColor(
                AppColors.accent,
                fontSize: 11,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _copy(inst.cloudInitPreview, 'cloud-init'),
            child: const Text('コピー'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(cloudVpsCatalogProvider);
    final instancesAsync = ref.watch(cloudVpsInstancesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('クラウドVPS（方式A）'),
        actions: [
          IconButton(
            tooltip: '更新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.invalidate(cloudVpsCatalogProvider);
              ref.read(cloudVpsInstancesProvider.notifier).refresh();
            },
          ),
        ],
      ),
      body: catalogAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('カタログ取得に失敗しました: $err'),
          ),
        ),
        data: (catalog) {
          final instances = instancesAsync.value ?? const <CloudVpsInstance>[];
          final activeMonthlyTotal = instances.fold<int>(
            0,
            (sum, i) => sum + i.retailJpy,
          );
          final selectedPlan = catalog.plans.firstWhere(
            (p) => p.id == _selectedPlanId,
            orElse: () => catalog.plans.first,
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _MethodABanner(
                catalog: catalog,
                instanceCount: instances.length,
                monthlyTotalJpy: activeMonthlyTotal,
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '契約中の専用VPS（${instances.length}台）',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '完全分離 / SSH無効',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.running,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (instancesAsync.isLoading && instances.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (instances.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'まだ契約中の専用VPSはありません。下のプランから1台ずつ自動構築できます。',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else
                ...instances.map(
                  (inst) => _DedicatedVpsCard(
                    instance: inst,
                    busy: _busyInstanceId == inst.id,
                    onOpenServer: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ServerDetailScreen(serverId: inst.serverId),
                        ),
                      );
                    },
                    onCopyAddress: () =>
                        _copy(inst.connectAddress, '接続アドレス'),
                    onCopyIp: () => _copy(inst.ipv4, 'IPv4'),
                    onPower: (action) => _power(inst, action),
                    onShowCloudInit: () => _showCloudInitDialog(inst),
                    onCancel: () => _confirmCancel(inst),
                  ),
                ),
              const SizedBox(height: 20),
              _OrderSectionCard(
                catalog: catalog,
                nameController: _nameController,
                templates: _templates,
                selectedTemplateId: _selectedTemplateId,
                selectedRegion: _selectedRegion,
                selectedPlanId: _selectedPlanId,
                selectedBillingChannel: _selectedBillingChannel,
                showMarginBreakdown: _showMarginBreakdown,
                isOrdering: _isOrdering,
                selectedPlan: selectedPlan,
                onTemplateChanged: (v) =>
                    setState(() => _selectedTemplateId = v),
                onRegionChanged: (v) => setState(() => _selectedRegion = v),
                onPlanChanged: (v) => setState(() => _selectedPlanId = v),
                onBillingChannelChanged: (v) =>
                    setState(() => _selectedBillingChannel = v),
                onToggleMargin: (v) =>
                    setState(() => _showMarginBreakdown = v),
                onOrder: () => _order(catalog),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MethodABanner extends StatelessWidget {
  const _MethodABanner({
    required this.catalog,
    required this.instanceCount,
    required this.monthlyTotalJpy,
  });

  final CloudVpsCatalog catalog;
  final int instanceCount;
  final int monthlyTotalJpy;

  @override
  Widget build(BuildContext context) {
    final modeLabel = catalog.isLiveProvider
        ? '${catalog.provider.toUpperCase()} 本番API'
        : '${catalog.provider.toUpperCase()} シミュレーション';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '方式A：専用VPS 1台仲介',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  modeLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '契約ごとに外部VPSを1台ずつAPIで自動確保し、SSH無効・UFW制限済みの専用環境でゲームサーバーを稼働させます。',
            style: TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              Text(
                '枠: $instanceCount / ${catalog.maxActivePerUser} 台',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '月額合計: ${_formatYen(monthlyTotalJpy)}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.accent,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DedicatedVpsCard extends StatelessWidget {
  const _DedicatedVpsCard({
    required this.instance,
    required this.busy,
    required this.onOpenServer,
    required this.onCopyAddress,
    required this.onCopyIp,
    required this.onPower,
    required this.onShowCloudInit,
    required this.onCancel,
  });

  final CloudVpsInstance instance;
  final bool busy;
  final VoidCallback onOpenServer;
  final VoidCallback onCopyAddress;
  final VoidCallback onCopyIp;
  final void Function(String action) onPower;
  final VoidCallback onShowCloudInit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final (statusLabel, statusColor) = switch (instance.status) {
      'active' => ('稼働中', AppColors.running),
      'suspended' => ('一時停止（未払い）', AppColors.error),
      _ => ('停止中', AppColors.textMuted),
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        instance.name,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${instance.planName}・${instance.regionName}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _InfoChip(
                  text:
                      '${instance.vcpu} vCPU / ${instance.memoryGb}GB / ${instance.storageGb}GB',
                ),
                _InfoChip(text: '${_formatYen(instance.retailJpy)}/月'),
                _InfoChip(text: _billingLabel(instance.billingChannel)),
                if (instance.sshDisabled)
                  const _InfoChip(
                    text: 'SSH無効・専用分離',
                    color: AppColors.running,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          instance.connectAddress,
                          style: AppTheme.consoleStyleWithColor(
                            AppColors.accent,
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'IPv4: ${instance.ipv4} / ${instance.provider}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'アドレスをコピー',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: onCopyAddress,
                  ),
                  IconButton(
                    tooltip: 'IPv4をコピー',
                    icon: const Icon(Icons.lan_outlined, size: 18),
                    onPressed: onCopyIp,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: busy ? null : onOpenServer,
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('サーバー管理'),
                ),
                if (instance.isActive)
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => onPower('stop'),
                    icon: const Icon(Icons.stop_rounded, size: 16),
                    label: const Text('停止'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => onPower('start'),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('起動'),
                  ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => onPower('reboot'),
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('再起動'),
                ),
                TextButton.icon(
                  onPressed: onShowCloudInit,
                  icon: const Icon(Icons.code_rounded, size: 16),
                  label: const Text('cloud-init'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  onPressed: busy ? null : onCancel,
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: const Text('解約・破棄'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? AppColors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: color != null
              ? color!.withValues(alpha: 0.45)
              : AppColors.border,
        ),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: fg)),
    );
  }
}

class _OrderSectionCard extends StatelessWidget {
  const _OrderSectionCard({
    required this.catalog,
    required this.nameController,
    required this.templates,
    required this.selectedTemplateId,
    required this.selectedRegion,
    required this.selectedPlanId,
    required this.selectedBillingChannel,
    required this.showMarginBreakdown,
    required this.isOrdering,
    required this.selectedPlan,
    required this.onTemplateChanged,
    required this.onRegionChanged,
    required this.onPlanChanged,
    required this.onBillingChannelChanged,
    required this.onToggleMargin,
    required this.onOrder,
  });

  final CloudVpsCatalog catalog;
  final TextEditingController nameController;
  final List<({String id, String label})> templates;
  final String selectedTemplateId;
  final String selectedRegion;
  final String selectedPlanId;
  final String selectedBillingChannel;
  final bool showMarginBreakdown;
  final bool isOrdering;
  final CloudVpsPlan selectedPlan;
  final ValueChanged<String> onTemplateChanged;
  final ValueChanged<String> onRegionChanged;
  final ValueChanged<String> onPlanChanged;
  final ValueChanged<String> onBillingChannelChanged;
  final ValueChanged<bool> onToggleMargin;
  final VoidCallback onOrder;

  @override
  Widget build(BuildContext context) {
    final feeRate = _billingFeeRate(selectedBillingChannel);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '新規 専用VPS を契約して自動構築',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'サーバー名（任意）',
                hintText: '例: MOD専用クラウド',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'ゲームテンプレート',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: templates
                  .map(
                    (t) => ChoiceChip(
                      label: Text(
                        t.label,
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: selectedTemplateId == t.id,
                      onSelected: (_) => onTemplateChanged(t.id),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            const Text(
              'リージョン（VPS拠点）',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: catalog.regions
                  .map(
                    (r) => ChoiceChip(
                      label: Text(
                        '${r.name} (${r.pingHint})',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: selectedRegion == r.code,
                      onSelected: (_) => onRegionChanged(r.code),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '専用VPSプラン（方式A）',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '為替目安 ¥${catalog.fxUsdJpy.toStringAsFixed(0)}/\$',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ...catalog.plans.map((plan) {
              final selected = plan.id == selectedPlanId;
              final wholesaleJpy = (plan.wholesaleUsd * catalog.fxUsdJpy)
                  .round();
              final feeJpy = (plan.retailJpy * feeRate).round();
              final netProfit = plan.retailJpy - wholesaleJpy - feeJpy;
              final netPct = plan.retailJpy > 0
                  ? (netProfit / plan.retailJpy * 100)
                  : 0.0;

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onPlanChanged(plan.id),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.primary.withValues(alpha: 0.12)
                          : AppColors.bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? AppColors.primary : AppColors.border,
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                plan.name,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              '${_formatYen(plan.retailJpy)}/月',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${plan.vcpu} vCPU / ${plan.memoryGb}GB RAM / ${plan.storageGb}GB NVMe・目安 ${plan.recommendedPlayers}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          plan.recommendedFor,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                        if (showMarginBreakdown) ...[
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHigh,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '原価 \$${plan.wholesaleUsd.toStringAsFixed(2)} (約${_formatYen(wholesaleJpy)}) / 手数料約${_formatYen(feeJpy)} / 粗利 ${_formatYen(netProfit)} (${netPct.toStringAsFixed(1)}%)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: netProfit >= 0
                                    ? AppColors.running
                                    : AppColors.error,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            }),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '運営マージン内訳を表示',
                style: TextStyle(fontSize: 12.5),
              ),
              subtitle: const Text(
                '仕入原価（USD）・決済手数料・手残り粗利を確認',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
              value: showMarginBreakdown,
              onChanged: onToggleMargin,
            ),
            const SizedBox(height: 6),
            const Text(
              '決済チャネル',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: const [
                ('stripe_web', 'Web決済 (Stripe 3.6%)'),
                ('apple_iap', 'App Store 小規模 (15%)'),
                ('google_play', 'Google Play (15%)'),
              ]
                  .map(
                    (c) => ChoiceChip(
                      label: Text(c.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: selectedBillingChannel == c.$1,
                      onSelected: (_) => onBillingChannelChanged(c.$1),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: isOrdering ? null : onOrder,
              icon: isOrdering
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_rounded),
              label: Text(
                isOrdering
                    ? '専用VPSを自動構築中…'
                    : '専用VPSを契約して自動構築（${_formatYen(selectedPlan.retailJpy)}/月）',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
