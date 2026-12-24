import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models/host_pairing.dart';
import '../../core/models/minecraft_presets.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/windows_host_service.dart';
import '../../core/theme/app_theme.dart';
import '../lan_room/widgets/upnp_port_forward_card.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

/// Windows Desktop Server Studio — responsive 2-column cockpit layout with
/// sticky quick-action banner, hardware/Java detection, RAM/CPU allocation,
/// integrated UPnP port forwarding & Windows Firewall helper, live console,
/// and smartphone pairing QR.
class WindowsStudioScreen extends ConsumerStatefulWidget {
  const WindowsStudioScreen({super.key});

  @override
  ConsumerState<WindowsStudioScreen> createState() =>
      _WindowsStudioScreenState();
}

class _WindowsStudioScreenState extends ConsumerState<WindowsStudioScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _dirController = TextEditingController();
  final TextEditingController _portController = TextEditingController();
  final TextEditingController _maxPlayersController = TextEditingController();
  final TextEditingController _loaderVerController = TextEditingController();
  final TextEditingController _modrinthController = TextEditingController();
  final TextEditingController _javaPathController = TextEditingController();
  final TextEditingController _customVersionController = TextEditingController();
  final TextEditingController _cmdController = TextEditingController();
  String _selectedVersionGroup = 'popular';
  bool _syncedControllers = false;
  bool _syncing = false;

  static const List<int> _ramPresetsMb = [2048, 4096, 6144, 8192, 12288, 16384];

  @override
  void dispose() {
    _nameController.dispose();
    _dirController.dispose();
    _portController.dispose();
    _maxPlayersController.dispose();
    _loaderVerController.dispose();
    _modrinthController.dispose();
    _javaPathController.dispose();
    _customVersionController.dispose();
    _cmdController.dispose();
    super.dispose();
  }

  void _syncInitialControllers(WindowsLocalServerConfig cfg) {
    if (_syncedControllers) return;
    _syncedControllers = true;
    _nameController.text = cfg.serverName;
    _dirController.text = cfg.serverDir;
    _portController.text = cfg.port.toString();
    _maxPlayersController.text = cfg.maxPlayers.toString();
    _loaderVerController.text = cfg.loaderVersion;
    _modrinthController.text = cfg.modrinthSlugs;
    _javaPathController.text = cfg.javaPath;
    _customVersionController.text = cfg.mcVersion;
  }

  void _applyTextToConfig() {
    final notifier = ref.read(windowsStudioProvider.notifier);
    final current = ref.read(windowsStudioProvider).config;
    notifier.updateConfig(
      current.copyWith(
        serverName: _nameController.text.trim().isEmpty
            ? current.serverName
            : _nameController.text.trim(),
        serverDir: _dirController.text.trim().isEmpty
            ? current.serverDir
            : _dirController.text.trim(),
        port: int.tryParse(_portController.text.trim()) ?? current.port,
        maxPlayers: int.tryParse(_maxPlayersController.text.trim()) ??
            current.maxPlayers,
        loaderVersion: _loaderVerController.text.trim(),
        modrinthSlugs: _modrinthController.text.trim(),
        javaPath: _javaPathController.text.trim().isEmpty
            ? 'java'
            : _javaPathController.text.trim(),
      ),
    );
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$labelをコピーしました')));
  }

  Future<void> _syncToBackend({bool autoStart = false}) async {
    if (_syncing) return;
    _applyTextToConfig();
    setState(() => _syncing = true);
    try {
      final created = await ref
          .read(windowsStudioProvider.notifier)
          .registerForRemoteControl(autoStart: autoStart);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              autoStart
                  ? '「${created.name}」を登録して起動しました（スマホから遠隔操作できます）'
                  : '「${created.name}」をバックエンドへ登録しました（スマホの「サーバー」タブで操作可能）',
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: AppColors.error.withValues(alpha: 0.92),
            content: Text('バックエンド登録に失敗しました: $e'),
          ),
        );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openPairingDialog(WindowsSystemInfo sys) {
    return showDialog<void>(
      context: context,
      builder: (_) => _WindowsPairingDialog(systemInfo: sys),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(windowsStudioProvider);
    final sys = st.systemInfo;
    final cfg = st.config;
    _syncInitialControllers(cfg);

    final totalRamMb = math.max(4096, sys.totalMemoryMb);
    final maxAllocLimit = math.max(4096, (totalRamMb ~/ 512) * 512);
    final safeMaxMb = cfg.memoryMaxMb.clamp(512, maxAllocLimit);
    final safeMinMb = cfg.memoryMinMb.clamp(256, safeMaxMb);
    final allocRatio =
        totalRamMb > 0 ? (safeMaxMb / totalRamMb).clamp(0.0, 1.0) : 0.0;
    final isHighRam = allocRatio > 0.75;

    final jvmArgs = buildJvmArgs(
      minMb: safeMinMb,
      maxMb: safeMaxMb,
      useAikar: cfg.useAikarFlags,
    );
    final startBatPreview = buildWindowsStartBat(
      loader: cfg.modLoader,
      javaVersion: cfg.javaVersion,
      mcVersion: cfg.mcVersion,
      minMb: safeMinMb,
      maxMb: safeMaxMb,
      javaPath: cfg.javaPath,
    );

    final quickActionBanner = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(
          color: st.isRunning
              ? AppColors.running.withValues(alpha: 0.55)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: st.isRunning ? AppColors.running : AppColors.stopped,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${cfg.serverName}  •  ${cfg.modLoader.displayName} ${cfg.mcVersion}  •  ${(safeMaxMb / 1024).toStringAsFixed(1)} GB  •  Port ${cfg.port}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (st.isRunning ? AppColors.running : AppColors.stopped)
                      .withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  st.isRunning ? '稼働中' : '停止中',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color:
                        st.isRunning ? AppColors.running : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () {
                  _applyTextToConfig();
                  ref.read(windowsStudioProvider.notifier).prepareWorkspace();
                },
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('構成ファイル生成'),
              ),
              if (st.isRunning)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                  ),
                  onPressed: () =>
                      ref.read(windowsStudioProvider.notifier).stopServer(),
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: const Text('停止'),
                )
              else
                FilledButton.tonalIcon(
                  onPressed: () {
                    _applyTextToConfig();
                    ref.read(windowsStudioProvider.notifier).startServer();
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('ローカル起動'),
                ),
              OutlinedButton.icon(
                onPressed: () => _copy(startBatPreview, 'start.bat'),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('start.bat をコピー'),
              ),
            ],
          ),
        ],
      ),
    );

    final hardwareCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.desktop_windows_rounded,
                    color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'PC ハードウェア & Java 環境',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (sys.isWindows ? AppColors.running : AppColors.accent)
                        .withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    sys.isWindows ? 'Windows ネイティブ' : 'スクリプト生成対応',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color:
                          sys.isWindows ? AppColors.running : AppColors.accent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'OS: ${sys.osName}  •  CPU: ${sys.cpuCores} コア',
              style:
                  const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 4),
            Text(
              'PC 搭載 RAM: ${(sys.totalMemoryMb / 1024).toStringAsFixed(1)} GB（空き ${(sys.freeMemoryMb / 1024).toStringAsFixed(1)} GB）',
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: sys.memoryUsageRatio,
                minHeight: 7,
                backgroundColor: AppColors.bg,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 10),
            if (sys.detectedJavas.isNotEmpty) ...[
              const Text(
                '検出された Java:',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
              const SizedBox(height: 4),
              ...sys.detectedJavas.take(3).map(
                    (j) => Text(
                      '• $j',
                      style: AppTheme.consoleStyleWithColor(
                        AppColors.running,
                        fontSize: 11,
                      ),
                    ),
                  ),
            ] else ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Java 未検出（推奨: ${cfg.javaVersion.label}）',
                    style:
                        const TextStyle(fontSize: 12, color: AppColors.starting),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copy(
                      'winget install ${cfg.javaVersion.wingetId}',
                      'winget インストールコマンド',
                    ),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: const Text('winget コマンドをコピー',
                        style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    final ramCard = Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(
          color: isHighRam
              ? AppColors.starting.withValues(alpha: 0.6)
              : AppColors.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.memory_rounded, color: AppColors.accent, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'メモリー (RAM) / CPU 割り当て',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _ramPresetsMb.map((mb) {
                return ChoiceChip(
                  label: Text('${mb ~/ 1024} GB'),
                  selected: safeMaxMb == mb,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    final nextMax = mb.clamp(512, maxAllocLimit);
                    final nextMin =
                        math.min(nextMax, math.max(1024, nextMax ~/ 2));
                    ref.read(windowsStudioProvider.notifier).updateConfig(
                          cfg.copyWith(
                              memoryMaxMb: nextMax, memoryMinMb: nextMin),
                        );
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  const Text('最小メモリ (-Xms)', style: TextStyle(fontSize: 12.5)),
                  Text(
                    '${(safeMinMb / 1024).toStringAsFixed(1)} GB ($safeMinMb MB)',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            Slider(
              value: safeMinMb.toDouble(),
              min: 256,
              max: math.max(512, safeMaxMb).toDouble(),
              divisions: math.max(
                  1, ((math.max(512, safeMaxMb) - 256) / 256).round()),
              onChanged: (v) =>
                  ref.read(windowsStudioProvider.notifier).updateConfig(
                        cfg.copyWith(memoryMinMb: v.round()),
                      ),
            ),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  const Text('最大メモリ (-Xmx)', style: TextStyle(fontSize: 12.5)),
                  Text(
                    '${(safeMaxMb / 1024).toStringAsFixed(1)} GB ($safeMaxMb MB)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: isHighRam ? AppColors.starting : AppColors.accent,
                    ),
                  ),
                ],
              ),
            ),
            Slider(
              value: safeMaxMb.toDouble(),
              min: 512,
              max: maxAllocLimit.toDouble(),
              divisions: math.max(1, ((maxAllocLimit - 512) / 512).round()),
              onChanged: (v) {
                final nextMax = v.round();
                ref.read(windowsStudioProvider.notifier).updateConfig(
                      cfg.copyWith(
                        memoryMaxMb: nextMax,
                        memoryMinMb: math.min(safeMinMb, nextMax),
                      ),
                    );
              },
            ),
            Text(
              'PC 搭載 RAM 比: ${(allocRatio * 100).toStringAsFixed(0)}%${isHighRam ? "（OS用の空き確保を推奨）" : ""}',
              style: TextStyle(
                fontSize: 11.5,
                color: isHighRam ? AppColors.starting : AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: allocRatio,
                minHeight: 7,
                backgroundColor: AppColors.bg,
                color: isHighRam ? AppColors.starting : AppColors.accent,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'CPU コア上限: ${cfg.cpuCoresLimit} / ${sys.cpuCores} コア',
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [1, 2, 4, 6, 8, 12, 16]
                  .where((c) => c <= math.max(4, sys.cpuCores))
                  .map((c) => ChoiceChip(
                        label: Text('$c コア'),
                        selected: cfg.cpuCoresLimit == c,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => ref
                            .read(windowsStudioProvider.notifier)
                            .updateConfig(cfg.copyWith(cpuCoresLimit: c)),
                      ))
                  .toList(),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text("Aikar's G1GC 最適化フラグ",
                  style: TextStyle(fontSize: 13)),
              subtitle: const Text('user_jvm_args.txt に最適化 GC 設定を自動出力',
                  style: TextStyle(fontSize: 11.5)),
              value: cfg.useAikarFlags,
              onChanged: (v) =>
                  ref.read(windowsStudioProvider.notifier).updateConfig(
                        cfg.copyWith(useAikarFlags: v),
                      ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: SelectableText(
                jvmArgs.take(4).join(' ') +
                    (jvmArgs.length > 4
                        ? ' ... (${jvmArgs.length} flags)'
                        : ''),
                style: AppTheme.consoleStyleWithColor(
                    AppColors.textPrimary, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );

    final builderCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.build_rounded, color: AppColors.primary, size: 19),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'サーバー構築設定（Java / MOD 対応）',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              onChanged: (_) => _applyTextToConfig(),
              decoration:
                  const InputDecoration(labelText: 'サーバー名', isDense: true),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _dirController,
              onChanged: (_) => _applyTextToConfig(),
              decoration: const InputDecoration(
                labelText: '保存先フォルダ',
                hintText: r'C:\GameForgeServers\survival',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _portController,
                    keyboardType: TextInputType.number,
                    inputFormatters: AsciiInput.digits,
                    onChanged: (_) => _applyTextToConfig(),
                    decoration: const InputDecoration(
                        labelText: 'ポート番号', isDense: true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _maxPlayersController,
                    keyboardType: TextInputType.number,
                    inputFormatters: AsciiInput.digits,
                    onChanged: (_) => _applyTextToConfig(),
                    decoration: const InputDecoration(
                        labelText: '最大プレイヤー数', isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('MOD ローダー / 種別',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: MinecraftModLoader.values.map((loader) {
                return ChoiceChip(
                  label: Text(loader.displayName),
                  selected: cfg.modLoader == loader,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      ref.read(windowsStudioProvider.notifier).updateConfig(
                            cfg.copyWith(modLoader: loader),
                          ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            const Text('Minecraft バージョン（Java 自動連動）',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: kMinecraftVersionGroups.map((g) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label:
                          Text(g.label, style: const TextStyle(fontSize: 11.5)),
                      selected: _selectedVersionGroup == g.id,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _selectedVersionGroup = g.id),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (_) {
                final activeGroup = kMinecraftVersionGroups.firstWhere(
                  (g) => g.id == _selectedVersionGroup,
                  orElse: () => kMinecraftVersionGroups.first,
                );
                final versions = activeGroup.versions.contains(cfg.mcVersion) ||
                        cfg.mcVersion.trim().isEmpty
                    ? activeGroup.versions
                    : [cfg.mcVersion, ...activeGroup.versions];
                return Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: versions.map((v) {
                    final tag = minecraftVersionTag(v);
                    return ChoiceChip(
                      label: Text(tag == null ? v : '$v ($tag)'),
                      selected: cfg.mcVersion == v,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        _customVersionController.text = v;
                        ref.read(windowsStudioProvider.notifier).updateConfig(
                              cfg.copyWith(
                                mcVersion: v,
                                javaVersion: recommendedJavaForMcVersion(v),
                              ),
                            );
                      },
                    );
                  }).toList(),
                );
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _customVersionController,
              onChanged: (value) {
                final trimmed = value.trim();
                if (trimmed.isEmpty) return;
                ref.read(windowsStudioProvider.notifier).updateConfig(
                      cfg.copyWith(
                        mcVersion: trimmed,
                        javaVersion: recommendedJavaForMcVersion(trimmed),
                      ),
                    );
              },
              decoration: const InputDecoration(
                labelText: 'カスタム MC バージョン入力 (任意)',
                hintText: '例: 1.21.5, 1.8.9, 1.7.10, LATEST',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            const Text('Java バージョン',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: JavaRuntimeVersion.values.map((jv) {
                return ChoiceChip(
                  label: Text(jv.label),
                  selected: cfg.javaVersion == jv,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      ref.read(windowsStudioProvider.notifier).updateConfig(
                            cfg.copyWith(javaVersion: jv),
                          ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _javaPathController,
              onChanged: (_) => _applyTextToConfig(),
              decoration: const InputDecoration(
                labelText: 'java.exe パス (任意)',
                hintText:
                    r'例: java または C:\Program Files\Eclipse Adoptium\...\java.exe',
                isDense: true,
              ),
            ),
            if (cfg.modLoader.supportsMods) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _loaderVerController,
                onChanged: (_) => _applyTextToConfig(),
                decoration: InputDecoration(
                  labelText: '${cfg.modLoader.displayName} ローダーバージョン (任意)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _modrinthController,
                onChanged: (_) => _applyTextToConfig(),
                decoration: const InputDecoration(
                  labelText: 'Modrinth MOD スラッグ (カンマ区切り)',
                  hintText: '例: lithium, ferrite-core, jei',
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  _applyTextToConfig();
                  ref.read(windowsStudioProvider.notifier).prepareWorkspace();
                },
                icon: const Icon(Icons.save_rounded, size: 18),
                label: const Text('構成ファイル生成 (start.bat / user_jvm_args.txt)'),
              ),
            ),
          ],
        ),
      ),
    );

    final consoleCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.terminal_rounded,
                    color: AppColors.primary, size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Windows ローカルコンソール',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
                if (st.pid != null)
                  Text(
                    'PID ${st.pid}',
                    style: AppTheme.consoleStyleWithColor(AppColors.running,
                        fontSize: 11),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 220,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: st.logs.isEmpty
                  ? const Center(
                      child: Text(
                        '「構成ファイル生成」または「ローカル起動」を実行するとログが表示されます',
                        style: TextStyle(
                            fontSize: 11.5, color: AppColors.textMuted),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: st.logs.length,
                      itemBuilder: (_, idx) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          st.logs[idx],
                          style: AppTheme.consoleStyleWithColor(
                              AppColors.textPrimary, fontSize: 11.5),
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cmdController,
                    style: AppTheme.consoleStyleWithColor(AppColors.textPrimary,
                        fontSize: 12),
                    onSubmitted: (v) {
                      ref.read(windowsStudioProvider.notifier).sendCommand(v);
                      _cmdController.clear();
                    },
                    decoration: const InputDecoration(
                      hintText: 'コマンドを送信 (例: list, save-all, stop)',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    ref
                        .read(windowsStudioProvider.notifier)
                        .sendCommand(_cmdController.text);
                    _cmdController.clear();
                  },
                  child: const Text('送信'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final pairingCard = Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(
          color: st.syncedServerId != null
              ? AppColors.running.withValues(alpha: 0.55)
              : AppColors.primary.withValues(alpha: 0.4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.phonelink_rounded,
                    color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'スマホ遠隔操作・外出先連携',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
                if (st.syncedServerId != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.running.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '同期済み',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.running,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              st.syncedServerId != null
                  ? 'スマホ遠隔操作 同期済み: ${st.syncedServerName ?? cfg.serverName}（iOS / Android の「サーバー」タブから起動・停止・コンソール操作ができます）'
                  : 'この構成（RAM・Java・MOD設定）を Go バックエンドへ登録すると、自宅の外からでも Tailscale / Cloudflare Tunnel 経由でスマホから操作できます。',
              style: TextStyle(
                fontSize: 12,
                color: st.syncedServerId != null
                    ? AppColors.running
                    : AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            if (sys.tailscaleIp.isNotEmpty || sys.lanIps.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (sys.tailscaleIp.isNotEmpty)
                    Text(
                      'Tailscale: http://${sys.tailscaleIp}:8080',
                      style: AppTheme.consoleStyleWithColor(AppColors.running,
                          fontSize: 11),
                    ),
                  if (sys.lanIps.isNotEmpty)
                    Text(
                      'LAN: http://${sys.lanIps.first}:8080',
                      style: AppTheme.consoleStyleWithColor(AppColors.accent,
                          fontSize: 11),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _syncing ? null : () => _syncToBackend(),
                  icon: _syncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 18),
                  label: const Text('バックエンドへ登録（スマホ遠隔操作）'),
                ),
                FilledButton.tonalIcon(
                  onPressed:
                      _syncing ? null : () => _syncToBackend(autoStart: true),
                  icon: const Icon(Icons.rocket_launch_rounded, size: 17),
                  label: const Text('登録してすぐ起動'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openPairingDialog(sys),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: const Text('スマホ連携 QR / コード表示'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final portForwardCard = UpnpPortForwardCard(
      serverName: cfg.serverName,
      defaultPort: cfg.port,
      defaultProtocol: 'TCP',
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Windows サーバー構築スタジオ'),
        actions: [
          IconButton(
            tooltip: 'PC情報・Java を再検出',
            onPressed: () =>
                ref.read(windowsStudioProvider.notifier).refreshSystem(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 980;
          if (isWide) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  quickActionBanner,
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            builderCard,
                            const SizedBox(height: 16),
                            ramCard,
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            hardwareCard,
                            const SizedBox(height: 16),
                            portForwardCard,
                            const SizedBox(height: 16),
                            consoleCard,
                            const SizedBox(height: 16),
                            pairingCard,
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              quickActionBanner,
              const SizedBox(height: 14),
              hardwareCard,
              const SizedBox(height: 14),
              ramCard,
              const SizedBox(height: 14),
              builderCard,
              const SizedBox(height: 14),
              portForwardCard,
              const SizedBox(height: 14),
              consoleCard,
              const SizedBox(height: 14),
              pairingCard,
            ],
          );
        },
      ),
    );
  }
}

class _WindowsPairingDialog extends StatefulWidget {
  const _WindowsPairingDialog({required this.systemInfo});

  final WindowsSystemInfo systemInfo;

  @override
  State<_WindowsPairingDialog> createState() => _WindowsPairingDialogState();
}

class _WindowsPairingDialogState extends State<_WindowsPairingDialog> {
  int _mode = 0;
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    final sys = widget.systemInfo;
    final defaultName = sys.hostname.trim().isNotEmpty
        ? '自宅PC (${sys.hostname.trim()})'
        : '自宅 Windows PC';
    _nameController = TextEditingController(text: defaultName);
    if (sys.tailscaleIp.isNotEmpty) {
      _mode = 0;
      _urlController =
          TextEditingController(text: 'http://${sys.tailscaleIp}:8080');
    } else if (sys.lanIps.isNotEmpty) {
      _mode = 1;
      _urlController =
          TextEditingController(text: 'http://${sys.lanIps.first}:8080');
    } else {
      _mode = 0;
      _urlController = TextEditingController(text: 'http://100.x.x.x:8080');
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _selectMode(int mode) {
    final sys = widget.systemInfo;
    setState(() {
      _mode = mode;
      if (mode == 0) {
        _urlController.text = sys.tailscaleIp.isNotEmpty
            ? 'http://${sys.tailscaleIp}:8080'
            : 'http://100.x.x.x:8080';
      } else if (mode == 1) {
        _urlController.text = sys.lanIps.isNotEmpty
            ? 'http://${sys.lanIps.first}:8080'
            : 'http://192.168.1.x:8080';
      } else {
        _urlController.text = 'https://gameforge.example.com';
      }
    });
  }

  HostPairingPayload get _payload {
    final region = switch (_mode) {
      0 => 'tailscale',
      1 => 'home-lan',
      _ => 'cloudflare',
    };
    final tags = switch (_mode) {
      0 => const ['windows', 'tailscale'],
      1 => const ['windows', 'lan'],
      _ => const ['windows', 'tunnel'],
    };
    return HostPairingPayload(
      name: _nameController.text.trim().isEmpty
          ? '自宅 Windows PC'
          : _nameController.text.trim(),
      baseUrl: _urlController.text.trim(),
      region: region,
      tags: tags,
      mode: 'native',
    );
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$labelをコピーしました')));
  }

  @override
  Widget build(BuildContext context) {
    final pairingUri = _payload.toPairingUri();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_2_rounded,
                      color: AppColors.primary, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'スマホ連携 QR / コード',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('外出先 (Tailscale)'),
                    selected: _mode == 0,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _selectMode(0),
                  ),
                  ChoiceChip(
                    label: const Text('自宅 Wi-Fi (LAN)'),
                    selected: _mode == 1,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _selectMode(1),
                  ),
                  ChoiceChip(
                    label: const Text('Cloudflare / カスタム'),
                    selected: _mode == 2,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _selectMode(2),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    labelText: 'スマホに表示するホスト名', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: '接続 URL',
                  hintText: 'http://100.x.x.x:8080',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: QrImageView(
                    data: pairingUri,
                    version: QrVersions.auto,
                    size: 180,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: SelectableText(
                  pairingUri,
                  style: AppTheme.consoleStyleWithColor(AppColors.textPrimary,
                      fontSize: 11),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _copy(pairingUri, '連携コード'),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('連携コードをコピー'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copy(_urlController.text.trim(), 'URL'),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('URL をコピー'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                '手順:\n'
                '1. Windows とスマホに Tailscale を入れて同じアカウントでログイン（ポート開放不要）\n'
                '2. 上の「連携コードをコピー」をスマホへ送る（または QR を読み取る）\n'
                '3. スマホ版 GameForge の「ホスト」→「Windows 連携コードで追加」へ貼り付け',
                style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                    height: 1.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
