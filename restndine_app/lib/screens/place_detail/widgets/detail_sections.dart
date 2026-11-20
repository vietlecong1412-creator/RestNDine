import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../config/app_theme.dart';
import '../../../models/place_detail.dart';
import '../../../models/place_model.dart';
import '../../../utils/formatters.dart';
import '../../../widgets/common.dart';
import 'gallery.dart';

/// Thanh ngang tỉ lệ (biểu đồ sao, biểu đồ giá).
class _Bar extends StatelessWidget {
  final double value;
  final Color color;

  const _Bar({required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(
        value: value.clamp(0, 1),
        minHeight: 8,
        color: color,
        backgroundColor: context.colors.field,
      ),
    );
  }
}

/// Trạng thái mở cửa; chạm để xổ bảng giờ cả tuần (hôm nay in đậm).
class WeeklyHoursTile extends StatefulWidget {
  final PlaceModel place;
  final List<WeeklyHour> hours;

  const WeeklyHoursTile({super.key, required this.place, required this.hours});

  @override
  State<WeeklyHoursTile> createState() => _WeeklyHoursTileState();
}

class _WeeklyHoursTileState extends State<WeeklyHoursTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final p = widget.place;
    final status = p.temporarilyClosed ? 'Tạm thời đóng cửa' : (p.openStatus ?? 'Giờ mở cửa');
    final parts = status.split(' · ');
    final color = p.temporarilyClosed || p.openNow == false
        ? colors.danger
        : (parts.first.startsWith('Sắp') ? colors.warning : colors.success);

    return InkWell(
      onTap: widget.hours.isEmpty ? null : () => setState(() => _open = !_open),
      borderRadius: BorderRadius.circular(AppTheme.radius),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: colors.field, borderRadius: BorderRadius.circular(12)),
              child: Icon(Icons.schedule_rounded, size: 21, color: colors.textSecondary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: parts.first,
                          style: context.text.bodyMedium!.copyWith(color: color, fontWeight: FontWeight.w700)),
                      if (parts.length > 1)
                        TextSpan(text: ' · ${parts.skip(1).join(' · ')}', style: context.text.bodyMedium),
                    ]),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    alignment: Alignment.topCenter,
                    child: !_open
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Column(
                              children: [
                                for (final h in widget.hours)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 3),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 96,
                                          child: Text(h.name,
                                              style: context.text.bodyMedium!.copyWith(
                                                  fontWeight: h.isToday ? FontWeight.w800 : FontWeight.w400)),
                                        ),
                                        Expanded(
                                          child: Text(h.text,
                                              style: context.text.bodyMedium!.copyWith(
                                                  fontWeight: h.isToday ? FontWeight.w800 : FontWeight.w400)),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
            if (widget.hours.isNotEmpty)
              Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: colors.textMuted),
          ],
        ),
      ),
    );
  }
}

/// Giá mỗi người / mỗi đêm và biểu đồ % người báo cáo theo khoảng giá.
class PriceBlock extends StatelessWidget {
  final PlaceModel place;
  final PlaceDetail detail;

  const PriceBlock({super.key, required this.place, required this.detail});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hist = detail.priceHistogram;
    final max = hist.fold<int>(0, (m, h) => h.$2 > m ? h.$2 : m);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(place.displayPrice ?? '', style: context.text.titleMedium!.copyWith(color: colors.success)),
        if (detail.priceReportCount != null && detail.priceReportCount! > 0)
          Text('Do ${formatThousands(detail.priceReportCount!)} người báo cáo',
              style: context.text.bodySmall!.copyWith(color: colors.textMuted)),
        if (hist.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final (range, pct) in hist)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  // "100.000-200.000 ₫" -> "100–200 N" cho gọn một dòng
                  SizedBox(width: 92, child: Text(_shortRange(range), style: context.text.bodySmall)),
                  const SizedBox(width: 8),
                  Expanded(child: _Bar(value: max == 0 ? 0 : pct / max, color: context.scheme.primary)),
                  SizedBox(
                    width: 42,
                    child: Text('$pct%', textAlign: TextAlign.right, style: context.text.bodySmall),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

String _shortRange(String range) {
  final nums = RegExp(r'[\d.]+').allMatches(range).map((m) => int.tryParse(m[0]!.replaceAll('.', '')) ?? 0).toList();
  String k(int v) => v >= 1000 ? formatThousands((v / 1000).round()) : '$v';
  if (nums.length >= 2) return '${nums[0] < 1000 ? 0 : k(nums[0])}–${k(nums[1])} N';
  if (nums.length == 1) return '${range.toLowerCase().contains('trên') ? 'Trên ' : ''}${k(nums[0])} N';
  return range;
}

/// Biểu đồ "Thời gian đông khách" theo từng ngày; giờ hiện tại tô màu nhấn.
class PopularTimesChart extends StatefulWidget {
  final Map<String, List<(int, int)>> days;

  const PopularTimesChart({super.key, required this.days});

  @override
  State<PopularTimesChart> createState() => _PopularTimesChartState();
}

class _PopularTimesChartState extends State<PopularTimesChart> {
  static const _order = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
  static const _byWeekday = {1: 'T2', 2: 'T3', 3: 'T4', 4: 'T5', 5: 'T6', 6: 'T7', 7: 'CN'};
  late final DateTime _vnNow = DateTime.now().toUtc().add(const Duration(hours: 7));
  late String _day = widget.days.containsKey(_byWeekday[_vnNow.weekday])
      ? _byWeekday[_vnNow.weekday]!
      : widget.days.keys.first;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isToday = _day == _byWeekday[_vnNow.weekday];
    final values = {for (final (h, v) in widget.days[_day] ?? const <(int, int)>[]) h: v};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final d in _order)
              if (widget.days.containsKey(d))
                ChoiceChip(
                  label: Text(d),
                  selected: d == _day,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _day = d),
                ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 110,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 6; h <= 23; h++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Flexible(
                          child: FractionallySizedBox(
                            heightFactor: ((values[h] ?? 0).clamp(2, 100)) / 100,
                            child: Container(
                              decoration: BoxDecoration(
                                color: isToday && h == _vnNow.hour
                                    ? context.scheme.primary
                                    : context.scheme.primary.withValues(alpha: 0.35),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        SizedBox(
                          height: 14,
                          child: Text(h % 3 == 0 ? '${h}h' : '',
                              style: context.text.labelSmall!.copyWith(color: colors.textMuted, fontSize: 10)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Điểm lớn + biểu đồ sao + chủ đề hay được nhắc (chạm chủ đề để lọc bài đánh giá).
class ReviewSummaryBlock extends StatelessWidget {
  final PlaceModel place;
  final PlaceDetail detail;
  final ValueChanged<String>? onTopic;

  const ReviewSummaryBlock({super.key, required this.place, required this.detail, this.onTopic});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final total = detail.histogram.fold<int>(0, (s, v) => s + v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Column(
              children: [
                Text(formatRating(place.averageRating),
                    style: context.text.displaySmall!.copyWith(fontWeight: FontWeight.w800)),
                RatingStars(rating: place.averageRating, size: 16),
                const SizedBox(height: 4),
                Text('${formatThousands(place.reviewCount)} đánh giá', style: context.text.bodySmall),
              ],
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                children: [
                  for (var s = 5; s >= 1; s--)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      child: Row(
                        children: [
                          SizedBox(width: 14, child: Text('$s', style: context.text.bodySmall)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _Bar(value: total == 0 ? 0 : detail.histogram[s - 1] / total, color: colors.star),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (detail.reviewTopics.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (label, count) in detail.reviewTopics)
                ActionChip(
                  label: Text(count == null ? label : '$label · ${formatThousands(count)}'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onTopic == null ? null : () => onTopic!(label),
                ),
            ],
          ),
        ],
        if (detail.reviewSummary != null) ...[
          const SizedBox(height: 10),
          Text(detail.reviewSummary!, style: context.text.bodyMedium!.copyWith(height: 1.5)),
        ],
      ],
    );
  }
}

/// Tiện ích theo nhóm: ✓ có, ✕ không có (gạch ngang).
class AttributeGroupView extends StatelessWidget {
  final AttributeGroup group;

  const AttributeGroupView({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (label, ok) in group.items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: colors.field, borderRadius: BorderRadius.circular(12)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                    size: 16, color: ok ? colors.success : colors.danger),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: context.text.labelMedium!.copyWith(
                      color: ok ? null : colors.textMuted,
                      decoration: ok ? null : TextDecoration.lineThrough,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Bảng giá phòng từ các trang đặt phòng (rẻ nhất in xanh).
class HotelOffersView extends StatelessWidget {
  final PlaceDetail detail;

  const HotelOffersView({super.key, required this.detail});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail.offerDates != null)
          Text(detail.offerDates!, style: context.text.bodySmall!.copyWith(color: colors.textMuted)),
        const SizedBox(height: 6),
        for (var i = 0; i < detail.offers.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(child: Text(detail.offers[i].provider, style: context.text.bodyMedium)),
                Text(
                  detail.offers[i].text.isNotEmpty
                      ? detail.offers[i].text
                      : '${formatThousands(detail.offers[i].price ?? 0)} ₫',
                  style: context.text.titleSmall!.copyWith(color: i == 0 ? colors.success : null),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text('Giá tổng hợp từ các trang đặt phòng tại thời điểm cập nhật dữ liệu.',
            style: context.text.bodySmall!.copyWith(color: colors.textMuted)),
      ],
    );
  }
}

/// Lưới ảnh 3 cột; chạm để xem toàn màn hình.
/// Lưới ảnh 3 cột; ảnh tải lỗi (link Google đã chết) bị bỏ khỏi lưới và trình xem, giống bản web.
class PhotoGridView extends StatefulWidget {
  final PlaceModel place;
  final List<(String, String, String?)> photos;

  const PhotoGridView({super.key, required this.place, required this.photos});

  @override
  State<PhotoGridView> createState() => _PhotoGridViewState();
}

class _PhotoGridViewState extends State<PhotoGridView> {
  final Set<String> _failed = {};

  void _markFailed(String url) {
    if (_failed.contains(url)) return;
    // Báo lỗi trong lúc dựng khung hình: đợi khung sau mới bỏ ô
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _failed.add(url));
    });
  }

  @override
  Widget build(BuildContext context) {
    final photos = [for (final p in widget.photos) if (!_failed.contains(p.$2)) p];
    final full = [for (final p in photos) p.$1];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: photos.length,
      itemBuilder: (context, i) => GestureDetector(
        onTap: () => openPhotoViewer(context, widget.place, full, i),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: CachedNetworkImage(
            key: ValueKey(photos[i].$2),
            imageUrl: photos[i].$2,
            fit: BoxFit.cover,
            placeholder: (_, __) => ColoredBox(color: context.colors.field),
            errorWidget: (_, url, ___) {
              _markFailed(url);
              return ColoredBox(color: context.colors.field);
            },
          ),
        ),
      ),
    );
  }
}
