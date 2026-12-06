/// Kết quả so sánh hai nơi từ GET /api/places/compare (Helpers/PlaceCompare.cs trên server).
class PlaceComparison {
  final ComparedPlace a, b;
  final List<ComparedAspect> aspects;

  /// Ưu điểm từng bên theo khía cạnh, giá, điểm sao.
  final List<String> points;

  /// Câu kết luận, vd. "Nhìn chung nghiêng về A: được khen hơn về đồ ăn."
  final String verdict;

  const PlaceComparison({
    required this.a,
    required this.b,
    required this.aspects,
    required this.points,
    required this.verdict,
  });

  factory PlaceComparison.fromJson(Map<String, dynamic> j) => PlaceComparison(
        a: ComparedPlace.fromJson(j['a'] as Map<String, dynamic>),
        b: ComparedPlace.fromJson(j['b'] as Map<String, dynamic>),
        aspects: [
          for (final x in j['aspects'] as List? ?? const [])
            ComparedAspect(x['label'] as String, (x['a'] as num).toInt(), (x['b'] as num).toInt()),
        ],
        points: [for (final p in j['points'] as List? ?? const []) p as String],
        verdict: j['verdict'] as String? ?? '',
      );
}

class ComparedPlace {
  final int id;
  final String name;
  final double? rating;
  final int reviewCount;
  final String? price, openText;
  final bool? isOpen;
  final List<String> pros, cons;

  const ComparedPlace({
    required this.id,
    required this.name,
    this.rating,
    this.reviewCount = 0,
    this.price,
    this.openText,
    this.isOpen,
    this.pros = const [],
    this.cons = const [],
  });

  factory ComparedPlace.fromJson(Map<String, dynamic> j) => ComparedPlace(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String? ?? '',
        rating: (j['rating'] as num?)?.toDouble(),
        reviewCount: (j['reviewCount'] as num?)?.toInt() ?? 0,
        price: j['price'] as String?,
        openText: j['openText'] as String?,
        isOpen: j['isOpen'] as bool?,
        pros: [for (final p in j['pros'] as List? ?? const []) p as String],
        cons: [for (final p in j['cons'] as List? ?? const []) p as String],
      );
}

/// Tỉ lệ khen (%) một khía cạnh ở hai nơi.
class ComparedAspect {
  final String label;
  final int a, b;

  const ComparedAspect(this.label, this.a, this.b);
}
