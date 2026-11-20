import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/utils/deep_link.dart';

void main() {
  test('đọc id từ link chia sẻ', () {
    expect(placeIdFromLink('/?place=12'), 12);
    expect(placeIdFromLink('http://10.0.2.2:5229/?place=2997'), 2997);
    expect(placeIdFromLink('/Place/Details/45'), 45);
    expect(placeIdFromLink('/place/details/45?x=1'), 45);
    expect(placeIdFromLink('/'), isNull);
    expect(placeIdFromLink('/?place=abc'), isNull);
    expect(placeIdFromLink(null), isNull);
  });
}
