import 'package:flutter/material.dart';

import '../../../config/app_theme.dart';
import '../../../models/place_detail.dart';
import '../../../utils/formatters.dart';

/// Thẻ "Tóm tắt AI": tóm tắt, tỷ lệ cảm xúc, điểm cộng / điểm trừ (bấm để xem câu gốc), khía cạnh.
/// Dữ liệu đã được phân tích sẵn trên máy chủ (ai/), đi kèm GET /api/places/{id}.
class AiSummaryCard extends StatelessWidget {
  final AiAnalysis? analysis;

  const AiSummaryCard({super.key, required this.analysis});

  static const _pos = Color(0xFF22C55E);
  static const _neu = Color(0xFFEAB308);
  static const _neg = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final a = analysis;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
          color: context.scheme.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('✨', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Tóm tắt AI',
                  style: context.text.titleMedium!.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (a != null)
                Text(
                  '${formatThousands(a.reviewCount)} bài${a.periodText != null ? ' · ${a.periodText!.split(',').first}' : ''}',
                  style: context.text.bodySmall!.copyWith(
                    color: colors.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (a == null)
            Text(
              'Hiện chưa đủ thông tin để tóm tắt.',
              style: context.text.bodyMedium!.copyWith(color: colors.textMuted),
            )
          else ...[
            if (a.stale) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _neu.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '⚠ Các bài đánh giá đều đã hơn 2 năm, thông tin có thể không còn đúng.',
                  style: context.text.bodySmall,
                ),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              a.summary,
              style: context.text.bodyMedium!.copyWith(height: 1.5),
            ),
            if (a.trends.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '12 tháng gần đây',
                style: context.text.labelLarge!.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              for (final t in a.trends.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        t.up
                            ? Icons.trending_up_rounded
                            : Icons.trending_down_rounded,
                        size: 18,
                        color: t.up ? _pos : _neg,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(t.text, style: context.text.bodyMedium),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
            _bar(
              [(a.posPct, _pos), (a.neuPct, _neu), (a.negPct, _neg)],
              height: 10,
              track: colors.field,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 2,
              children: [
                _legend(context, _pos, 'Tích cực ${a.posPct}%'),
                _legend(context, _neu, 'Trung lập ${a.neuPct}%'),
                _legend(context, _neg, 'Tiêu cực ${a.negPct}%'),
              ],
            ),
            if (a.pros.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PointList(
                title: 'Điểm cộng',
                points: a.pros,
                icon: Icons.check_rounded,
                color: _pos,
              ),
            ],
            if (a.cons.isNotEmpty) ...[
              const SizedBox(height: 10),
              _PointList(
                title: 'Điểm trừ',
                points: a.cons,
                icon: Icons.close_rounded,
                color: _neg,
              ),
            ],
            if (a.aspects.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final asp in a.aspects.take(6))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 104,
                        child: Text(asp.label, style: context.text.bodySmall),
                      ),
                      Expanded(
                        child: _bar(
                          [(asp.posPct, _pos), (asp.negPct, _neg)],
                          height: 8,
                          track: colors.field,
                        ),
                      ),
                      SizedBox(
                        width: 72,
                        child: Text(
                          '${asp.posPct}% khen',
                          textAlign: TextAlign.right,
                          style: context.text.bodySmall!.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 6),
            Text(
              'Phân loại: Vietnamese_Embedding_v2 · Tóm tắt: ${a.byLlm ? 'Qwen3.5-4B' : 'trích câu tự động'}'
              '${a.suspicious > 0 ? ' · đã giảm trọng số ${a.suspicious} bài có dấu hiệu bất thường' : ''}',
              style: context.text.labelSmall!.copyWith(color: colors.textMuted),
            ),
          ],
        ],
      ),
    );
  }

  static Widget _bar(
    List<(int, Color)> parts, {
    required double height,
    required Color track,
  }) {
    final rest = 100 - parts.fold<int>(0, (s, p) => s + p.$1);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (final (pct, color) in parts)
              if (pct > 0)
                Expanded(
                  flex: pct,
                  child: ColoredBox(color: color),
                ),
            if (rest > 0)
              Expanded(
                flex: rest,
                child: ColoredBox(color: track),
              ),
          ],
        ),
      ),
    );
  }

  static Widget _legend(BuildContext context, Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(
        text,
        style: context.text.bodySmall!.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    ],
  );
}

class _PointList extends StatelessWidget {
  final String title;
  final List<AiPoint> points;
  final IconData icon;
  final Color color;

  const _PointList({
    required this.title,
    required this.points,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: context.text.labelLarge!.copyWith(
            color: colors.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        for (final p in points)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            // Material trong suốt: hiệu ứng chạm vẽ trên ô này, không bị nền của thẻ che
            child: Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.fromLTRB(28, 0, 0, 8),
                leading: Icon(icon, color: color, size: 20),
                minTileHeight: 36,
                title: Text(p.text, style: context.text.bodyMedium),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final q in p.quotes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '“$q',
                        style: context.text.bodySmall!.copyWith(
                          fontStyle: FontStyle.italic,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
