import '../config/app_config.dart';
import '../utils/formatters.dart';

/// Một ngày trong bảng giờ mở cửa ("Thứ Bảy" · "10:30–23:00"), bắt đầu từ hôm nay.
class WeeklyHour {
  final String key;
  final String name;
  final String text;
  final bool isToday;

  const WeeklyHour({required this.key, required this.name, required this.text, required this.isToday});

  factory WeeklyHour.fromJson(Map<String, dynamic> j) => WeeklyHour(
        key: '${j['key'] ?? ''}',
        name: '${j['name'] ?? ''}',
        text: '${j['text'] ?? ''}',
        isToday: j['isToday'] == true,
      );
}

/// Nhóm tiện ích ở tab Giới thiệu ("Dịch vụ" → [Ăn tại chỗ ✓, Giao hàng ✕]).
class AttributeGroup {
  final String group;
  final List<(String, bool)> items;

  const AttributeGroup(this.group, this.items);

  factory AttributeGroup.fromJson(Map<String, dynamic> j) => AttributeGroup(
        '${j['group'] ?? ''}',
        [
          for (final i in (j['items'] as List? ?? const []))
            if (i is Map) ('${i['label'] ?? ''}'.trim(), i['isAvailable'] == true),
        ],
      );
}

/// Một nơi bán phòng (tab Giá của khách sạn).
class HotelOffer {
  final String provider;
  final int? price;
  final String text;

  const HotelOffer(this.provider, this.price, this.text);
}

/// Bài đánh giá từ GET /api/places/{id}/reviews (Google hoặc người dùng RestNDine).
class ReviewModel {
  final int id;
  final String authorName;
  final String? authorInfo;
  final bool isLocalGuide;
  final bool fromApp;
  final int rating;
  final String content;
  final bool isTranslated;
  final bool isEdited;
  final DateTime createdAt;
  final int helpfulCount;
  final bool votedByMe;
  final bool isMine;
  final String? ownerResponse;
  final DateTime? ownerResponseAt;
  final List<String> photos;
  final Map<String, String> subRatings;

  const ReviewModel({
    required this.id,
    required this.authorName,
    this.authorInfo,
    this.isLocalGuide = false,
    this.fromApp = false,
    required this.rating,
    required this.content,
    this.isTranslated = false,
    this.isEdited = false,
    required this.createdAt,
    this.helpfulCount = 0,
    this.votedByMe = false,
    this.isMine = false,
    this.ownerResponse,
    this.ownerResponseAt,
    this.photos = const [],
    this.subRatings = const {},
  });

  factory ReviewModel.fromJson(Map<String, dynamic> j) {
    final sub = j['subRatings'];
    return ReviewModel(
      id: (j['id'] as num?)?.toInt() ?? 0,
      authorName: '${j['authorName'] ?? 'Người dùng'}',
      authorInfo: j['authorInfo'] as String?,
      isLocalGuide: j['isLocalGuide'] == true,
      fromApp: '${j['source']}'.toLowerCase() == 'app',
      rating: ((j['rating'] as num?)?.toInt() ?? 0).clamp(1, 5),
      content: '${j['content'] ?? ''}'.trim(),
      isTranslated: j['isTranslated'] == true,
      isEdited: j['isEdited'] == true,
      createdAt: parseServerDate(j['createdAt']) ?? DateTime.now(),
      helpfulCount: (j['helpfulCount'] as num?)?.toInt() ?? 0,
      votedByMe: j['votedByMe'] == true,
      isMine: j['isMine'] == true,
      ownerResponse: (j['ownerResponse'] as String?)?.trim(),
      ownerResponseAt: parseServerDate(j['ownerResponseAt']),
      photos: [
        for (final u in (j['photos'] as List? ?? const []))
          if (u is String) AppConfig.resolveUrl(u)!,
      ],
      subRatings: sub is Map ? {for (final e in sub.entries) '${e.key}': '${e.value}'} : const {},
    );
  }
}

class ReviewPage {
  final int total;
  final int page;
  final bool hasMore;
  final List<ReviewModel> items;

  const ReviewPage(this.total, this.page, this.hasMore, this.items);

  factory ReviewPage.fromJson(Map<String, dynamic> j) => ReviewPage(
        (j['total'] as num?)?.toInt() ?? 0,
        (j['page'] as num?)?.toInt() ?? 1,
        j['hasMore'] == true,
        [for (final e in (j['items'] as List? ?? const [])) ReviewModel.fromJson(e as Map<String, dynamic>)],
      );
}

/// Cách lọc/sắp xếp bài đánh giá (khớp ReviewQuery của backend).
enum ReviewSort {
  relevant('Phù hợp nhất'),
  newest('Mới nhất'),
  highest('Điểm cao nhất'),
  lowest('Điểm thấp nhất');

  const ReviewSort(this.label);
  final String label;
}

/// Phần dữ liệu chi tiết đi kèm GET /api/places/{id} mà danh sách không có.
class PlaceDetail {
  final List<WeeklyHour> weeklyHours;

  /// Số đánh giá theo sao, chỉ số 0 = 1 sao.
  final List<int> histogram;

  /// "CN" → [(giờ, % đông)], từ dữ liệu giờ cao điểm.
  final Map<String, List<(int, int)>> popularTimes;
  final List<(String, int)> priceHistogram;
  final int? priceReportCount;
  final bool pricePerNight;
  final String? hotelClass;
  final String? checkin;
  final String? checkout;
  final String? offerDates;
  final List<HotelOffer> offers;
  final List<(String, String)> links;
  final String? plusCode;
  final String? locatedIn;
  final String? googleSummary;
  final String? reviewSummary;
  final List<(String, int?)> reviewTopics;
  final List<AttributeGroup> attributes;
  final List<(String, String, String?)> photos; // (ảnh lớn, ảnh nhỏ, nhóm)
  final List<ReviewModel> reviewPreview;
  final bool isSaved;

  const PlaceDetail({
    this.weeklyHours = const [],
    this.histogram = const [0, 0, 0, 0, 0],
    this.popularTimes = const {},
    this.priceHistogram = const [],
    this.priceReportCount,
    this.pricePerNight = false,
    this.hotelClass,
    this.checkin,
    this.checkout,
    this.offerDates,
    this.offers = const [],
    this.links = const [],
    this.plusCode,
    this.locatedIn,
    this.googleSummary,
    this.reviewSummary,
    this.reviewTopics = const [],
    this.attributes = const [],
    this.photos = const [],
    this.reviewPreview = const [],
    this.isSaved = false,
  });

  static String? _s(dynamic v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  factory PlaceDetail.fromJson(Map<String, dynamic> j) {
    final hist = List<int>.filled(5, 0);
    for (final h in (j['histogram'] as List? ?? const [])) {
      if (h is Map) {
        final s = (h['stars'] as num?)?.toInt() ?? 0;
        if (s >= 1 && s <= 5) hist[s - 1] = (h['count'] as num?)?.toInt() ?? 0;
      }
    }

    final popular = <String, List<(int, int)>>{};
    final days = (j['popularTimes'] is Map) ? (j['popularTimes'] as Map)['days'] : null;
    if (days is Map) {
      for (final e in days.entries) {
        popular['${e.key}'] = [
          for (final v in (e.value as List? ?? const []))
            if (v is List && v.length >= 2) ((v[0] as num).toInt(), (v[1] as num).toInt()),
        ];
      }
    }

    final priceDetails = j['priceDetails'];
    final hotel = j['hotelInfo'] is Map ? j['hotelInfo'] as Map : null;
    final prices = hotel?['prices'] is Map ? hotel!['prices'] as Map : null;

    return PlaceDetail(
      weeklyHours: [for (final w in (j['weeklyHours'] as List? ?? const [])) WeeklyHour.fromJson(w as Map<String, dynamic>)],
      histogram: hist,
      popularTimes: popular,
      priceHistogram: [
        if (priceDetails is Map)
          for (final h in (priceDetails['histogram'] as List? ?? const []))
            if (h is Map) ('${h['range'] ?? ''}', (h['pct'] as num?)?.toInt() ?? 0),
      ],
      priceReportCount: (j['priceReportCount'] as num?)?.toInt(),
      pricePerNight: '${j['priceUnit']}' == 'PerNight',
      hotelClass: _s(hotel?['hotel_class']),
      checkin: _s(hotel?['checkin']),
      checkout: _s(hotel?['checkout']),
      offerDates: _s('${prices?['dates'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ')),
      offers: [
        for (final o in (prices?['offers'] as List? ?? const []))
          if (o is Map) HotelOffer('${o['provider'] ?? ''}', (o['price'] as num?)?.toInt(), '${o['text'] ?? ''}'),
      ]..sort((a, b) => (a.price ?? 1 << 30).compareTo(b.price ?? 1 << 30)),
      links: [
        for (final l in (j['links'] as List? ?? const []))
          if (l is Map && _s(l['href']) != null) (_s(l['text']) ?? _s(l['href'])!, _s(l['href'])!),
      ],
      plusCode: _s(j['plusCode']),
      locatedIn: _s(j['locatedIn']),
      googleSummary: _s(j['googleSummary']),
      reviewSummary: _s(j['googleReviewSummary']),
      reviewTopics: [
        for (final t in (j['reviewTopics'] as List? ?? const []))
          if (t is String)
            (t, null)
          else if (t is Map && _s(t['label'] ?? t['text']) != null)
            (_s(t['label'] ?? t['text'])!, (t['count'] as num?)?.toInt()),
      ],
      attributes: [
        for (final g in (j['attributes'] as List? ?? const []))
          if (g is Map<String, dynamic>) AttributeGroup.fromJson(g),
      ],
      photos: [
        for (final i in (j['images'] as List? ?? const []))
          if (i is Map && _s(i['imageUrl']) != null)
            (
              AppConfig.resolveUrl(_s(i['imageUrl']))!,
              AppConfig.resolveUrl(_s(i['thumbUrl']) ?? _s(i['imageUrl']))!,
              _s(i['category']),
            ),
      ],
      reviewPreview: [
        for (final r in (j['reviewPreview'] as List? ?? const [])) ReviewModel.fromJson(r as Map<String, dynamic>),
      ],
      isSaved: j['isSaved'] == true,
    );
  }
}
