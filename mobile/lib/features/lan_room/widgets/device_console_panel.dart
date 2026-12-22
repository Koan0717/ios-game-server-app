import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';

/// Interactive terminal console for the on-device standalone server
/// (works on both Android & iOS across LAN Room, Minecraft Java, and Bedrock).
class DeviceConsolePanel extends ConsumerStatefulWidget {
  const DeviceConsolePanel({super.key});

  @override
  ConsumerState<DeviceConsolePanel> createState() => _DeviceConsolePanelState();
}

class _DeviceConsolePanelState extends ConsumerState<DeviceConsolePanel> {
  final TextEditingController _cmdController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  int _historyIndex = -1;
  int _lastLogCount = 0;

  static const List<String> _quickCommands = [
    'help',
    'status',
    'list',
    'ip',
    'say Hello!',
    'whitelist list',
  ];

  @override
  void dispose() {
    _cmdController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _submit([String? explicit]) async {
    final text = (explicit ?? _cmdController.text).trim();
    if (text.isEmpty) return;
    if (explicit == null) _cmdController.clear();
    _historyIndex = -1;
    await ref.read(deviceConsoleProvider.notifier).executeCommand(text);
  }

  void _historyPrev(List<String> history) {
    if (history.isEmpty) return;
    final nextIdx =
        _historyIndex < 0 ? history.length - 1 : (_historyIndex - 1).clamp(0, history.length - 1);
    setState(() {
      _historyIndex = nextIdx;
      _cmdController.text = history[nextIdx];
      _cmdController.selection = TextSelection.collapsed(
        offset: _cmdController.text.length,
      );
    });
  }

  void _historyNext(List<String> history) {
    if (history.isEmpty || _historyIndex < 0) return;
    if (_historyIndex >= history.length - 1) {
      setState(() {
        _historyIndex = -1;
        _cmdController.clear();
      });
      return;
    }
    final nextIdx = _historyIndex + 1;
    setState(() {
      _historyIndex = nextIdx;
      _cmdController.text = history[nextIdx];
      _cmdController.selection = TextSelection.collapsed(
        offset: _cmdController.text.length,
      );
    });
  }

  void _copyAllLogs() {
    final logs = ref.read(deviceConsoleProvider).logs;
    final fmt = DateFormat('HH:mm:ss');
    final text = logs
        .map(
          (l) => '[${fmt.format(l.timestamp.toLocal())}] [${l.level.toUpperCase()}] ${l.message}',
        )
        .join('\n');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('端末コンソールログをコピーしました'),
          backgroundColor: AppColors.surfaceHigh,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final consoleState = ref.watch(deviceConsoleProvider);
    final timeFmt = DateFormat('HH:mm:ss');

    if (consoleState.logs.length != _lastLogCount) {
      _lastLogCount = consoleState.logs.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      });
    }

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
              const Icon(
                Icons.terminal_rounded,
                color: AppColors.primary,
                size: 19,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '端末サーバー コンソール',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              IconButton(
                onPressed: _copyAllLogs,
                tooltip: 'ログコピー',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.copy_rounded,
                  size: 17,
                  color: AppColors.textSecondary,
                ),
              ),
              IconButton(
                onPressed: () =>
                    ref.read(deviceConsoleProvider.notifier).clear(),
                tooltip: 'クリア',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_sweep_outlined,
                  size: 19,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 200,
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(10),
              itemCount: consoleState.logs.length,
              itemBuilder: (_, idx) {
                final entry = consoleState.logs[idx];
                final levelColor = AppColors.logLevelColor(entry.level);
                final ts = timeFmt.format(entry.timestamp.toLocal());
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '[$ts] ',
                          style: AppTheme.consoleStyleWithColor(
                            AppColors.textMuted,
                            fontSize: 11,
                          ),
                        ),
                        TextSpan(
                          text: '${entry.level.toUpperCase()} ',
                          style: AppTheme.consoleStyleWithColor(
                            levelColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(
                          text: entry.message,
                          style: AppTheme.consoleStyleWithColor(
                            AppColors.textPrimary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _quickCommands
                  .map(
                    (cmd) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        label: Text(
                          cmd,
                          style: AppTheme.consoleStyleWithColor(
                            AppColors.textPrimary,
                            fontSize: 11,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _submit(cmd),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cmdController,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.textPrimary,
                    fontSize: 12,
                  ),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: 'コマンドを入力 (例: help, status, motd ...)',
                    hintStyle: const TextStyle(fontSize: 11.5),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '前のコマンド',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          onPressed: () => _historyPrev(consoleState.history),
                          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 18),
                        ),
                        IconButton(
                          tooltip: '次のコマンド',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          onPressed: () => _historyNext(consoleState.history),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                onPressed: _submit,
                child: const Text('実行', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
