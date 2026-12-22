import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Opens the beginner-friendly setup guide bottom sheet covering smartphone-only
/// external hosting with playit.gg, Tailscale, GameForge Relay, and UPnP.
Future<void> showMobileSetupGuideSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.88,
        minChildSize: 0.5,
        maxChildSize: 0.96,
        expand: false,
        builder: (_, scrollController) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.menu_book_rounded,
                      color: AppColors.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'スマホだけで外部公開する手順',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: '閉じる',
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Expanded(
                child: MobileSetupGuideContent(
                  scrollController: scrollController,
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Scrollable beginner guide content usable inside a bottom sheet or page.
class MobileSetupGuideContent extends StatelessWidget {
  const MobileSetupGuideContent({super.key, this.scrollController});

  final ScrollController? scrollController;

  static const String _termuxPlayitCmd =
      'pkg update && pkg install proot-distro -y\n'
      'proot-distro install ubuntu\n'
      'proot-distro login ubuntu\n'
      'curl -fsSL https://playit.gg/downloads/playit-linux-aarch64 -o /usr/local/bin/playit\n'
      'chmod +x /usr/local/bin/playit\n'
      'playit';

  static const String _vpsRelayCmd =
      'git clone https://github.com/Koan0717/ios-game-server-app.git\n'
      'cd ios-game-server-app\n'
      'PUBLIC_HOST=<VPSのIPまたはドメイン> docker compose up -d';

  void _copy(BuildContext context, String text, String label) {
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

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      children: [
        // Quick chooser banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.35),
            ),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'おすすめ早見表（ルーターのポート開放は全部不要）',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
              SizedBox(height: 6),
              Text(
                '• 誰でも参加できるようにしたい → ① playit.gg（無料）\n'
                '• 友達だけ安全につなぎたい → ② Tailscale（公式アプリだけ）\n'
                '• VPS がある / 自動化したい → ③ GameForge リレートンネル\n'
                '• 自宅 Wi-Fi だけで試したい → ④ UPnP 自動開放',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textPrimary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Method 1: playit.gg
        _GuideCard(
          badge: 'おすすめ・無料',
          badgeColor: AppColors.running,
          icon: Icons.public_rounded,
          title: '① スマホ単体 × playit.gg',
          subtitle: 'ポート開放なし・4G/5G/マンション回線（CGNAT）でも公開可能',
          steps: const [
            'GameForge の「端末サーバー」でサーバーを起動（本格プレイ時は Android の Termux で PaperMC 等を起動）。',
            'ブラウザで playit.gg にアクセスして無料アカウントを作成し、「Add Tunnel」でゲーム用ポート（Minecraft Java: 25565/TCP、統合版: 19132/UDP）を追加。',
            '下のコマンドを Android（Termux）または自宅 PC で実行し、表示される認証 URL を開いてリンク。',
            '発行された公開アドレス（例: xxx.gl.joinmc.link:12345）を、このアプリの「playit.gg / 外部連携」に登録すると接続OK/未接続や Ping・QR コードを管理できます！',
          ],
          commandTitle: 'Android Termux で playit エージェントを起動する例',
          command: _termuxPlayitCmd,
          onCopyCommand: () =>
              _copy(context, _termuxPlayitCmd, 'playit セットアップコマンド'),
        ),
        const SizedBox(height: 12),

        // Method 2: Tailscale
        const _GuideCard(
          badge: '一番かんたん',
          badgeColor: AppColors.accent,
          icon: Icons.vpn_lock_rounded,
          title: '② スマホ単体 × Tailscale（フレンド限定）',
          subtitle: 'コマンド不要。自分と友達のスマホ/PC にアプリを入れるだけ',
          steps: [
            '自分と遊ぶ友達のスマホ（iOS / Android）または PC に「Tailscale」アプリをインストールし、同じネットワーク（招待リンク）へ参加。',
            'Tailscale を ON にすると、GameForge の「playit.gg / 外部連携」タブ上部にあなたの 100.x.y.z が自動検出されます。',
            '「100.x.y.z:ポート番号」を友達に共有するか QR コードで見せるだけで、4G/5G 同士でも安全に接続できます。',
          ],
        ),
        const SizedBox(height: 12),

        // Method 3: GameForge Relay
        _GuideCard(
          badge: 'VPS 連携',
          badgeColor: AppColors.primary,
          icon: Icons.rocket_launch_rounded,
          title: '③ GameForge リレートンネル（VPS 経由）',
          subtitle: '自分の VPS に Go バックエンドを 1 台置けばアプリ内だけで公開完結',
          steps: const [
            'VPS 上で Docker Compose を使い GameForge バックエンドを起動します（ファイアウォールで 8080/TCP 等を許可）。',
            '「リレートンネル」タブに VPS の URL を入れて「外部公開トンネルを開始」をタップするだけ。',
          ],
          commandTitle: 'VPS 起動コマンド',
          command: _vpsRelayCmd,
          onCopyCommand: () => _copy(context, _vpsRelayCmd, 'VPS 起動コマンド'),
        ),
        const SizedBox(height: 12),

        // Method 4: UPnP
        const _GuideCard(
          badge: '自宅Wi-Fi',
          badgeColor: AppColors.starting,
          icon: Icons.router_rounded,
          title: '④ UPnP 自動開放（中継サーバー不要）',
          subtitle: '自宅ルーターが UPnP 対応・グローバル IPv4 環境の場合のみ利用可能',
          steps: [
            '「UPnP 自動開放」タブのボタンをタップすると、ルーターを自動探索してポートを一時開放します。',
            '4G/5G や MAP-E / DS-Lite 回線で失敗する場合は、① playit.gg または ② Tailscale をお使いください。',
          ],
        ),
        const SizedBox(height: 12),

        // Android tips
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: AppColors.border),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.tips_and_updates_rounded,
                    size: 18,
                    color: AppColors.starting,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'つまずきやすいポイント',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 6),
              Text(
                '• 画面オフで切断される → Android の「バッテリー最適化を除外」を ON にする\n'
                '• playit.gg が「未接続」 → トンネルの転送先ポートとサーバーのポート番号が一致しているか確認する\n'
                '• Termux がバックグラウンドで落ちる → Android の通知バーで Termux の「Acquire wakelock」を有効にする',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({
    required this.badge,
    required this.badgeColor,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.steps,
    this.commandTitle,
    this.command,
    this.onCopyCommand,
  });

  final String badge;
  final Color badgeColor;
  final IconData icon;
  final String title;
  final String subtitle;
  final List<String> steps;
  final String? commandTitle;
  final String? command;
  final VoidCallback? onCopyCommand;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: badgeColor, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          ...steps.asMap().entries.map(
                (entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 19,
                        height: 19,
                        margin: const EdgeInsets.only(top: 1, right: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${entry.key + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          entry.value,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          if (command != null && commandTitle != null) ...[
            const SizedBox(height: 8),
            Text(
              commandTitle!,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: SelectableText(
                command!,
                style: AppTheme.consoleStyleWithColor(
                  AppColors.textPrimary,
                  fontSize: 11,
                ),
              ),
            ),
            if (onCopyCommand != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onCopyCommand,
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('コマンドをコピー'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
