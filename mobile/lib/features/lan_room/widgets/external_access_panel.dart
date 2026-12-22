import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../server_detail/widgets/qr_share_dialog.dart';

/// Reusable panel exposing an active on-device server to the internet via
/// Reverse Tunnel Relay (4G/5G/CGNAT friendly), router UPnP, or Termux guide.
class ExternalAccessPanel extends ConsumerStatefulWidget {
  const ExternalAccessPanel({
    super.key,
    required this.serverRunning,
    required this.serverName,
    required this.localPort,
    required this.protocol,
    this.roomCode = '',
    this.enableTcp = false,
  });

  final bool serverRunning;
  final String serverName;
  final int localPort;
  final String protocol;
  final String roomCode;
  final bool enableTcp;

  @override
  ConsumerState<ExternalAccessPanel> createState() =>
      _ExternalAccessPanelState();
}

class _ExternalAccessPanelState extends ConsumerState<ExternalAccessPanel> {
  static const String _termuxSnippet =
      'pkg update && pkg install openjdk-21 tmux -y\n'
      'mkdir -p ~/mc && cd ~/mc\n'
      '# PaperMC の jar を配置して起動\n'
      'java -Xms1G -Xmx2G -jar paper.jar --nogui';

  late final TextEditingController _relayUrlController;
  int _selectedMode = 0; // 0: relay, 1: upnp, 2: termux

  @override
  void initState() {
    super.initState();
    _relayUrlController = TextEditingController(
      text: ref.read(activeBaseUrlProvider),
    );
  }

  @override
  void dispose() {
    _relayUrlController.dispose();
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

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _startTunnel() async {
    final relayUrl = _relayUrlController.text.trim();
    if (relayUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('リレーURLを入力してください')),
      );
      return;
    }
    if (!widget.serverRunning || widget.localPort <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先に上の端末サーバーを起動してください')),
      );
      return;
    }

    await ref.read(externalTunnelProvider.notifier).connect(
      relayBaseUrl: relayUrl,
      serverName: widget.serverName,
      protocol: widget.protocol,
      localPort: widget.localPort,
      roomCode: widget.roomCode,
      enableTcp: widget.enableTcp,
    );
  }

  Future<void> _mapUpnp() async {
    if (!widget.serverRunning || widget.localPort <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先に上の端末サーバーを起動してください')),
      );
      return;
    }
    await ref.read(upnpPortMapperProvider.notifier).mapPort(
      internalPort: widget.localPort,
      externalPort: widget.localPort,
      protocol: widget.protocol.toUpperCase() == 'UDP' ? 'UDP' : 'TCP',
      description: 'GameForge ${widget.serverName}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final tunnel = ref.watch(externalTunnelProvider);
    final upnp = ref.watch(upnpPortMapperProvider);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(
          color: (tunnel.isConnected || upnp.isMapped)
              ? AppColors.running.withValues(alpha: 0.55)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.public_rounded,
                color: AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '外部接続（インターネット公開）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (tunnel.isConnected || upnp.isMapped)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.running.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: AppColors.running.withValues(alpha: 0.5),
                    ),
                  ),
                  child: const Text(
                    '公開中',
                    style: TextStyle(
                      color: AppColors.running,
                      fontSize: 11,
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
            children: [
              ChoiceChip(
                label: const Text('リレートンネル'),
                selected: _selectedMode == 0,
                onSelected: (_) => setState(() => _selectedMode = 0),
                visualDensity: VisualDensity.compact,
              ),
              ChoiceChip(
                label: const Text('UPnP 自動開放'),
                selected: _selectedMode == 1,
                onSelected: (_) => setState(() => _selectedMode = 1),
                visualDensity: VisualDensity.compact,
              ),
              ChoiceChip(
                label: const Text('Termux フル版'),
                selected: _selectedMode == 2,
                onSelected: (_) => setState(() => _selectedMode = 2),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_selectedMode == 0) _buildRelaySection(tunnel),
          if (_selectedMode == 1) _buildUpnpSection(upnp),
          if (_selectedMode == 2) _buildTermuxSection(),
        ],
      ),
    );
  }

  Widget _buildRelaySection(dynamic tunnel) {
    final isConnected = tunnel.isConnected as bool;
    final isConnecting = tunnel.isConnecting as bool;
    final isSupported = tunnel.isSupported as bool;
    final error = tunnel.error as String?;
    final publicAddr = tunnel.primaryPublicAddress as String?;
    final publicTcpAddr = tunnel.publicTcpAddr as String?;
    final publicWsUrl = tunnel.publicWsUrl as String?;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '4G/5G・CGNAT・マンション回線でもポート開放不要。GameForge バックエンド経由で外部プレイヤーから接続できます。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _relayUrlController,
          enabled: !isConnected && !isConnecting && isSupported,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(
            labelText: 'リレーURL（GameForge バックエンド）',
            hintText: 'https://your-vps.example.com',
            prefixIcon: Icon(Icons.cloud_outlined, size: 18),
            isDense: true,
          ),
        ),
        if (error != null && error.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.error.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              error,
              style: const TextStyle(
                color: AppColors.error,
                fontSize: 12,
              ),
            ),
          ),
        ],
        if (isConnected && publicAddr != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.running.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  publicTcpAddr != null && publicTcpAddr.isNotEmpty
                      ? '外部公開 TCP アドレス'
                      : '外部公開 WebSocket URL',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  publicAddr,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.running,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (publicTcpAddr != null &&
                    publicTcpAddr.isNotEmpty &&
                    publicWsUrl != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'WS: $publicWsUrl',
                    style: AppTheme.consoleStyleWithColor(
                      AppColors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      '外部接続: ${tunnel.connectedClients} 件',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      '転送量: ${_formatBytes(tunnel.bytesTransferred as int)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(publicAddr, '外部公開アドレス'),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('コピー'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => showQrShareDialog(
                          context,
                          title: '${widget.serverName} (外部公開)',
                          connectAddress: publicAddr,
                          protocol: widget.protocol,
                          roomCode: widget.roomCode.isEmpty
                              ? null
                              : widget.roomCode,
                          subtitle: '外部ネットワークから接続できます',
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
          child: isConnected
              ? OutlinedButton.icon(
                  onPressed: () =>
                      ref.read(externalTunnelProvider.notifier).disconnect(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                  ),
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                  label: const Text('トンネルを切断'),
                )
              : FilledButton.icon(
                  onPressed: (!isSupported || isConnecting) ? null : _startTunnel,
                  icon: isConnecting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text(
                    isConnecting ? '接続中…' : '外部公開トンネルを開始',
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildUpnpSection(dynamic upnp) {
    final isMapped = upnp.isMapped as bool;
    final isWorking = upnp.isWorking as bool;
    final isSupported = upnp.isSupported as bool;
    final error = upnp.error as String?;
    final publicAddr = upnp.publicAddress as String?;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '自宅 Wi-Fi ルーターが UPnP に対応している場合、外部ポートを自動開放してグローバル IP で直接公開します。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        if (error != null && error.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.starting.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.starting.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              error,
              style: const TextStyle(
                color: AppColors.starting,
                fontSize: 12,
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
                color: AppColors.running.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Gateway: ${upnp.gatewayName ?? 'Router'}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  publicAddr,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.running,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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
                          protocol: upnp.protocol as String,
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
                  onPressed: (!isSupported || isWorking) ? null : _mapUpnp,
                  icon: isWorking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.router_rounded, size: 18),
                  label: Text(
                    isWorking ? 'ルーター探索中…' : 'ルーター自動開放 (UPnP)',
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildTermuxSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Android 単体で本格的な PaperMC / PocketMine-MP を動かしたい場合は、Termux 上で Java サーバーを起動し、本アプリの「リレートンネル」または playit.gg で外部公開できます。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: SelectableText(
            _termuxSnippet,
            style: AppTheme.consoleStyleWithColor(
              AppColors.textPrimary,
              fontSize: 11,
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _copy(_termuxSnippet, 'Termux コマンド'),
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('セットアップコマンドをコピー'),
          ),
        ),
      ],
    );
  }
}
