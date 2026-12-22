import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/minecraft_presets.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/local_lan_server.dart';
import '../../core/services/standalone_game_server.dart';
import '../../core/theme/app_theme.dart';
import '../server_detail/widgets/qr_share_dialog.dart';
import 'widgets/device_console_panel.dart';
import 'widgets/device_telemetry_card.dart';
import 'widgets/external_access_panel.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

/// On-device local LAN game room server manager (real HTTP+WS server on IO platforms).
class LanRoomScreen extends ConsumerStatefulWidget {
  const LanRoomScreen({super.key});

  @override
  ConsumerState<LanRoomScreen> createState() => _LanRoomScreenState();
}

class _LanRoomScreenState extends ConsumerState<LanRoomScreen> {
  final TextEditingController _roomNameController = TextEditingController(
    text: '週末パーティールーム',
  );
  final TextEditingController _hostNameController = TextEditingController(
    text: 'Host',
  );
  final TextEditingController _portController = TextEditingController(
    text: '19135',
  );
  final TextEditingController _chatController = TextEditingController();
  final ScrollController _chatScrollController = ScrollController();

  final TextEditingController _mcMotdController = TextEditingController(
    text: 'GameForge Android Server',
  );
  final TextEditingController _mcPortController = TextEditingController(
    text: '25565',
  );
  final TextEditingController _mcMaxPlayersController = TextEditingController(
    text: '10',
  );

  StandaloneEngineType _selectedEngine = StandaloneEngineType.lanRoom;
  MinecraftModLoader _mcLoader = MinecraftModLoader.vanilla;
  String _mcVersion = '1.21.4';
  JavaRuntimeVersion _mcJavaVersion = JavaRuntimeVersion.java21;
  bool _showAllMcVersions = false;

  final List<LanLoopbackPlayer> _loopbackPlayers = [];
  int _testBotCounter = 1;
  bool _busy = false;
  int _lastMessageCount = 0;

  @override
  void dispose() {
    _closeLoopbackPlayers();
    _roomNameController.dispose();
    _hostNameController.dispose();
    _portController.dispose();
    _chatController.dispose();
    _chatScrollController.dispose();
    _mcMotdController.dispose();
    _mcPortController.dispose();
    _mcMaxPlayersController.dispose();
    super.dispose();
  }

  void _closeLoopbackPlayers() {
    for (final bot in _loopbackPlayers) {
      bot.close();
    }
    _loopbackPlayers.clear();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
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

  Future<void> _startRoom() async {
    final serverName = _roomNameController.text.trim();
    if (serverName.isEmpty) {
      _showSnack('ルーム名を入力してください', isError: true);
      return;
    }
    final portText = _portController.text.trim();
    final port = portText.isEmpty ? 0 : int.tryParse(portText);
    if (port == null || port < 0 || port > 65535 || (port > 0 && port < 1024)) {
      _showSnack('ポート番号は 0 または 1024〜65535 で指定してください', isError: true);
      return;
    }
    final hostName = _hostNameController.text.trim().isEmpty
        ? 'Host'
        : _hostNameController.text.trim();

    setState(() => _busy = true);
    try {
      final next = await ref.read(localLanServerProvider.notifier).startRoom(
        serverName: serverName,
        hostName: hostName,
        port: port,
      );
      if (mounted && next.isRunning) {
        _showSnack('ルーム「${next.serverName}」を開設しました (コード: ${next.roomCode})');
      }
    } catch (e) {
      _showSnack('ルーム起動に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopRoom() async {
    setState(() => _busy = true);
    try {
      _closeLoopbackPlayers();
      await ref.read(localLanServerProvider.notifier).stopRoom();
      _showSnack('LANルームを停止しました');
    } catch (e) {
      _showSnack('停止に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addTestPlayer() async {
    if (_busy) return;
    setState(() => _busy = true);
    final botName = 'TestBot-${_testBotCounter++}';
    try {
      final bot = await ref
          .read(localLanServerProvider.notifier)
          .connectLoopbackTestPlayer(botName);
      _loopbackPlayers.add(bot);
      _showSnack('$botName がループバック接続で参加しました');
    } catch (e) {
      _showSnack('テストプレイヤー参加に失敗しました: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendChat() async {
    final text = _chatController.text.trim();
    if (text.isEmpty) return;
    _chatController.clear();
    final sender = _hostNameController.text.trim().isEmpty
        ? 'Host'
        : _hostNameController.text.trim();
    try {
      await ref.read(localLanServerProvider.notifier).sendChat(sender, text);
    } catch (e) {
      _showSnack('チャット送信に失敗しました: $e', isError: true);
    }
  }

  void _selectEngine(StandaloneEngineType next) {
    if (_selectedEngine == next) return;
    setState(() {
      _selectedEngine = next;
      if (next == StandaloneEngineType.minecraftJava &&
          _mcPortController.text.trim() == '19132') {
        _mcPortController.text = '25565';
      } else if (next == StandaloneEngineType.minecraftBedrock &&
          _mcPortController.text.trim() == '25565') {
        _mcPortController.text = '19132';
      }
    });
  }

  Future<void> _startStandaloneMc() async {
    final motd = _mcMotdController.text.trim().isEmpty
        ? 'GameForge Android Server'
        : _mcMotdController.text.trim();
    final port = int.tryParse(_mcPortController.text.trim());
    if (port == null || port < 0 || port > 65535 || (port > 0 && port < 1024)) {
      _showSnack('ポート番号は 0 または 1024〜65535 で指定してください', isError: true);
      return;
    }
    final maxPlayers = int.tryParse(_mcMaxPlayersController.text.trim()) ?? 10;

    setState(() => _busy = true);
    try {
      final res = await ref
          .read(standaloneGameServerProvider.notifier)
          .startServer(
            engineType: _selectedEngine,
            serverName: _selectedEngine == StandaloneEngineType.minecraftJava
                ? 'Minecraft Java (端末)'
                : 'Minecraft 統合版 (端末)',
            motd: motd,
            port: port,
            maxPlayers: maxPlayers.clamp(1, 200),
            mcVersion: _mcVersion,
            modLoader: _mcLoader.envValue,
            javaVersion: _mcJavaVersion.majorVersion,
          );
      if (mounted && res.isRunning) {
        _showSnack('端末サーバーを起動しました (${res.connectAddress})');
      }
    } catch (e) {
      _showSnack('端末サーバー起動失敗: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopStandaloneMc() async {
    setState(() => _busy = true);
    try {
      await ref.read(standaloneGameServerProvider.notifier).stopServer();
      _showSnack('端末サーバーを停止しました');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _roomStateLabel(LanRoomState room) {
    if (!room.isSupported) return '非対応';
    if (!room.isRunning) return room.state == 'error' ? 'エラー' : '停止中';
    if (room.state == 'in_game') return 'ゲーム中';
    return '待機中';
  }

  Color _roomStateColor(LanRoomState room) {
    if (!room.isSupported) return AppColors.textMuted;
    if (!room.isRunning) {
      return room.state == 'error' ? AppColors.error : AppColors.stopped;
    }
    if (room.state == 'in_game') return AppColors.accent;
    return AppColors.running;
  }

  @override
  Widget build(BuildContext context) {
    final roomState = ref.watch(localLanServerProvider);
    final mcState = ref.watch(standaloneGameServerProvider);
    final telemetry = ref.watch(deviceTelemetryProvider);
    final isLanEngine = _selectedEngine == StandaloneEngineType.lanRoom;

    final badgeColor = isLanEngine
        ? _roomStateColor(roomState)
        : (mcState.isSupported
            ? (mcState.isRunning
                ? AppColors.running
                : (mcState.error != null ? AppColors.error : AppColors.stopped))
            : AppColors.textMuted);
    final badgeLabel = isLanEngine
        ? _roomStateLabel(roomState)
        : (mcState.isSupported
            ? (mcState.isRunning
                ? '稼働中'
                : (mcState.error != null ? 'エラー' : '停止中'))
            : '非対応');

    if (roomState.messages.length != _lastMessageCount) {
      _lastMessageCount = roomState.messages.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_chatScrollController.hasClients) return;
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
        );
      });
    }

    final activeTunnelRunning = isLanEngine ? roomState.isRunning : mcState.isRunning;
    final activeTunnelName = isLanEngine ? roomState.serverName : mcState.serverName;
    final activeTunnelPort = isLanEngine ? roomState.port : mcState.port;
    final activeTunnelProto = isLanEngine ? 'ws' : mcState.protocol;
    final activeTunnelRoomCode = isLanEngine ? roomState.roomCode : '';
    final activeTunnelEnableTcp =
        !isLanEngine && _selectedEngine == StandaloneEngineType.minecraftJava;

    return Scaffold(
      appBar: AppBar(
        title: const Text('LANルームサーバー'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: badgeColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      badgeLabel,
                      style: TextStyle(
                        color: badgeColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          // Android / iOS standalone hosting protection & hardware telemetry card
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DeviceTelemetryCard(
              caps: telemetry,
              serverActive: roomState.isRunning || mcState.isRunning,
              onRefresh: () =>
                  ref.read(deviceTelemetryProvider.notifier).refresh(),
              onToggleKeepAwake: (enabled) => ref
                  .read(deviceTelemetryProvider.notifier)
                  .setKeepAwake(enabled),
            ),
          ),

          // Engine selector chips
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('LANルーム (WS)'),
                  selected: _selectedEngine == StandaloneEngineType.lanRoom,
                  onSelected: (_) => _selectEngine(StandaloneEngineType.lanRoom),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Minecraft Java (TCP)'),
                  selected:
                      _selectedEngine == StandaloneEngineType.minecraftJava,
                  onSelected: (_) =>
                      _selectEngine(StandaloneEngineType.minecraftJava),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Minecraft 統合版 (UDP)'),
                  selected:
                      _selectedEngine == StandaloneEngineType.minecraftBedrock,
                  onSelected: (_) =>
                      _selectEngine(StandaloneEngineType.minecraftBedrock),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),

          // Web unsupported notice card
          if (!roomState.isSupported) ...[
            _WebUnsupportedCard(),
            const SizedBox(height: 14),
          ],

          // Standalone Minecraft engine panel (when selected)
          if (!isLanEngine) ...[
            _StandaloneMcPanel(
              engineType: _selectedEngine,
              state: mcState,
              motdController: _mcMotdController,
              portController: _mcPortController,
              maxPlayersController: _mcMaxPlayersController,
              selectedLoader: _mcLoader,
              selectedMcVersion: _mcVersion,
              selectedJavaVersion: _mcJavaVersion,
              showAllMcVersions: _showAllMcVersions,
              onSelectLoader: (l) => setState(() => _mcLoader = l),
              onSelectMcVersion: (v) => setState(() {
                _mcVersion = v;
                _mcJavaVersion = recommendedJavaForMcVersion(v);
              }),
              onSelectJavaVersion: (jv) => setState(() => _mcJavaVersion = jv),
              onToggleShowAllMcVersions: () =>
                  setState(() => _showAllMcVersions = !_showAllMcVersions),
              busy: _busy,
              onStart: _startStandaloneMc,
              onStop: _stopStandaloneMc,
            ),
            const SizedBox(height: 14),
            const DeviceConsolePanel(),
            const SizedBox(height: 14),
            ExternalAccessPanel(
              serverRunning: activeTunnelRunning,
              serverName: activeTunnelName,
              localPort: activeTunnelPort,
              protocol: activeTunnelProto,
              roomCode: activeTunnelRoomCode,
              enableTcp: activeTunnelEnableTcp,
            ),
          ],

          if (isLanEngine) ...[
          // Socket error banner (IO platforms)
          if (roomState.isSupported &&
              roomState.error != null &&
              roomState.error!.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.error,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'サーバーエラー',
                          style: TextStyle(
                            color: AppColors.error,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          roomState.error!,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Room configuration card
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
                      Icons.wifi_tethering_rounded,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'ルーム設定',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _roomNameController,
                  enabled: roomState.isSupported && !roomState.isRunning && !_busy,
                  decoration: const InputDecoration(
                    labelText: 'ルーム名',
                    hintText: '例: 週末パーティールーム',
                    prefixIcon: Icon(Icons.meeting_room_outlined, size: 19),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _hostNameController,
                        enabled: roomState.isSupported &&
                            !roomState.isRunning &&
                            !_busy,
                        decoration: const InputDecoration(
                          labelText: 'ホスト名',
                          hintText: 'Host',
                          prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _portController,
                        enabled: roomState.isSupported &&
                            !roomState.isRunning &&
                            !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'ポート',
                          hintText: '19135',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  '※ 0 を指定すると空きポートが自動で割り当てられます。',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: roomState.isRunning
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.error,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _busy ? null : _stopRoom,
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.stop_rounded, size: 20),
                          label: const Text('ルームを停止'),
                        )
                      : FilledButton.icon(
                          onPressed: (!roomState.isSupported || _busy)
                              ? null
                              : _startRoom,
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.bg,
                                  ),
                                )
                              : const Icon(Icons.play_arrow_rounded, size: 20),
                          label: const Text('ルームを開始'),
                        ),
                ),
              ],
            ),
          ),

          if (roomState.isRunning) ...[
            const SizedBox(height: 14),

            // Active Room Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    badgeColor.withValues(alpha: 0.2),
                    AppColors.surface,
                  ],
                ),
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          roomState.serverName,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          roomState.state == 'in_game' ? 'ゲーム進行中' : '参加受付中',
                          style: TextStyle(
                            color: badgeColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      await Clipboard.setData(
                        ClipboardData(text: roomState.roomCode),
                      );
                      _showSnack('ルームコードをコピーしました');
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.bg.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'ルームコード',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            roomState.roomCode,
                            style: AppTheme.consoleStyleWithColor(
                              AppColors.textPrimary,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ).copyWith(letterSpacing: 4),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.copy_rounded,
                            size: 16,
                            color: AppColors.accent,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text(
                      roomState.wsUrl,
                      style: AppTheme.consoleStyleWithColor(
                        AppColors.primary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: roomState.wsUrl),
                            );
                            _showSnack('接続URLをコピーしました');
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('URLをコピー'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            showQrShareDialog(
                              context,
                              title: roomState.serverName,
                              connectAddress: roomState.wsUrl,
                              protocol: 'WS',
                              roomCode: roomState.roomCode,
                              subtitle: '同じWi-Fiネットワークから参加',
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

            // Game control & self-test actions
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addTestPlayer,
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('テストプレイヤー参加'),
                  ),
                  const SizedBox(height: 8),
                  if (roomState.state != 'in_game')
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: AppColors.bg,
                      ),
                      onPressed: () {
                        ref.read(localLanServerProvider.notifier).startGame();
                      },
                      icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                      label: const Text('ゲーム開始ブロードキャスト'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () {
                        ref.read(localLanServerProvider.notifier).resetGame();
                      },
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: const Text('待機状態にリセット'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Connected Player Roster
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
                        Icons.groups_rounded,
                        size: 18,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '接続プレイヤー (${roomState.players.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < roomState.players.length; i++) ...[
                    if (i > 0) const Divider(height: 12),
                    _RoomPlayerTile(
                      player: roomState.players[i],
                      onToggleReady: () {
                        ref
                            .read(localLanServerProvider.notifier)
                            .toggleReady(roomState.players[i].id);
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Live Lobby Chat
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
                        Icons.forum_outlined,
                        size: 18,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'ロビーチャット',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 210,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: roomState.messages.isEmpty
                        ? const Center(
                            child: Text(
                              'メッセージはまだありません',
                              style: TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 12.5,
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _chatScrollController,
                            padding: const EdgeInsets.all(10),
                            itemCount: roomState.messages.length,
                            itemBuilder: (context, index) => _RoomMessageBubble(
                              message: roomState.messages[index],
                            ),
                          ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _chatController,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendChat(),
                          decoration: const InputDecoration(
                            hintText: 'チャットを送信…',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: _sendChat,
                          child: const Icon(Icons.send_rounded, size: 18),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          const DeviceConsolePanel(),
          const SizedBox(height: 14),
          ExternalAccessPanel(
            serverRunning: activeTunnelRunning,
            serverName: activeTunnelName,
            localPort: activeTunnelPort,
            protocol: activeTunnelProto,
            roomCode: activeTunnelRoomCode,
            enableTcp: activeTunnelEnableTcp,
          ),
          ],
        ],
      ),
    );
  }
}

class _StandaloneMcPanel extends StatelessWidget {
  const _StandaloneMcPanel({
    required this.engineType,
    required this.state,
    required this.motdController,
    required this.portController,
    required this.maxPlayersController,
    required this.selectedLoader,
    required this.selectedMcVersion,
    required this.selectedJavaVersion,
    required this.showAllMcVersions,
    required this.onSelectLoader,
    required this.onSelectMcVersion,
    required this.onSelectJavaVersion,
    required this.onToggleShowAllMcVersions,
    required this.busy,
    required this.onStart,
    required this.onStop,
  });

  final StandaloneEngineType engineType;
  final StandaloneServerState state;
  final TextEditingController motdController;
  final TextEditingController portController;
  final TextEditingController maxPlayersController;
  final MinecraftModLoader selectedLoader;
  final String selectedMcVersion;
  final JavaRuntimeVersion selectedJavaVersion;
  final bool showAllMcVersions;
  final ValueChanged<MinecraftModLoader> onSelectLoader;
  final ValueChanged<String> onSelectMcVersion;
  final ValueChanged<JavaRuntimeVersion> onSelectJavaVersion;
  final VoidCallback onToggleShowAllMcVersions;
  final bool busy;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final isJava = engineType == StandaloneEngineType.minecraftJava;
    final title = isJava
        ? 'Minecraft Java (TCP SLP)'
        : 'Minecraft 統合版 (UDP RakNet)';
    final desc = isJava
        ? '端末上で TCP ポートを開放し、Minecraft Java クライアントのサーバーリスト疎通・Ping に応答します。外部公開は下の「リレートンネル」または「UPnP」を利用してください。'
        : '端末上で UDP 19132 等を開放し、iOS/Android/Switch 統合版の RakNet サーバー検出（Unconnected Pong）に応答します。';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(
              color: state.isRunning
                  ? AppColors.running.withValues(alpha: 0.55)
                  : AppColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isJava ? Icons.dns_rounded : Icons.sports_esports_rounded,
                    color: AppColors.primary,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                desc,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: motdController,
                enabled: !state.isRunning && state.isSupported,
                decoration: const InputDecoration(
                  labelText: 'サーバー表示名 (MOTD)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: portController,
                      enabled: !state.isRunning && state.isSupported,
                      keyboardType: TextInputType.number,
                      inputFormatters: AsciiInput.digits,
                      decoration: InputDecoration(
                        labelText: isJava ? 'TCP ポート' : 'UDP ポート',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: maxPlayersController,
                      enabled: !state.isRunning && state.isSupported,
                      keyboardType: TextInputType.number,
                      inputFormatters: AsciiInput.digits,
                      decoration: const InputDecoration(
                        labelText: '最大プレイヤー数',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              if (isJava) ...[
                const SizedBox(height: 10),
                const Text(
                  'MOD ローダー / 種別',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    MinecraftModLoader.vanilla,
                    MinecraftModLoader.paper,
                    MinecraftModLoader.forge,
                    MinecraftModLoader.neoforge,
                    MinecraftModLoader.fabric,
                  ].map((loader) {
                    return ChoiceChip(
                      label: Text(
                        loader.displayName,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: selectedLoader == loader,
                      onSelected: state.isRunning
                          ? null
                          : (_) => onSelectLoader(loader),
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                const Text(
                  'MC バージョン / Java バージョン',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ...(showAllMcVersions
                            ? kMinecraftVersionPresets
                            : kMinecraftPopularVersions)
                        .map((v) {
                      return ChoiceChip(
                        label: Text(v, style: const TextStyle(fontSize: 11.5)),
                        selected: selectedMcVersion == v,
                        onSelected: state.isRunning
                            ? null
                            : (_) => onSelectMcVersion(v),
                        visualDensity: VisualDensity.compact,
                      );
                    }),
                    ActionChip(
                      label: Text(
                        showAllMcVersions
                            ? '折りたたむ'
                            : 'すべて表示 (${kMinecraftVersionPresets.length})',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: state.isRunning
                          ? null
                          : onToggleShowAllMcVersions,
                      visualDensity: VisualDensity.compact,
                    ),
                    ...JavaRuntimeVersion.values.map((jv) {
                      return ChoiceChip(
                        label: Text(
                          jv.label,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: selectedJavaVersion == jv,
                        onSelected: state.isRunning
                            ? null
                            : (_) => onSelectJavaVersion(jv),
                        visualDensity: VisualDensity.compact,
                      );
                    }),
                  ],
                ),
              ],
              if (state.error != null && state.error!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  state.error!,
                  style: const TextStyle(
                    color: AppColors.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: state.isRunning
                    ? OutlinedButton.icon(
                        onPressed: busy ? null : onStop,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: const BorderSide(color: AppColors.error),
                        ),
                        icon: const Icon(Icons.stop_circle_outlined, size: 18),
                        label: const Text('端末サーバーを停止'),
                      )
                    : FilledButton.icon(
                        onPressed: (!state.isSupported || busy) ? null : onStart,
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: Text(
                          isJava ? 'Java サーバーを起動' : '統合版サーバーを起動',
                        ),
                      ),
              ),
            ],
          ),
        ),
        if (state.isRunning) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(
                color: AppColors.running.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ローカル接続アドレス (${state.protocol.toUpperCase()})',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  state.connectAddress,
                  style: AppTheme.consoleStyleWithColor(
                    AppColors.running,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Ping 応答: ${state.pingCount} 回',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Text(
                      '接続中: ${state.activeConnections} 件',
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
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: state.connectAddress),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('接続アドレスをコピーしました'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('コピー'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => showQrShareDialog(
                          context,
                          title: state.serverName,
                          connectAddress: state.connectAddress,
                          protocol: state.protocol,
                          subtitle: '同一 Wi-Fi から接続できます',
                        ),
                        icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                        label: const Text('QRコード共有'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (state.logs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'パケットログ',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                ...state.logs.reversed.take(8).toList().reversed.map(
                      (line) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          line,
                          style: AppTheme.consoleStyleWithColor(
                            AppColors.textPrimary,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _WebUnsupportedCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.starting.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppColors.starting.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: AppColors.starting,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Webブラウザ版の制限について',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Webブラウザのサンドボックス制限により、ブラウザ内では端末内WebSocketサーバーを起動できません。\n\niOS / Android ネイティブアプリでは実際のローカルWi-Fiルームサーバーを起動し、同じネットワークの端末同士で直接接続できます。',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.bg.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: const Text(
              'ヒント: Web環境ではバックエンドの「lan-room」テンプレートを使用してルームを作成・テストできます。',
              style: TextStyle(
                color: AppColors.primary,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoomPlayerTile extends StatelessWidget {
  const _RoomPlayerTile({
    required this.player,
    required this.onToggleReady,
  });

  final RoomPlayer player;
  final VoidCallback onToggleReady;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: player.isHost
              ? AppColors.starting.withValues(alpha: 0.2)
              : AppColors.primary.withValues(alpha: 0.16),
          child: Icon(
            player.isHost ? Icons.workspace_premium_rounded : Icons.person_rounded,
            size: 17,
            color: player.isHost ? AppColors.starting : AppColors.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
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
              if (player.isHost) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.starting.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'ホスト',
                    style: TextStyle(
                      color: AppColors.starting,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        FilterChip(
          selected: player.isReady,
          label: Text(
            player.isReady ? '準備完了' : '待機中',
            style: TextStyle(
              color:
                  player.isReady ? AppColors.running : AppColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          selectedColor: AppColors.running.withValues(alpha: 0.18),
          checkmarkColor: AppColors.running,
          side: BorderSide(
            color: player.isReady
                ? AppColors.running.withValues(alpha: 0.5)
                : AppColors.border,
          ),
          visualDensity: VisualDensity.compact,
          onSelected: (_) => onToggleReady(),
        ),
      ],
    );
  }
}

class _RoomMessageBubble extends StatelessWidget {
  const _RoomMessageBubble({required this.message});

  final RoomMessage message;

  @override
  Widget build(BuildContext context) {
    final ts = DateFormat('HH:mm').format(message.timestamp.toLocal());

    if (message.type == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            const Icon(
              Icons.info_outline_rounded,
              size: 13,
              color: AppColors.textMuted,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message.text,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (message.type == 'event') {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.accent.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.bolt_rounded,
              size: 15,
              color: AppColors.accent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message.text,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              message.sender,
              style: const TextStyle(
                color: AppColors.primary,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message.text,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12.5,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            ts,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}
