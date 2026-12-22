import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/host_pairing.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/game_server_repository.dart';
import '../../core/theme/app_theme.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

/// Host node management screen supporting selection, ping checks, and CRUD modals.
class HostsScreen extends ConsumerStatefulWidget {
  const HostsScreen({super.key});

  @override
  ConsumerState<HostsScreen> createState() => _HostsScreenState();
}

class _HostsScreenState extends ConsumerState<HostsScreen> {
  final Set<String> _pingingHostIds = <String>{};
  bool _pingingAll = false;

  bool _isProtectedHost(HostNode host) => host.isLocal || host.id == 'host_demo';

  Future<void> _selectHost(HostNode host) async {
    final mode = ref.read(appModeProvider);
    await ref.read(activeHostIdProvider.notifier).setActiveHostId(host.id);
    if (mode == AppMode.remote &&
        (host.baseUrl.startsWith('http://') ||
            host.baseUrl.startsWith('https://'))) {
      await ref.read(activeBaseUrlProvider.notifier).setBaseUrl(host.baseUrl);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('接続先ホストを「${host.name}」に切り替えました')),
    );
  }

  Future<void> _pingHost(HostNode host) async {
    if (_pingingHostIds.contains(host.id)) return;
    setState(() {
      _pingingHostIds.add(host.id);
    });
    try {
      final result = await ref.read(hostsProvider.notifier).pingHost(host.id);
      if (!mounted) return;
      final message = result.reachable
          ? '${host.name}: 応答あり (${result.latencyMs} ms / ${result.dockerAvailable ? "Docker" : result.runtimeMode})'
          : '${host.name}: 応答なし${result.error != null ? " (${result.error})" : ""}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: result.reachable
              ? AppColors.surfaceHigh
              : AppColors.error.withValues(alpha: 0.92),
          content: Text(message),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e is ApiException ? e.message : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error.withValues(alpha: 0.92),
          content: Text('接続テストに失敗しました: $msg'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _pingingHostIds.remove(host.id);
        });
      }
    }
  }

  Future<void> _pingAll() async {
    if (_pingingAll) return;
    setState(() {
      _pingingAll = true;
    });
    try {
      await ref.read(hostsProvider.notifier).pingAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('すべてのホストの接続確認が完了しました')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _pingingAll = false;
        });
      }
    }
  }

  Future<void> _openHostForm({HostNode? editing}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _HostFormSheet(editing: editing),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            editing == null ? 'ホストを追加しました' : 'ホスト設定を更新しました',
          ),
        ),
      );
    }
  }

  Future<void> _openPairingImportDialog() async {
    final added = await showDialog<HostNode>(
      context: context,
      builder: (_) => const _ImportPairingDialog(),
    );
    if (added != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('「${added.name}」を登録して接続先に設定しました'),
        ),
      );
    }
  }

  Future<void> _confirmDelete(HostNode host) async {
    if (_isProtectedHost(host)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('ホストを削除しますか？'),
          content: Text('「${host.name}」を一覧から削除します。稼働中のゲームサーバー自体はこの操作では削除されません。'),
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
              child: const Text('削除'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    try {
      await ref.read(hostsProvider.notifier).deleteHost(host.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('「${host.name}」を削除しました')),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e is ApiException ? e.message : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error.withValues(alpha: 0.92),
          content: Text('削除に失敗しました: $msg'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hostsAsync = ref.watch(hostsProvider);
    final activeHost = ref.watch(activeHostProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('ホスト管理'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              onPressed: _pingingAll ? null : _pingAll,
              icon: _pingingAll
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check_rounded, size: 18),
              label: const Text('すべて確認'),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(hostsProvider.notifier).refresh(),
        child: hostsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => ListView(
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
                        Icons.hub_outlined,
                        size: 40,
                        color: AppColors.error,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'ホスト一覧の取得に失敗しました',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        error.toString(),
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () =>
                            ref.read(hostsProvider.notifier).refresh(),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('再試行'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          data: (hosts) {
            if (hosts.isEmpty) {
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
                            Icons.hub_outlined,
                            size: 42,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '登録済みホストがありません',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '自宅PCやVPSなどのGameForgeホストを追加すると、アプリから一元管理できます。',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => _openHostForm(),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('ホストを追加'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
              itemCount: hosts.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                      side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.qr_code_scanner_rounded,
                              color: AppColors.primary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Windows PC と外出先から連携',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Windows 版の連携コード（gameforge://pair）や Tailscale URL を貼り付けて追加できます。',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: _openPairingImportDialog,
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(Icons.add_link_rounded, size: 16),
                                  label: const Text('Windows 連携コードで追加'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final host = hosts[index - 1];
                final isActive = host.id == activeHost?.id;
                final isPinging = _pingingHostIds.contains(host.id);
                final isProtected = _isProtectedHost(host);
                final statusColor = AppColors.statusColor(host.status);

                return Card(
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    side: BorderSide(
                      color: isActive ? AppColors.primary : AppColors.border,
                      width: isActive ? 1.5 : 1,
                    ),
                  ),
                  child: InkWell(
                    onTap: () => _selectHost(host),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  host.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              if (isActive)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary.withValues(
                                      alpha: 0.16,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: AppColors.primary.withValues(
                                        alpha: 0.45,
                                      ),
                                    ),
                                  ),
                                  child: const Text(
                                    '使用中',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ),
                              if (isProtected) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceHigh,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    '標準',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            host.baseUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.consoleStyleWithColor(
                              AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _MetaBadge(
                                icon: Icons.speed_rounded,
                                label: host.latencyMs > 0
                                    ? '${host.latencyMs} ms'
                                    : AppColors.statusLabel(host.status),
                                color: statusColor,
                              ),
                              _MetaBadge(
                                icon: host.dockerAvailable
                                    ? Icons.widgets_rounded
                                    : Icons.memory_rounded,
                                label: host.dockerAvailable
                                    ? 'Docker 対応'
                                    : 'シミュレータ',
                                color: host.dockerAvailable
                                    ? AppColors.primary
                                    : AppColors.textSecondary,
                              ),
                              if (host.region.isNotEmpty)
                                _MetaBadge(
                                  icon: Icons.public_rounded,
                                  label: host.region,
                                  color: AppColors.accent,
                                ),
                              for (final tag in host.tags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceHigh,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Text(
                                    '#$tag',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Divider(),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              OutlinedButton.icon(
                                onPressed: isPinging
                                    ? null
                                    : () => _pingHost(host),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                icon: isPinging
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.wifi_find_rounded,
                                        size: 16,
                                      ),
                                label: const Text(
                                  '接続テスト (Ping)',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: '編集',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _openHostForm(editing: host),
                                icon: const Icon(Icons.edit_outlined, size: 20),
                              ),
                              IconButton(
                                tooltip: isProtected
                                    ? '標準ホストは削除できません'
                                    : '削除',
                                visualDensity: VisualDensity.compact,
                                onPressed: isProtected
                                    ? null
                                    : () => _confirmDelete(host),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 20,
                                ),
                                color: AppColors.error,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'hosts_add_host_fab',
        onPressed: () => _openHostForm(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('ホスト追加'),
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _HostFormSheet extends ConsumerStatefulWidget {
  const _HostFormSheet({this.editing});

  final HostNode? editing;

  @override
  ConsumerState<_HostFormSheet> createState() => _HostFormSheetState();
}

class _HostFormSheetState extends ConsumerState<_HostFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _regionController;
  late final TextEditingController _tagsController;

  bool _obscureApiKey = true;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    _nameController = TextEditingController(text: editing?.name ?? '');
    _baseUrlController = TextEditingController(
      text: editing?.baseUrl ?? 'http://192.168.1.50:8080',
    );
    _apiKeyController = TextEditingController(text: editing?.apiKey ?? '');
    _regionController = TextEditingController(text: editing?.region ?? '');
    _tagsController = TextEditingController(
      text: editing != null ? editing.tags.join(', ') : '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _baseUrlController.dispose();
    _apiKeyController.dispose();
    _regionController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final form = _formKey.currentState;
    if (form == null || !form.validate()) return;

    setState(() {
      _saving = true;
      _errorText = null;
    });

    final tags = _tagsController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    try {
      final notifier = ref.read(hostsProvider.notifier);
      final editing = widget.editing;
      if (editing == null) {
        await notifier.addHost(
          name: _nameController.text.trim(),
          baseUrl: _baseUrlController.text.trim(),
          apiKey: _apiKeyController.text.trim(),
          region: _regionController.text.trim(),
          tags: tags,
        );
      } else {
        await notifier.updateHost(
          editing.id,
          name: _nameController.text.trim(),
          baseUrl: _baseUrlController.text.trim(),
          apiKey: _apiKeyController.text.trim(),
          region: _regionController.text.trim(),
          tags: tags,
        );
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = e is ApiException ? e.message : e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.editing != null;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isEdit ? 'ホストを編集' : '新しいホストを追加',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameController,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'ホスト名',
                  hintText: '例: 自宅PC (RTX 4070)',
                  prefixIcon: Icon(Icons.label_outline_rounded),
                ),
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) {
                    return 'ホスト名を入力してください';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _baseUrlController,
                enabled: !_saving,
                keyboardType: TextInputType.url,
                inputFormatters: AsciiInput.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Base URL',
                  hintText: 'http://192.168.1.50:8080',
                  helperText: '半角英数字で入力してください',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) {
                    return 'Base URLを入力してください';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _apiKeyController,
                enabled: !_saving,
                obscureText: _obscureApiKey,
                decoration: InputDecoration(
                  labelText: 'APIキー（任意）',
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureApiKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () {
                      setState(() {
                        _obscureApiKey = !_obscureApiKey;
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _regionController,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'リージョン（任意）',
                  hintText: '例: ap-northeast-1 / lan',
                  prefixIcon: Icon(Icons.public_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _tagsController,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'タグ（カンマ区切り・任意）',
                  hintText: '例: docker, home, prod',
                  prefixIcon: Icon(Icons.tag_rounded),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
                  style: const TextStyle(color: AppColors.error, fontSize: 12.5),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : _submit,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.bg,
                        ),
                      )
                    : const Icon(Icons.save_rounded),
                label: Text(isEdit ? '更新を保存' : 'ホストを登録'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportPairingDialog extends ConsumerStatefulWidget {
  const _ImportPairingDialog();

  @override
  ConsumerState<_ImportPairingDialog> createState() =>
      _ImportPairingDialogState();
}

class _ImportPairingDialogState extends ConsumerState<_ImportPairingDialog> {
  final TextEditingController _inputController = TextEditingController();
  bool _saving = false;
  String? _errorText;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final parsed = HostPairingPayload.tryParse(_inputController.text);
    if (parsed == null) {
      setState(() {
        _errorText =
            '連携コード（gameforge://pair?...）または有効な URL / Tailscale IP を入力してください';
      });
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final host = await ref.read(hostsProvider.notifier).addHost(
            name: parsed.name,
            baseUrl: parsed.baseUrl,
            region: parsed.region,
            tags: parsed.tags,
          );
      await ref.read(activeHostIdProvider.notifier).setActiveHostId(host.id);
      if (ref.read(appModeProvider) == AppMode.remote) {
        await ref
            .read(activeBaseUrlProvider.notifier)
            .setBaseUrl(host.baseUrl);
      }
      if (mounted) {
        Navigator.of(context).pop(host);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = e is ApiException ? e.message : e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = HostPairingPayload.tryParse(_inputController.text);

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.qr_code_scanner_rounded, color: AppColors.primary, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Windows 連携コードで追加',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Windows 版の「スマホ連携 QR / コード表示」でコピーした連携コード、または Tailscale IP（例: 100.84.19.72）や Cloudflare Tunnel URL を貼り付けてください。',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _inputController,
                inputFormatters: AsciiInput.text,
                maxLines: 3,
                minLines: 2,
                enabled: !_saving,
                onChanged: (_) => setState(() => _errorText = null),
                decoration: const InputDecoration(
                  labelText: '連携コード / URL / Tailscale IP',
                  hintText: 'gameforge://pair?name=...&url=http://100.x.x.x:8080',
                  isDense: true,
                ),
              ),
              if (preview != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.running.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '登録プレビュー: ${preview.name}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.running,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        preview.baseUrl,
                        style: AppTheme.consoleStyleWithColor(
                          AppColors.textPrimary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  style: const TextStyle(fontSize: 12, color: AppColors.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton.icon(
          onPressed: _saving ? null : _submit,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add_link_rounded, size: 17),
          label: const Text('連携して追加'),
        ),
      ],
    );
  }
}
