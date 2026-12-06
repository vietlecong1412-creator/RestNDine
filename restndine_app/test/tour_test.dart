import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:restndine_app/models/place_model.dart';
import 'package:restndine_app/screens/tour/tour_screen.dart';

PlaceModel _p(int id, double lng) => PlaceModel.fromJson({
      'id': id,
      'name': 'Quán $id',
      'latitude': 10.8,
      'longitude': lng,
      'bannerStatus': 0,
      'categories': [],
    });

void main() {
  // Bốn quán trên một đường thẳng: 1 ở 106.70, 2 ở 106.73, 3 ở 106.71, 4 ở 106.72
  final places = [_p(1, 106.70), _p(2, 106.73), _p(3, 106.71), _p(4, 106.72)];

  test('không có vị trí: đi từ quán đầu, luôn tới quán gần nhất', () {
    expect(tourOrder(places).map((p) => p.id), [1, 3, 4, 2]);
  });

  test('có vị trí: bắt đầu từ quán gần mình nhất', () {
    expect(tourOrder(places, start: const LatLng(10.8, 106.74)).map((p) => p.id), [2, 4, 3, 1]);
  });

  test('danh sách rỗng', () => expect(tourOrder(const []), isEmpty));
}
