import 'package:latlong2/latlong.dart';

// Không làm tròn: mặc định thư viện làm tròn kết quả, các quán gần nhau sẽ bị xếp sai thứ tự
const _distance = Distance(roundResult: false);

double _km(LatLng a, LatLng b) => _distance.distance(a, b) / 1000;

/// Các điểm mà bản đồ nên thu phóng tới sau khi tìm kiếm.
///
/// Kết quả có thể trải khắp cả nước (cùng một từ khoá khớp quán ở Hà Nội lẫn TP.HCM); gom hết vào
/// khung nhìn thì bản đồ lùi ra cả Việt Nam và không thấy gì. Người tìm muốn thấy quán gần mình,
/// nên chỉ lấy [maxPoints] kết quả gần [user] nhất, và bỏ những kết quả cách kết quả gần nhất
/// quá [maxSpreadKm] (đã sang vùng khác). Chưa biết vị trí thì lấy quanh cụm kết quả đông nhất.
List<LatLng> searchFocusPoints(
  List<LatLng> points, {
  LatLng? user,
  int maxPoints = 12,
  double maxSpreadKm = 20,
}) {
  if (points.length <= 1) return points;
  final anchor = user ?? _densestPoint(points, maxSpreadKm);
  final byDistance = [
    for (final p in points) (point: p, km: _km(anchor, p)),
  ]..sort((a, b) => a.km.compareTo(b.km));
  final nearest = byDistance.first.point;
  return [
    for (final e in byDistance.take(maxPoints))
      if (_km(nearest, e.point) <= maxSpreadKm) e.point,
  ];
}

/// Điểm có nhiều kết quả khác nằm quanh nó nhất (trong [radiusKm]).
LatLng _densestPoint(List<LatLng> points, double radiusKm) {
  // Đủ để tìm ra cụm chính mà không phải so từng cặp trên cả nghìn kết quả
  final sample = points.length > 300 ? points.sublist(0, 300) : points;
  // 1 độ vĩ ≈ 111 km; so sánh thô theo độ là đủ để đếm hàng xóm
  final radiusDeg = radiusKm / 111;
  var best = sample.first, bestCount = -1;
  for (final a in sample) {
    var count = 0;
    for (final b in sample) {
      if ((a.latitude - b.latitude).abs() <= radiusDeg && (a.longitude - b.longitude).abs() <= radiusDeg) count++;
    }
    if (count > bestCount) {
      best = a;
      bestCount = count;
    }
  }
  return best;
}
