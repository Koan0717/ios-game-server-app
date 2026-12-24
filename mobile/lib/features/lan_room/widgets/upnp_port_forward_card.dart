import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/upnp_port_mapper.dart';
import '../../../core/theme/app_theme.dart';
import '../../server_detail/widgets/qr_share_dialog.dart';

/// Reusable UPnP automatic port-forwarding panel with editable port,
/// TCP / UDP / BOTH selection, live SSDP/SOAP diagnostics, CGNAT warnings,
/// and a copyable Windows Defender Firewall inbound-rule command.
class UpnpPortForwardCard extends ConsumerStatefulWidget {
  const UpnpPortForwardCard({
    super.key,
    required this.serverName,
    required this.defaultPort,
    this.defaultProtocol = 'TCP',
    this.showHeader = true,
  });

  final String serverName;
  final int defaultPort;
  final String defaultProtocol;
  final bool showHeader;

  @override
  ConsumerState<UpnpPortForwardCard> createState() =>
      _UpnpPortForwardCardState();
}

class _UpnpPortForwardCardState extends ConsumerState<UpnpPortForwardCard> {
  late final TextEditingController _portController;
  late String _protocol;

  @override
  void initState() {
    super.initState();
    final port = widget.defaultPort > 0 ? widget.defaultPort : 25565;
    _portController = TextEditingController(text: port.toString());
    final upper = widget.defaultProtocol.toUpperCase();
    _protocol = upper == 'UDP' ? 'UDP' : (upper == 'BOTH' ? 'BOTH' : 'TCP');
  }

  @override
  void didUpdateWidget(covariant UpnpPortForwardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.defaultPort != widget.defaultPort && widget.defaultPort > 0) {
      _portController.text = widget.defaultPort.toString();
    }
  }

  @override
  void dispose() {
    _portController.dispose();
    super.dispose();
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$labelをコピーしました'),
          backgroundColor: AppColors.surfaceHigh,
        ),
      );
  }

  Future<void> _mapPort() async {
    final parsed = int.tryParse(_portController.text.trim()) ??
        (widget.defaultPort > 0 ? widget.defaultPort : 25565);
    if (parsed < 1 || parsed > 65535) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ポート番号は 1〜65535 で入力してください')),
      );
      return;
    }
    _portController.text = parsed.toString();
    await ref.read(upnpPortMapperProvider.notifier).mapPort(
          internalPort: parsed,
          externalPort: parsed,
          protocol: _protocol,
          description: 'GameForge ${widget.serverName}',
        );
  }

  @override
  Widget build(BuildContext context) {
    final upnp = ref.watch(upnpPortMapperProvider);
    final isMapped = upnp.isMapped;
    final isWorking = upnp.isWorking;
    final isSupported = upnp.isSupported;
    final isCgnat = upnp.isCgnatOrPrivate;
    final error = upnp.error;
    final publicAddr = upnp.publicAddress;
    final logs = upnp.diagnosticLogs;
    final currentPort = int.tryParse(_portController.text.trim()) ??
        (widget.defaultPort > 0 ? widget.defaultPort : 25565);
    final firewallCmd = UpnpPortMapper.buildWindowsFirewallCommand(
      currentPort.clamp(1, 65535),
      _protocol,
      ruleName: 'GameForge',
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showHeader) ...[
          Row(
            children: [
              const Icon(Icons.router_rounded,
                  color: AppColors.primary, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'ポート開放（UPnP 自動開放 / ファイアウォール）',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
              if (isMapped)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (isCgnat ? AppColors.starting : AppColors.running)
                        .withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isCgnat ? 'CGNAT注意' : '開放済み',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: isCgnat ? AppColors.starting : AppColors.running,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        const Text(
          '自宅 Wi-Fi ルーターが UPnP に対応している場合、外部ポートを自動開放してグローバル IP で直接公開します。サーバー起動前の事前テストにも対応しています。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _portController,
                enabled: !isWorking && !isMapped,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: '開放ポート番号',
                  hintText: '25565',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: DropdownButtonFormField<String>(
                initialValue: _protocol,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'プロトコル',
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'TCP', child: Text('TCP (Java版など)')),
                  DropdownMenuItem(value: 'UDP', child: Text('UDP (統合版など)')),
                  DropdownMenuItem(value: 'BOTH', child: Text('TCP + UDP (両方)')),
                ],
                onChanged: (isWorking || isMapped)
                    ? null
                    : (v) {
                        if (v != null) setState(() => _protocol = v);
                      },
              ),
            ),
          ],
        ),
        if (error != null && error.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (isCgnat ? AppColors.starting : AppColors.error)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: (isCgnat ? AppColors.starting : AppColors.error)
                    .withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              error,
              style: TextStyle(
                color: isCgnat ? AppColors.starting : AppColors.error,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
        ],
        if (isMapped && publicAddr != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: (isCgnat ? AppColors.starting : AppColors.running)
                    .withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Gateway: ${upnp.gatewayName ?? 'Router'}  •  ${upnp.protocol}',
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  publicAddr,
                  style: AppTheme.consoleStyleWithColor(
                    isCgnat ? AppColors.starting : AppColors.running,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(publicAddr, 'グローバルIP'),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('コピー'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => showQrShareDialog(
                          context,
                          title: '${widget.serverName} (UPnP)',
                          connectAddress: publicAddr,
                          protocol: upnp.protocol,
                          subtitle: 'ルーター自動開放経由で接続',
                        ),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                        label: const Text('QR共有'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: isMapped
              ? OutlinedButton.icon(
                  onPressed: () =>
                      ref.read(upnpPortMapperProvider.notifier).unmapPort(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                  ),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('開放を解除'),
                )
              : FilledButton.icon(
                  onPressed: (!isSupported || isWorking) ? null : _mapPort,
                  icon: isWorking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.router_rounded, size: 18),
                  label: Text(isWorking ? 'ルーター探索中…' : 'ルーター自動開放 (UPnP)'),
                ),
        ),
        if (logs.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'UPnP 診断ログ',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                ...logs.map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '• $line',
                      style: AppTheme.consoleStyleWithColor(
                        AppColors.textSecondary,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.shield_outlined,
                      size: 15, color: AppColors.primary),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Windows ファイアウォール許可コマンド (管理者で実行)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _copy(firewallCmd, 'ファイアウォール許可コマンド'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 13),
                    label: const Text('コピー', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SelectableText(
                firewallCmd,
                style: AppTheme.consoleStyleWithColor(
                  AppColors.textPrimary,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (!widget.showHeader) return content;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: content,
      ),
    );
  }
}
