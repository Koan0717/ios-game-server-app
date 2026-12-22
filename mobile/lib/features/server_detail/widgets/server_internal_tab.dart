import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/device_file_bridge.dart';
import '../../../core/theme/app_theme.dart';

String _formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

void _toast(BuildContext context, String msg, {bool isError = false}) {
  if (!context.mounted) return;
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

/// Server internal management tab covering:
/// - Minecraft Java: Worlds (create/switch/backup/import/delete), MODs, Resource Packs (incl. server URL), Data Packs.
/// - Minecraft Bedrock: Worlds (.mcworld import/switch/create/backup), BP (Behavior Packs), RP (Resource Packs).
/// - Direct iOS / Android Files app picker & GameForge shared-folder import sheet.
class ServerInternalTab extends ConsumerStatefulWidget {
  const ServerInternalTab({super.key, required this.server});

  final GameServer server;

  @override
  ConsumerState<ServerInternalTab> createState() => _ServerInternalTabState();
}

class _ServerInternalTabState extends ConsumerState<ServerInternalTab> {
  late String _selectedCategory;
  bool _busy = false;
  late final TextEditingController _rpUrlController;
  bool _rpRequired = false;

  bool get _isBedrock =>
      widget.server.templateId.toLowerCase() == 'minecraft-bedrock';

  List<({String id, String label, String extHint, IconData icon})> get _cats =>
      _isBedrock
          ? const [
              (
                id: 'behavior_packs',
                label: 'BP ビヘイビアパック',
                extHint: '.mcpack / .mcaddon / .zip',
                icon: Icons.extension_rounded,
              ),
              (
                id: 'resource_packs',
                label: 'RP リソースパック',
                extHint: '.mcpack / .mcaddon / .zip',
                icon: Icons.palette_rounded,
              ),
            ]
          : const [
              (
                id: 'mods',
                label: 'MOD (.jar)',
                extHint: '.jar',
                icon: Icons.extension_rounded,
              ),
              (
                id: 'resourcepacks',
                label: 'リソースパック (.zip)',
                extHint: '.zip',
                icon: Icons.palette_rounded,
              ),
              (
                id: 'datapacks',
                label: 'データパック (.zip)',
                extHint: '.zip',
                icon: Icons.data_object_rounded,
              ),
            ];

  @override
  void initState() {
    super.initState();
    _selectedCategory = _cats.first.id;
    final props = widget.server.config.properties;
    _rpUrlController = TextEditingController(
      text: props['resource-pack'] ?? '',
    );
    _rpRequired =
        (props['require-resource-pack'] ?? '').toLowerCase() == 'true';
  }

  @override
  void dispose() {
    _rpUrlController.dispose();
    super.dispose();
  }

  Future<void> _openCreateWorldDialog() async {
    final result = await showDialog<
        ({
          String name,
          String seed,
          String levelType,
          String gameMode,
          String difficulty,
          bool activate,
        })>(
      context: context,
      builder: (_) => _CreateWorldDialog(isBedrock: _isBedrock),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(serverWorldsProvider(widget.server.id).notifier).createWorld(
            name: result.name,
            seed: result.seed,
            levelType: result.levelType,
            gameMode: result.gameMode,
            difficulty: result.difficulty,
            activate: result.activate,
          );
      if (mounted) {
        _toast(
          context,
          result.activate
              ? 'ワールド「${result.name}」を作成して切り替えました'
              : 'ワールド「${result.name}」を作成しました',
        );
      }
    } catch (e) {
      if (mounted) _toast(context, 'ワールド作成に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importWorldFromFiles() async {
    setState(() => _busy = true);
    try {
      final picked = await DeviceFileBridge.pickFile(
        allowedExtensions: const ['mcworld', 'zip'],
      );
      if (picked == null) {
        if (mounted) {
          await _openSharedFolderSheet(category: 'worlds', isWorld: true);
        }
        return;
      }
      final baseName = picked.name
          .replaceAll(RegExp(r'\.(mcworld|zip)$', caseSensitive: false), '')
          .trim();
      final worldName = baseName.isEmpty ? 'imported_world' : baseName;
      await ref.read(serverWorldsProvider(widget.server.id).notifier).importWorld(
            worldName: worldName,
            fileName: picked.name,
            bytes: picked.bytes,
            activate: false,
          );
      if (mounted) {
        _toast(context, '「${picked.name}」をワールド「$worldName」として読み込みました');
      }
    } catch (e) {
      if (mounted) _toast(context, 'ワールド読み込みに失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndUploadContent() async {
    final exts = _isBedrock
        ? const ['mcpack', 'mcaddon', 'zip']
        : (_selectedCategory == 'mods' ? const ['jar'] : const ['zip']);
    setState(() => _busy = true);
    try {
      final picked = await DeviceFileBridge.pickFile(allowedExtensions: exts);
      if (picked == null) {
        if (mounted) {
          await _openSharedFolderSheet(
            category: _selectedCategory,
            isWorld: false,
          );
        }
        return;
      }
      final item = await ref
          .read(serverContentProvider(widget.server.id).notifier)
          .uploadContent(
            category: _selectedCategory,
            fileName: picked.name,
            bytes: picked.bytes,
          );
      if (mounted) _toast(context, '「${item.name}」を追加しました');
    } catch (e) {
      if (mounted) _toast(context, '追加に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSharedFolderSheet({
    required String category,
    required bool isWorld,
  }) async {
    final dirPath = await DeviceFileBridge.getSharedDirectory(category: category);
    final files = await DeviceFileBridge.listSharedFiles(category: category);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SharedFolderSheet(
        category: category,
        isWorld: isWorld,
        directoryPath: dirPath,
        files: files,
        platformLabel: DeviceFileBridge.platformLabel,
        onImportFile: (file) async {
          final loaded = await DeviceFileBridge.readSharedFile(file.path);
          if (loaded == null) {
            if (mounted) _toast(context, 'ファイルを読み込めませんでした', isError: true);
            return;
          }
          if (isWorld) {
            final name = loaded.name.replaceAll(
              RegExp(r'\.(mcworld|zip)$', caseSensitive: false),
              '',
            );
            await ref
                .read(serverWorldsProvider(widget.server.id).notifier)
                .importWorld(
                  worldName: name.isEmpty ? 'imported_world' : name,
                  fileName: loaded.name,
                  bytes: loaded.bytes,
                );
            if (mounted) _toast(context, 'ワールド「$name」を取り込みました');
          } else {
            await ref
                .read(serverContentProvider(widget.server.id).notifier)
                .uploadContent(
                  category: category,
                  fileName: loaded.name,
                  bytes: loaded.bytes,
                );
            if (mounted) _toast(context, '「${loaded.name}」を取り込みました');
          }
        },
        onAddSample: () async {
          final sampleName = isWorld
              ? (_isBedrock ? 'sample_island.mcworld' : 'sample_adventure.zip')
              : (_isBedrock
                  ? (category == 'behavior_packs'
                      ? 'sample_addon_bp.mcpack'
                      : 'sample_texture_rp.mcpack')
                  : (category == 'mods'
                      ? 'sample_optimizer.jar'
                      : category == 'resourcepacks'
                          ? 'sample_faithful_rp.zip'
                          : 'sample_datapack.zip'));
          final bytes = utf8.encode('GameForge sample asset: $sampleName');
          if (isWorld) {
            final name = sampleName.replaceAll(
              RegExp(r'\.(mcworld|zip)$', caseSensitive: false),
              '',
            );
            await ref
                .read(serverWorldsProvider(widget.server.id).notifier)
                .importWorld(
                  worldName: name,
                  fileName: sampleName,
                  bytes: bytes,
                );
            if (mounted) _toast(context, 'サンプルワールド「$name」を追加しました');
          } else {
            await ref
                .read(serverContentProvider(widget.server.id).notifier)
                .uploadContent(
                  category: category,
                  fileName: sampleName,
                  bytes: bytes,
                );
            if (mounted) _toast(context, 'サンプル「$sampleName」を追加しました');
          }
        },
      ),
    );
  }

  Future<void> _saveResourcePackUrl() async {
    setState(() => _busy = true);
    try {
      final props = Map<String, String>.from(widget.server.config.properties)
        ..['resource-pack'] = _rpUrlController.text.trim()
        ..['require-resource-pack'] = _rpRequired ? 'true' : 'false';
      final nextConfig = widget.server.config.copyWith(properties: props);
      await ref
          .read(repositoryProvider)
          .updateConfig(widget.server.id, nextConfig);
      ref.invalidate(serverDetailProvider(widget.server.id));
      if (mounted) {
        _toast(context, 'サーバー配信リソースパック設定を保存しました');
      }
    } catch (e) {
      if (mounted) _toast(context, '保存に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final worldsAsync = ref.watch(serverWorldsProvider(widget.server.id));
    final contentAsync = ref.watch(serverContentProvider(widget.server.id));
    final activeCatMeta = _cats.firstWhere(
      (c) => c.id == _selectedCategory,
      orElse: () => _cats.first,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
      children: [
        // Edition Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Icon(
                _isBedrock ? Icons.sports_esports_rounded : Icons.dns_rounded,
                color: AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _isBedrock
                      ? 'Minecraft 統合版 (Bedrock) 内部管理 — BP / RP / ワールド / ファイルアプリ連携'
                      : 'Minecraft Java 版 内部管理 — ワールド / MOD / リソースパック / データパック / ファイルアプリ連携',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 1. Worlds Management Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.public_rounded,
                        color: AppColors.accent, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'ワールド管理（切替・新規・バックアップ）',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'ワールド一覧を更新',
                      onPressed: () => ref
                          .read(serverWorldsProvider(widget.server.id).notifier)
                          .refresh(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _openCreateWorldDialog,
                      icon: const Icon(Icons.add_circle_outline_rounded,
                          size: 17),
                      label: const Text('新規ワールド作成'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _importWorldFromFiles,
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: Text(_isBedrock
                          ? 'ファイルから読込 (.mcworld / .zip)'
                          : 'ファイルから読込 (.zip)'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                worldsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (err, _) => Text(
                    'ワールド一覧の取得に失敗しました: $err',
                    style: const TextStyle(color: AppColors.error, fontSize: 12),
                  ),
                  data: (snap) {
                    if (snap.worlds.isEmpty) {
                      return const Text(
                        'ワールドがまだありません。「新規ワールド作成」から作成できます。',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      );
                    }
                    return Column(
                      children: snap.worlds.map((w) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: w.active
                                  ? AppColors.running.withValues(alpha: 0.6)
                                  : AppColors.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      w.name,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (w.active)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.running
                                            .withValues(alpha: 0.16),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: const Text(
                                        '使用中',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.running,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '容量: ${_formatFileSize(w.sizeBytes)} • ${w.gameMode} / ${w.difficulty}'
                                '${w.seed.isNotEmpty ? " • Seed: ${w.seed}" : ""}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (!w.active)
                                    FilledButton.tonalIcon(
                                      style: FilledButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () async {
                                              await ref
                                                  .read(serverWorldsProvider(
                                                          widget.server.id)
                                                      .notifier)
                                                  .activateWorld(w.name);
                                              if (context.mounted) {
                                                _toast(context,
                                                    'ワールドを「${w.name}」に切り替えました');
                                              }
                                            },
                                      icon: const Icon(Icons.swap_horiz_rounded,
                                          size: 16),
                                      label: const Text('切替'),
                                    ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () async {
                                            await ref
                                                .read(serverWorldsProvider(
                                                        widget.server.id)
                                                    .notifier)
                                                .backupWorld(w.name);
                                            if (context.mounted) {
                                              _toast(context,
                                                  'ワールド「${w.name}」をバックアップしました');
                                            }
                                          },
                                    icon: const Icon(Icons.backup_rounded,
                                        size: 15),
                                    label: const Text('バックアップ'),
                                  ),
                                  if (!w.active)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: 'ワールドを削除',
                                      onPressed: _busy
                                          ? null
                                          : () async {
                                              await ref
                                                  .read(serverWorldsProvider(
                                                          widget.server.id)
                                                      .notifier)
                                                  .deleteWorld(w.name);
                                              if (context.mounted) {
                                                _toast(context,
                                                    'ワールド「${w.name}」を削除しました');
                                              }
                                            },
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: AppColors.error,
                                        size: 19,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 2. MOD / ResourcePack / DataPack (Java) or BP / RP (Bedrock) Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(activeCatMeta.icon,
                        color: AppColors.primary, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isBedrock
                            ? 'BP / RP パック管理（ファイルアプリ対応）'
                            : 'MOD / リソースパック / データパック管理',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _cats.map((c) {
                    return ChoiceChip(
                      label: Text(c.label),
                      selected: _selectedCategory == c.id,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = c.id),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _pickAndUploadContent,
                      icon: const Icon(Icons.upload_file_rounded, size: 17),
                      label: const Text('ファイルアプリから追加'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _openSharedFolderSheet(
                                category: _selectedCategory,
                                isWorld: false,
                              ),
                      icon: const Icon(Icons.folder_shared_rounded, size: 17),
                      label: const Text('共有フォルダから取込'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '対応形式: ${activeCatMeta.extHint}（iOS「ファイル」→ GameForge / Android 共有フォルダからも投入可能）',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                contentAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (err, _) => Text(
                    '読み込みに失敗しました: $err',
                    style: const TextStyle(color: AppColors.error, fontSize: 12),
                  ),
                  data: (snap) {
                    final filtered = snap.items
                        .where((i) => i.category == _selectedCategory)
                        .toList();
                    if (filtered.isEmpty) {
                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          '${activeCatMeta.label} はまだ入っていません。「ファイルアプリから追加」または「共有フォルダから取込」から入れてください。',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      );
                    }
                    return Column(
                      children: filtered.map((item) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: item.enabled
                                  ? AppColors.border
                                  : AppColors.textMuted.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: item.enabled
                                            ? AppColors.textPrimary
                                            : AppColors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${_formatFileSize(item.sizeBytes)}'
                                      '${item.packVersion.isNotEmpty ? " • v${item.packVersion}" : ""}'
                                      '${item.packUuid.isNotEmpty ? " • UUID: ${item.packUuid.substring(0, item.packUuid.length.clamp(0, 8))}…" : ""}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    if (item.description.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        item.description,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              Switch(
                                value: item.enabled,
                                onChanged: _busy
                                    ? null
                                    : (_) async {
                                        final updated = await ref
                                            .read(serverContentProvider(
                                                    widget.server.id)
                                                .notifier)
                                            .toggleItem(item.id);
                                        if (context.mounted) {
                                          _toast(
                                            context,
                                            '「${updated.name}」を${updated.enabled ? "有効" : "無効"}にしました',
                                          );
                                        }
                                      },
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: '削除',
                                onPressed: _busy
                                    ? null
                                    : () async {
                                        await ref
                                            .read(serverContentProvider(
                                                    widget.server.id)
                                                .notifier)
                                            .deleteItem(item.id);
                                        if (context.mounted) {
                                          _toast(context,
                                              '「${item.name}」を削除しました');
                                        }
                                      },
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: AppColors.error,
                                  size: 19,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),

                // Java Server-side Resource Pack URL helper
                if (!_isBedrock && _selectedCategory == 'resourcepacks') ...[
                  const Divider(height: 24),
                  const Text(
                    'サーバー配信リソースパック URL（参加時に自動適用）',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _rpUrlController,
                    decoration: const InputDecoration(
                      labelText: 'resource-pack URL',
                      hintText: 'https://example.com/pack.zip',
                      isDense: true,
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('リソースパック適用を必須にする',
                        style: TextStyle(fontSize: 12.5)),
                    value: _rpRequired,
                    onChanged: (v) => setState(() => _rpRequired = v),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _saveResourcePackUrl,
                    icon: const Icon(Icons.save_rounded, size: 16),
                    label: const Text('配信設定を保存'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CreateWorldDialog extends StatefulWidget {
  const _CreateWorldDialog({required this.isBedrock});

  final bool isBedrock;

  @override
  State<_CreateWorldDialog> createState() => _CreateWorldDialogState();
}

class _CreateWorldDialogState extends State<_CreateWorldDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _seedController = TextEditingController();
  String _gameMode = 'survival';
  String _difficulty = 'normal';
  String _levelType = 'default';
  bool _activate = true;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _seedController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新規ワールド作成'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'ワールド名',
                  hintText: '例: season2 / skyblock',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _seedController,
                decoration: const InputDecoration(
                  labelText: 'シード値（任意）',
                  hintText: '空欄でランダム生成',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _gameMode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'ゲームモード',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'survival', child: Text('サバイバル')),
                  DropdownMenuItem(value: 'creative', child: Text('クリエイティブ')),
                  DropdownMenuItem(value: 'adventure', child: Text('アドベンチャー')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _gameMode = v);
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _difficulty,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '難易度',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'peaceful', child: Text('ピースフル')),
                  DropdownMenuItem(value: 'easy', child: Text('イージー')),
                  DropdownMenuItem(value: 'normal', child: Text('ノーマル')),
                  DropdownMenuItem(value: 'hard', child: Text('ハード')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _difficulty = v);
                },
              ),
              if (!widget.isBedrock) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _levelType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'ワールドタイプ',
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'default', child: Text('通常 (default)')),
                    DropdownMenuItem(value: 'flat', child: Text('スーパーフラット (flat)')),
                    DropdownMenuItem(value: 'amplified', child: Text('アンプリファイド')),
                    DropdownMenuItem(value: 'largeBiomes', child: Text('大きなバイオーム')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _levelType = v);
                  },
                ),
              ],
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('作成してすぐこのワールドへ切替',
                    style: TextStyle(fontSize: 12.5)),
                value: _activate,
                onChanged: (v) => setState(() => _activate = v),
              ),
              if (_error != null)
                Text(_error!,
                    style: const TextStyle(color: AppColors.error, fontSize: 12)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'ワールド名を入力してください');
              return;
            }
            Navigator.of(context).pop((
              name: name,
              seed: _seedController.text.trim(),
              levelType: _levelType,
              gameMode: _gameMode,
              difficulty: _difficulty,
              activate: _activate,
            ));
          },
          child: const Text('作成'),
        ),
      ],
    );
  }
}

class _SharedFolderSheet extends StatelessWidget {
  const _SharedFolderSheet({
    required this.category,
    required this.isWorld,
    required this.directoryPath,
    required this.files,
    required this.platformLabel,
    required this.onImportFile,
    required this.onAddSample,
  });

  final String category;
  final bool isWorld;
  final String directoryPath;
  final List<SharedFolderFile> files;
  final String platformLabel;
  final Future<void> Function(SharedFolderFile file) onImportFile;
  final Future<void> Function() onAddSample;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$platformLabel 共有フォルダ連携',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'スマホの「ファイル」アプリから以下のフォルダへ直接ファイルを入れると、ここからワンタップでサーバーに取り込めます。\n'
              '• iOS: 「ファイル」→ このiPhone内 → GameForge → $category\n'
              '• Android: 内部ストレージ → Android/data/dev.koan0717.gameforge_app/files/GameForge/$category',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            if (directoryPath.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: SelectableText(
                  directoryPath,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.accent,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (files.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Text(
                  'この共有フォルダにはまだファイルがありません。\n'
                  'ファイルアプリでファイルを置いてからもう一度開くか、下のサンプルで動作確認できます。',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  textAlign: TextAlign.center,
                ),
              )
            else
              ...files.map(
                (f) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.insert_drive_file_rounded,
                        color: AppColors.primary),
                    title: Text(f.name, style: const TextStyle(fontSize: 13)),
                    subtitle: Text(_formatFileSize(f.sizeBytes),
                        style: const TextStyle(fontSize: 11)),
                    trailing: FilledButton.tonal(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await onImportFile(f);
                      },
                      child: const Text('取込'),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                Navigator.of(context).pop();
                await onAddSample();
              },
              icon: const Icon(Icons.science_rounded, size: 17),
              label: Text(isWorld ? 'サンプルワールドを追加（テスト）' : 'サンプルパックを追加（テスト）'),
            ),
          ],
        ),
      ),
    );
  }
}
