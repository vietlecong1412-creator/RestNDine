import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:restndine_app/screens/map/search_focus.dart';

const _thuDuc = LatLng(10.85, 106.76);
final _hcm = [for (var i = 0; i < 5; i++) LatLng(10.78 + i * 0.01, 106.70 + i * 0.01)];
final _haNoi = [for (var i = 0; i < 3; i++) LatLng(21.02 + i * 0.01, 105.84)];

void main() {
  test('kết quả ở cả hai miền: chỉ thu phóng tới các quán gần người dùng', () {
    final focus = searchFocusPoints([..._haNoi, ..._hcm], user: _thuDuc);
    expect(focus.toSet(), _hcm.toSet());
  });

  test('chỉ có kết quả ở tỉnh khác: vẫn đưa tới cụm đó thay vì đứng yên', () {
    expect(searchFocusPoints(_haNoi, user: _thuDuc).toSet(), _haNoi.toSet());
  });

  test('nhiều kết quả gần: chỉ lấy số quán gần nhất', () {
    final many = [for (var i = 0; i < 40; i++) LatLng(10.85 + i * 0.001, 106.76)];
    final focus = searchFocusPoints(many, user: _thuDuc);
    expect(focus, many.take(12).toList());
  });

  test('chưa biết vị trí: thu phóng tới cụm đông kết quả nhất', () {
    final focus = searchFocusPoints([..._haNoi, ..._hcm]);
    expect(focus.toSet(), _hcm.toSet());
  });

  test('không hoặc một kết quả: giữ nguyên', () {
    expect(searchFocusPoints(const []), isEmpty);
    expect(searchFocusPoints([_thuDuc]), [_thuDuc]);
  });
}
