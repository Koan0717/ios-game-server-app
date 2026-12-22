import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/minecraft_presets.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/external_endpoint_monitor.dart';
import '../../../core/theme/app_theme.dart';
import '../../server_detail/widgets/qr_share_dialog.dart';
import '../../wizard/create_server_wizard_screen.dart';
import 'mobile_setup_guide_sheet.dart';

/// Reusable panel exposing an active on-device server to the internet via
/// playit.gg / Tailscale status monitoring, Reverse Tunnel Relay, UPnP, or Termux / MOD PC.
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
  late final TextEditingController _relayUrlController;
  // 0: playit/external monitor, 1: relay, 2: upnp, 3: termux (Android) / MOD PC (iOS)
  int _selectedMode = 0;

  MinecraftModLoader _termuxLoader = MinecraftModLoader.forge;
  JavaRuntimeVersion _termuxJava = JavaRuntimeVersion.java21;
  String _termuxMcVersion = '1.21.1';
  bool _termuxShowAllVersions = false;
  int _termuxMaxMb = 2048;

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

  Future<void> _openAddEndpointDialog(String? tailscaleIp) async {
    final result = await showDialog<
        ({
          ExternalProviderType provider,
          String label,
          String address,
          String protocol,
        })>(
      context: context,
      builder: (_) => _AddEndpointDialog(
        defaultTailscaleIp: tailscaleIp,
        defaultPort: widget.localPort > 0 ? widget.localPort : 25565,
      ),
    );
    if (result == null || !mounted) return;
    await ref.read(externalEndpointsProvider.notifier).addEndpoint(
          provider: result.provider,
          label: result.label,
          address: result.address,
          protocol: result.protocol,
        );
  }

  Color _endpointStatusColor(ExternalEndpointStatus status) {
    switch (status) {
      case ExternalEndpointStatus.online:
        return AppColors.running;
      case ExternalEndpointStatus.checking:
        return AppColors.starting;
      case ExternalEndpointStatus.offline:
        return AppColors.error;
      case ExternalEndpointStatus.unsupported:
        return AppColors.accent;
      case ExternalEndpointStatus.unknown:
        return AppColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tunnel = ref.watch(externalTunnelProvider);
    final upnp = ref.watch(upnpPortMapperProvider);
    final extState = ref.watch(externalEndpointsProvider);
    final caps = ref.watch(deviceTelemetryProvider);
    final isIos = caps.isIos;
    final anyOnline =
        tunnel.isConnected || upnp.isMapped || extState.onlineCount > 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(
          color: anyOnline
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
              if (anyOnline)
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
                    '接続OK',
                    style: TextStyle(
                      color: AppColors.running,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => showMobileSetupGuideSheet(context),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.primary,
                side: BorderSide(
                  color: AppColors.primary.withValues(alpha: 0.45),
                ),
              ),
              icon: const Icon(Icons.menu_book_rounded, size: 16),
              label: const Text(
                'スマホだけで公開する手順を見る',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('playit.gg / 外部連携'),
                selected: _selectedMode == 0,
                onSelected: (_) => setState(() => _selectedMode = 0),
                visualDensity: VisualDensity.compact,
              ),
              ChoiceChip(
                label: const Text('リレートンネル'),
                selected: _selectedMode == 1,
                onSelected: (_) => setState(() => _selectedMode = 1),
                visualDensity: VisualDensity.compact,
              ),
              ChoiceChip(
                label: const Text('UPnP 自動開放'),
                selected: _selectedMode == 2,
                onSelected: (_) => setState(() => _selectedMode = 2),
                visualDensity: VisualDensity.compact,
              ),
              ChoiceChip(
                label: Text(isIos ? 'MOD / PC連携' : 'Termux フル版'),
                selected: _selectedMode == 3,
                onSelected: (_) => setState(() => _selectedMode = 3),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_selectedMode == 0) _buildExternalMonitorSection(extState),
          if (_selectedMode == 1) _buildRelaySection(tunnel),
          if (_selectedMode == 2) _buildUpnpSection(upnp),
          if (_selectedMode == 3)
            (isIos ? _buildIosModPcSection() : _buildTermuxSection()),
        ],
      ),
    );
  }

  Widget _buildExternalMonitorSection(ExternalEndpointsState extState) {
    final tsIp = extState.tailscaleIp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Live Tailscale VPN detection strip
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: tsIp != null
                  ? AppColors.running.withValues(alpha: 0.45)
                  : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.vpn_lock_rounded,
                size: 16,
                color: tsIp != null ? AppColors.running : AppColors.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tsIp != null
                      ? 'Tailscale 接続中: $tsIp'
                      : 'Tailscale 未検出（アプリONで自動検出）',
                  style: TextStyle(
                    fontSize: 12,
                    color: tsIp != null
                        ? AppColors.running
                        : AppColors.textSecondary,
                    fontWeight:
                        tsIp != null ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (tsIp != null)
                TextButton(
                  onPressed: () => _copy(tsIp, 'Tailscale IP'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('コピー', style: TextStyle(fontSize: 11.5)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Toolbar buttons
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _openAddEndpointDialog(tsIp),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.add_link_rounded, size: 17),
                label: const Text('外部アドレス登録', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: extState.isCheckingAll
                  ? null
                  : () =>
                      ref.read(externalEndpointsProvider.notifier).checkAll(),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              icon: extState.isCheckingAll
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded, size: 16),
              label: const Text('すべて確認', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (extState.endpoints.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: const Text(
              'playit.gg や Tailscale で発行された公開アドレスを登録すると、接続状況（接続OK / 未接続）・応答速度（ms）・QR共有をまとめて管理できます。',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
          )
        else
          ...extState.endpoints.map((ep) {
            final color = _endpointStatusColor(ep.status);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: ep.status == ExternalEndpointStatus.online
                        ? AppColors.running.withValues(alpha: 0.45)
                        : ep.status == ExternalEndpointStatus.offline
                            ? AppColors.error.withValues(alpha: 0.45)
                            : AppColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceHigh,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Text(
                                  ep.provider.label,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                ep.protocolLabel,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  ep.latencyMs != null &&
                                          ep.status ==
                                              ExternalEndpointStatus.online
                                      ? '${ep.status.label} ${ep.latencyMs}ms'
                                      : ep.status.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: color,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      ep.label,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      ep.address,
                      style: AppTheme.consoleStyleWithColor(
                        AppColors.textPrimary,
                        fontSize: 11.5,
                      ),
                    ),
                    if (ep.detail != null && ep.detail!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        ep.detail!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.running,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (ep.error != null && ep.error!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        ep.error!,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ep.status == ExternalEndpointStatus.unsupported
                              ? AppColors.accent
                              : AppColors.error,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed: ep.status ==
                                  ExternalEndpointStatus.checking
                              ? null
                              : () => ref
                                  .read(externalEndpointsProvider.notifier)
                                  .checkEndpoint(ep.id),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          icon: const Icon(Icons.network_ping_rounded, size: 15),
                          label: const Text('確認', style: TextStyle(fontSize: 11.5)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _copy(ep.address, ep.provider.label),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: const Text('コピー', style: TextStyle(fontSize: 11.5)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => showQrShareDialog(
                            context,
                            title: ep.label,
                            connectAddress: ep.address,
                            protocol: ep.protocolLabel,
                            subtitle: '${ep.provider.label} 経由で外部接続',
                          ),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          icon: const Icon(Icons.qr_code_2_rounded, size: 15),
                          label: const Text('QR', style: TextStyle(fontSize: 11.5)),
                        ),
                        IconButton(
                          tooltip: '削除',
                          onPressed: () => ref
                              .read(externalEndpointsProvider.notifier)
                              .removeEndpoint(ep.id),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppColors.error,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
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

  Widget _buildIosModPcSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'iOS は OS のセキュリティ制限により、アプリ内での JVM（Forge / NeoForge / Java サーバー本体）直接実行が制限されています。\n'
          '代わりに、Windows 版 GameForge / 自宅 PC / VPS に MOD サーバーを作成して、この iPhone から遠隔操作・コンソール管理・playit.gg 公開できます。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CreateServerWizardScreen(),
                ),
              );
            },
            icon: const Icon(Icons.extension_rounded, size: 18),
            label: const Text('Java / MOD サーバーを作成 (PC / VPS)'),
          ),
        ),
      ],
    );
  }

  Widget _buildTermuxSection() {
    final minMb = (_termuxMaxMb / 2).round().clamp(512, _termuxMaxMb);
    final script = buildTermuxModScript(
      loader: _termuxLoader,
      javaVersion: _termuxJava,
      mcVersion: _termuxMcVersion,
      minMb: minMb,
      maxMb: _termuxMaxMb,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Android 単体で本格的な PaperMC / Forge / NeoForge / Fabric を動かす場合、下の条件を選ぶと Termux 用セットアップコマンドが自動生成されます。',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'MOD ローダー / 種別',
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            MinecraftModLoader.paper,
            MinecraftModLoader.forge,
            MinecraftModLoader.neoforge,
            MinecraftModLoader.fabric,
            MinecraftModLoader.vanilla,
          ].map((loader) {
            return ChoiceChip(
              label: Text(loader.displayName, style: const TextStyle(fontSize: 11.5)),
              selected: _termuxLoader == loader,
              onSelected: (_) => setState(() => _termuxLoader = loader),
              visualDensity: VisualDensity.compact,
            );
          }).toList(),
        ),
        const SizedBox(height: 6),
        const Text(
          'MC バージョン（Java 自動連動）',
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ...(_termuxShowAllVersions
                    ? kMinecraftVersionPresets
                    : kMinecraftPopularVersions)
                .map((v) {
              return ChoiceChip(
                label: Text(v, style: const TextStyle(fontSize: 11.5)),
                selected: _termuxMcVersion == v,
                onSelected: (_) => setState(() {
                  _termuxMcVersion = v;
                  _termuxJava = recommendedJavaForMcVersion(v);
                }),
                visualDensity: VisualDensity.compact,
              );
            }),
            ActionChip(
              label: Text(
                _termuxShowAllVersions ? '折りたたむ' : 'すべて表示 (${kMinecraftVersionPresets.length})',
                style: const TextStyle(fontSize: 11.5),
              ),
              onPressed: () =>
                  setState(() => _termuxShowAllVersions = !_termuxShowAllVersions),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Java バージョン / RAM',
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ...JavaRuntimeVersion.values.map((jv) {
              return ChoiceChip(
                label: Text(jv.label, style: const TextStyle(fontSize: 11.5)),
                selected: _termuxJava == jv,
                onSelected: (_) => setState(() => _termuxJava = jv),
                visualDensity: VisualDensity.compact,
              );
            }),
            ...[1024, 2048, 3072, 4096].map((mb) {
              return ChoiceChip(
                label: Text('${mb ~/ 1024}GB', style: const TextStyle(fontSize: 11.5)),
                selected: _termuxMaxMb == mb,
                onSelected: (_) => setState(() => _termuxMaxMb = mb),
                visualDensity: VisualDensity.compact,
              );
            }),
          ],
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
            script,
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
            onPressed: () => _copy(script, 'Termux コマンド'),
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('セットアップコマンドをコピー'),
          ),
        ),
      ],
    );
  }
}

class _AddEndpointDialog extends StatefulWidget {
  const _AddEndpointDialog({
    this.defaultTailscaleIp,
    required this.defaultPort,
  });

  final String? defaultTailscaleIp;
  final int defaultPort;

  @override
  State<_AddEndpointDialog> createState() => _AddEndpointDialogState();
}

class _AddEndpointDialogState extends State<_AddEndpointDialog> {
  final _labelController = TextEditingController();
  final _addressController = TextEditingController();
  ExternalProviderType _provider = ExternalProviderType.playit;
  String _protocol = 'mc-java';

  @override
  void initState() {
    super.initState();
    _addressController.text = '';
  }

  @override
  void dispose() {
    _labelController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  void _fillExample() {
    setState(() {
      switch (_provider) {
        case ExternalProviderType.playit:
          _labelController.text = 'playit.gg 公開トンネル';
          _addressController.text = 'your-tunnel.gl.joinmc.link:${widget.defaultPort}';
          break;
        case ExternalProviderType.tailscale:
          final ip = widget.defaultTailscaleIp ?? '100.80.12.34';
          _labelController.text = 'Tailscale VPN';
          _addressController.text = '$ip:${widget.defaultPort}';
          break;
        case ExternalProviderType.cloudflare:
          _labelController.text = 'Cloudflare Tunnel';
          _addressController.text = 'https://game.example.com';
          _protocol = 'http';
          break;
        case ExternalProviderType.custom:
          _labelController.text = 'カスタム外部ホスト';
          _addressController.text = '0.tcp.ngrok.io:12345';
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('外部接続アドレスを登録'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'サービス種別',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: ExternalProviderType.values
                  .map(
                    (p) => ChoiceChip(
                      label: Text(p.label, style: const TextStyle(fontSize: 12)),
                      selected: _provider == p,
                      onSelected: (_) => setState(() => _provider = p),
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _protocol,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'プロトコル（疎通確認方式）',
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(value: 'mc-java', child: Text('Minecraft Java (TCP SLP)', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'mc-bedrock', child: Text('Minecraft 統合版 (UDP RakNet)', overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 'tcp', child: Text('TCP 一般')),
                DropdownMenuItem(value: 'udp', child: Text('UDP 一般')),
                DropdownMenuItem(value: 'http', child: Text('HTTP / HTTPS')),
                DropdownMenuItem(value: 'ws', child: Text('WebSocket (WS / WSS)')),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _protocol = v);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _labelController,
              decoration: const InputDecoration(
                labelText: '表示名',
                hintText: '例: フレンド用マイクラ',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _addressController,
              decoration: const InputDecoration(
                labelText: '公開アドレス / URL',
                hintText: '例: xxx.gl.joinmc.link:12345',
                isDense: true,
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _fillExample,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                label: const Text('入力例を自動入力', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: () {
            final addr = _addressController.text.trim();
            if (addr.isEmpty) return;
            Navigator.of(context).pop((
              provider: _provider,
              label: _labelController.text.trim(),
              address: addr,
              protocol: _protocol,
            ));
          },
          child: const Text('登録して確認'),
        ),
      ],
    );
  }
}
