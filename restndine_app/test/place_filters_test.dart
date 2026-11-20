import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/models/place_model.dart';
import 'package:restndine_app/utils/formatters.dart';

PlaceModel _p(Map<String, dynamic> extra) => PlaceModel.fromJson({
      'id': 1,
      'name': 'Quán thử',
      'latitude': 10.8,
      'longitude': 106.7,
      'bannerStatus': 0,
      'categories': [],
      ...extra,
    });

void main() {
  test('đọc trường kiểu Google Maps từ /api/places', () {
    final p = _p({
      'rating': 4.5,
      'reviewCount': 1311,
      'googleCategory': 'Nhà hàng Phương Tây',
      'priceText': '200.000 ₫–800.000 ₫/người',
      'priceLevel': 2,
      'openNow': true,
      'openStatus': 'Đang mở cửa · Đóng cửa lúc 23:00',
      'businessStatus': 1,
      'thumbUrl': 'https://lh3.googleusercontent.com/x=w320',
    });
    expect(p.averageRating, 4.5);
    expect(p.reviewCount, 1311);
    expect(p.typeLabel, 'Nhà hàng Phương Tây');
    expect(p.shortPrice, '200–800 N ₫/người');
    expect(p.openNow, isTrue);
    expect(p.thumbUrl, endsWith('=w320'));
  });

  test('giá gọn: dưới / từ', () {
    expect(_p({'priceText': 'Dưới 100.000 ₫/người'}).shortPrice, 'Dưới 100 N ₫/người');
    expect(_p({'priceText': 'Trên 509.311 ₫/đêm'}).shortPrice, 'Từ 509 N ₫/đêm');
    expect(_p({'priceRange': 'Liên hệ'}).shortPrice, isNull);
  });

  test('server cũ không có rating thì tính từ bình luận', () {
    final p = _p({});
    expect(p.reviewCount, 0);
    expect(p.averageRating, 0);
  });

  test('formatThousands', () {
    expect(formatThousands(9736), '9.736');
    expect(formatThousands(34619), '34.619');
    expect(formatThousands(999), '999');
    expect(formatThousands(1000000), '1.000.000');
  });
}
