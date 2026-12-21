import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/theme/app_theme.dart';

/// Resolves a crisp Material icon for a game template or server iconKey.
IconData templateIcon(String iconKey) {
  switch (iconKey.toLowerCase()) {
    case 'minecraft':
    case 'minecraft-java':
      return Icons.view_in_ar_rounded;
    case 'bedrock':
    case 'minecraft-bedrock':
      return Icons.inventory_2_rounded;
    case 'palworld':
      return Icons.pets_rounded;
    case 'terraria':
      return Icons.terrain_rounded;
    case 'valheim':
      return Icons.shield_rounded;
    case 'factorio':
      return Icons.precision_manufacturing_rounded;
    case 'docker':
    case 'custom-docker':
      return Icons.widgets_rounded;
    case 'lan':
    case 'lan-room':
      return Icons.wifi_tethering_rounded;
    default:
      return Icons.dns_rounded;
  }
}

/// Resolves an accent color for a template category or iconKey.
Color templateAccentColor(String category, String iconKey) {
  switch (iconKey.toLowerCase()) {
    case 'minecraft':
    case 'minecraft-java':
      return const Color(0xFF22C55E);
    case 'bedrock':
    case 'minecraft-bedrock':
      return const Color(0xFF14B8A6);
    case 'palworld':
      return const Color(0xFF38BDF8);
    case 'terraria':
      return const Color(0xFF84CC16);
    case 'valheim':
      return const Color(0xFFF59E0B);
    case 'factorio':
      return const Color(0xFFF97316);
    case 'docker':
    case 'custom-docker':
      return const Color(0xFF818CF8);
    case 'lan':
    case 'lan-room':
      return const Color(0xFFA78BFA);
  }
  switch (category.toLowerCase()) {
    case 'sandbox':
      return const Color(0xFF22C55E);
    case 'survival':
      return const Color(0xFFF59E0B);
    case 'factory':
      return const Color(0xFFF97316);
    case 'custom':
      return AppColors.accent;
    case 'lan':
      return AppColors.sleeping;
    default:
      return AppColors.primary;
  }
}

/// Japanese display label for a template category.
String categoryLabel(String category) {
  switch (category.toLowerCase()) {
    case 'sandbox':
      return 'サンドボックス';
    case 'survival':
      return 'サバイバル';
    case 'factory':
      return '工場自動化';
    case 'custom':
      return 'カスタム';
    case 'lan':
      return 'LANルーム';
    default:
      return category;
  }
}

/// Japanese display label for a server runtime type.
String runtimeTypeLabel(String serverRuntimeType) {
  switch (serverRuntimeType.toLowerCase()) {
    case 'docker':
      return 'Docker';
    case 'room':
      return 'LANルーム';
    case 'mock':
    default:
      return 'シミュレータ';
  }
}

/// Formats `connectAddress:port` without duplicating `:port` when already present.
String formatServerEndpoint(GameServer server) {
  final addr = server.connectAddress.trim();
  if (addr.isEmpty) {
    return server.port > 0 ? 'localhost:${server.port}' : '未割り当て';
  }
  if (addr.startsWith('ws://') || addr.startsWith('wss://')) {
    return addr;
  }
  if (server.port > 0 && addr.endsWith(':${server.port}')) {
    return addr;
  }
  if (addr.contains(':') && !addr.startsWith('[')) {
    return addr;
  }
  return server.port > 0 ? '$addr:${server.port}' : addr;
}

/// Formats megabytes as MB (< 1024) or GB with one decimal place.
String formatMemoryMb(int mb) {
  if (mb >= 1024) {
    final gb = mb / 1024;
    return gb == gb.roundToDouble()
        ? '${gb.toInt()} GB'
        : '${gb.toStringAsFixed(1)} GB';
  }
  return '$mb MB';
}

/// Formats CPU core allocation cleanly.
String formatCpuCores(double cores) {
  if (cores == cores.roundToDouble()) {
    return '${cores.toInt()} コア';
  }
  return '${cores.toStringAsFixed(1)} コア';
}

/// Rounded icon badge tinted with the game's accent color.
class GameIconBadge extends StatelessWidget {
  const GameIconBadge({
    super.key,
    required this.iconKey,
    required this.category,
    this.size = 44,
    this.iconSize = 22,
  });

  final String iconKey;
  final String category;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final color = templateAccentColor(category, iconKey);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Icon(templateIcon(iconKey), color: color, size: iconSize),
    );
  }
}

/// Compact pill displaying a server or host status dot and Japanese label.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.statusColor(status);
    final label = AppColors.statusLabel(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}
