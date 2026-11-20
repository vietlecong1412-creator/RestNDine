import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../config/app_theme.dart';
import '../../../models/place_detail.dart';
import '../../../utils/formatters.dart';
import '../../../widgets/common.dart';

/// Thẻ một bài đánh giá: người viết, sao, thời gian, nội dung rút gọn, ảnh, điểm thành phần,
/// nút Hữu ích và phản hồi của chủ quán.
class ReviewCard extends StatelessWidget {
  final ReviewModel review;
  final int helpfulCount;
  final bool voted;
  final bool voting;
  final VoidCallback? onHelpful;

  const ReviewCard({
    super.key,
    required this.review,
    required this.helpfulCount,
    this.voted = false,
    this.voting = false,
    this.onHelpful,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final r = review;
    final meta = [
      timeAgo(r.createdAt),
      if (r.isEdited) 'đã chỉnh sửa',
      if (r.isTranslated) 'đã dịch',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(name: r.authorName, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(r.authorName,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                        ),
                        if (r.fromApp) ...[
                          const SizedBox(width: 6),
                          Pill(label: 'RestNDine', padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1)),
                        ],
                      ],
                    ),
                    if (r.authorInfo != null)
                      Text(r.authorInfo!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall!.copyWith(color: colors.textMuted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              RatingStars(rating: r.rating.toDouble(), size: 15),
              const SizedBox(width: 8),
              Flexible(child: Text(meta, style: context.text.bodySmall!.copyWith(color: colors.textMuted))),
            ],
          ),
          if (r.content.isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpandableText(r.content, maxLines: 5),
          ],
          if (r.subRatings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              r.subRatings.entries.map((e) => '${e.key}: ${e.value}').join(' · '),
              style: context.text.bodySmall!.copyWith(color: colors.textSecondary),
            ),
          ],
          if (r.photos.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: r.photos.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(
                    imageUrl: r.photos[i],
                    width: 92,
                    height: 92,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(width: 92, color: colors.field),
                    errorWidget: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: (r.isMine || voted || voting) ? null : onHelpful,
              icon: voting
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(voted ? Icons.thumb_up_rounded : Icons.thumb_up_outlined, size: 16),
              label: Text(helpfulCount > 0 ? formatThousands(helpfulCount) : 'Hữu ích'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          if (r.ownerResponse != null && r.ownerResponse!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(left: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: colors.field, borderRadius: BorderRadius.circular(AppTheme.radius)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Phản hồi của chủ quán${r.ownerResponseAt != null ? ' · ${timeAgo(r.ownerResponseAt!)}' : ''}',
                    style: context.text.labelMedium!.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  ExpandableText(r.ownerResponse!, maxLines: 3),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
