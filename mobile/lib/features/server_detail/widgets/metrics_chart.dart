import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Smooth area and line chart for real-time server metrics (CPU %, Memory MB).
class MetricsChart extends StatelessWidget {
  const MetricsChart({
    super.key,
    required this.title,
    required this.values,
    required this.unit,
    required this.color,
    this.maxValue,
    this.height = 140,
    this.emptyLabel = 'メトリクスデータなし',
    this.subtitle,
    this.fractionDigits = 1,
    this.icon,
  });

  final String title;
  final List<double> values;
  final String unit;
  final Color color;
  final double? maxValue;
  final double height;
  final String emptyLabel;
  final String? subtitle;
  final int fractionDigits;
  final IconData? icon;

  String _formatValue(double v) => v.toStringAsFixed(fractionDigits);

  @override
  Widget build(BuildContext context) {
    final hasData = values.isNotEmpty;
    final current = hasData ? values.last : 0.0;
    final peak = hasData ? values.reduce(math.max) : 0.0;
    final computedMax = _resolveMax(peak);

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
              if (icon != null) ...[
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
              ] else ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        hasData ? _formatValue(current) : '--',
                        style: TextStyle(
                          color: color,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        unit,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    hasData ? '最大 ${_formatValue(peak)} $unit' : '最大 --',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: height,
            width: double.infinity,
            child: hasData
                ? CustomPaint(
                    painter: _MetricsAreaPainter(
                      values: values,
                      color: color,
                      maxValue: computedMax,
                      unit: unit,
                      fractionDigits: fractionDigits,
                    ),
                  )
                : _EmptyChartPlaceholder(label: emptyLabel, color: color),
          ),
        ],
      ),
    );
  }

  double _resolveMax(double peak) {
    if (maxValue != null && maxValue! > 0) {
      return math.max(maxValue!, peak);
    }
    if (peak <= 0) return 10.0;
    return peak * 1.18;
  }
}

class _EmptyChartPlaceholder extends StatelessWidget {
  const _EmptyChartPlaceholder({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.bg.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.border.withValues(alpha: 0.7),
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.show_chart_rounded,
              size: 28,
              color: color.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricsAreaPainter extends CustomPainter {
  _MetricsAreaPainter({
    required this.values,
    required this.color,
    required this.maxValue,
    required this.unit,
    required this.fractionDigits,
  });

  final List<double> values;
  final Color color;
  final double maxValue;
  final String unit;
  final int fractionDigits;

  @override
  void paint(Canvas canvas, Size size) {
    const double topPad = 10;
    const double bottomPad = 10;
    const double leftPad = 4;
    const double rightPad = 6;

    final chartWidth = math.max(1.0, size.width - leftPad - rightPad);
    final chartHeight = math.max(1.0, size.height - topPad - bottomPad);
    final safeMax = maxValue <= 0 ? 1.0 : maxValue;

    final gridPaint = Paint()
      ..color = AppColors.border.withValues(alpha: 0.55)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    const gridSteps = 3;
    for (var i = 0; i <= gridSteps; i++) {
      final ratio = i / gridSteps;
      final y = topPad + chartHeight * ratio;
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(size.width - rightPad, y),
        gridPaint,
      );

      if (i == 0 || i == gridSteps) {
        final labelVal = i == 0 ? safeMax : 0.0;
        final text = labelVal >= 100
            ? labelVal.toStringAsFixed(0)
            : labelVal.toStringAsFixed(fractionDigits);
        final tp = TextPainter(
          text: TextSpan(
            text: text,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 9.5,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final labelY = i == 0 ? y + 2 : y - tp.height - 2;
        tp.paint(canvas, Offset(leftPad + 2, labelY));
      }
    }

    if (values.isEmpty) return;

    final points = <Offset>[];
    if (values.length == 1) {
      final normalized = (values.first / safeMax).clamp(0.0, 1.0);
      final y = topPad + chartHeight * (1.0 - normalized);
      points.add(Offset(leftPad, y));
      points.add(Offset(leftPad + chartWidth, y));
    } else {
      final stepX = chartWidth / (values.length - 1);
      for (var i = 0; i < values.length; i++) {
        final normalized = (values[i] / safeMax).clamp(0.0, 1.0);
        final x = leftPad + stepX * i;
        final y = topPad + chartHeight * (1.0 - normalized);
        points.add(Offset(x, y));
      }
    }

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    final baselineY = topPad + chartHeight;
    final areaPath = Path.from(linePath)
      ..lineTo(points.last.dx, baselineY)
      ..lineTo(points.first.dx, baselineY)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: 0.34),
          color.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(leftPad, topPad, chartWidth, chartHeight));

    canvas.drawPath(areaPath, fillPaint);

    final glowPaint = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(linePath, glowPaint);

    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(linePath, strokePaint);

    final last = points.last;
    canvas.drawCircle(
      last,
      7.0,
      Paint()..color = color.withValues(alpha: 0.25),
    );
    canvas.drawCircle(last, 3.6, Paint()..color = color);
    canvas.drawCircle(last, 1.6, Paint()..color = AppColors.bg);
  }

  @override
  bool shouldRepaint(covariant _MetricsAreaPainter oldDelegate) {
    if (oldDelegate.color != color ||
        oldDelegate.maxValue != maxValue ||
        oldDelegate.unit != unit ||
        oldDelegate.fractionDigits != fractionDigits ||
        oldDelegate.values.length != values.length) {
      return true;
    }
    for (var i = 0; i < values.length; i++) {
      if (oldDelegate.values[i] != values[i]) return true;
    }
    return false;
  }
}
