import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/config/app_config.dart';
import 'package:restndine_app/config/app_theme.dart';
import 'package:restndine_app/models/place_model.dart';
import 'package:restndine_app/widgets/place_image.dart';

PlaceModel _place(int id, String slug, {String? imageUrl}) => PlaceModel.fromJson({
      'id': id,
      'name': 'Quán $id',
      'latitude': 10.77,
      'longitude': 106.70,
      'imageUrl': imageUrl,
      'categories': [
        {'id': 1, 'name': slug, 'slug': slug, 'icon': ''},
      ],
    });

Future<void> _pump(WidgetTester tester, PlaceModel place) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Center(child: SizedBox(width: 200, height: 100, child: PlaceImage(place: place))),
      ),
    );

/// Ảnh minh hoạ đang hiện (đường dẫn asset), hoặc null nếu không có.
String? _shownAsset(WidgetTester tester) {
  for (final image in tester.widgetList<Image>(find.byType(Image))) {
    final provider = image.image;
    if (provider is AssetImage) return provider.assetName;
  }
  return null;
}

void main() {
  setUp(PlaceImage.debugResetFailures);

  test('mọi ảnh minh hoạ có trong app, giống hệt ảnh backend dùng cho web', () {
    final assets = PlaceModel.allFallbackAssets.toList();
    expect(assets.length, 61); // 52 ảnh ăn uống / lưu trú + 9 ảnh nhóm vui chơi (28/11/2026)
    for (final path in assets) {
      final asset = File(path);
      final web = File('../wwwroot/images/fallback/${path.split('/').last}');
      expect(asset.existsSync(), isTrue, reason: 'thiếu ${asset.path}');
      expect(asset.readAsBytesSync(), web.readAsBytesSync(), reason: '${asset.path} khác ${web.path}');
    }
  });

  test('dùng ảnh backend chọn sẵn; thiếu thì chọn theo loại như PlaceFallbackImage.cs', () {
    final pho = PlaceModel.fromJson({
      'id': 5, 'name': 'Phở Hoà', 'latitude': 0, 'longitude': 0,
      'fallbackImage': '/images/fallback/pho-bun-2.jpg', 'categories': [],
    });
    expect(pho.fallbackAsset, 'assets/fallback/pho-bun-2.jpg');
    expect(_place(8, 'restaurant').fallbackAsset, 'assets/fallback/com-2.jpg');
    expect(_place(9, 'cafe').fallbackAsset, 'assets/fallback/cafe-2.jpg');
    expect(_place(11, 'hotel').fallbackAsset, 'assets/fallback/khach-san-2.jpg');
  });

  test('link lỗi không được thử lại ngay, link khác không bị ảnh hưởng', () {
    const dead = 'https://lh3.googleusercontent.com/gps-cs-s/het-han=w800-h500-k-no';
    expect(PlaceImage.isWorthTrying(null), isFalse);
    expect(PlaceImage.isWorthTrying('  '), isFalse);
    expect(PlaceImage.isWorthTrying(dead), isTrue);

    PlaceImage.markFailed(dead);
    expect(PlaceImage.isWorthTrying(dead), isFalse);
    expect(PlaceImage.isWorthTrying('https://example.com/khac.jpg'), isTrue);
  });

  test('ảnh lưu trên backend (đường dẫn tương đối) được đổi thành URL đầy đủ, link ngoài giữ nguyên', () {
    final own = _place(1, 'cafe', imageUrl: '/images/places/gm-1-1.jpg');
    expect(own.imageUrl, '${AppConfig.baseUrl}/images/places/gm-1-1.jpg');
    expect(AppConfig.isOwnUrl(own.imageUrl!), isTrue);

    const external = 'https://lh3.googleusercontent.com/proxy/abc=w800-h500-k-no';
    expect(_place(2, 'cafe', imageUrl: external).imageUrl, external);
    expect(AppConfig.isOwnUrl(external), isFalse);
    expect(_place(3, 'cafe').imageUrl, isNull);

    final withAlbum = PlaceModel.fromJson({
      'id': 4,
      'name': 'Quán 4',
      'latitude': 10.77,
      'longitude': 106.70,
      'imageUrl': '/images/places/gm-4-1.jpg',
      'images': [
        {'id': 1, 'imageUrl': '/images/places/gm-4-2.jpg'},
        {'id': 2, 'imageUrl': '/images/places/gm-4-1.jpg'},
      ],
    });
    expect(withAlbum.galleryUrls, [
      '${AppConfig.baseUrl}/images/places/gm-4-1.jpg',
      '${AppConfig.baseUrl}/images/places/gm-4-2.jpg',
    ]);
  });

  testWidgets('địa điểm không có ảnh: hiện ảnh minh hoạ, không gọi mạng', (tester) async {
    final place = _place(9, 'cafe');
    await _pump(tester, place);

    expect(_shownAsset(tester), place.fallbackAsset);
    expect(find.byType(CachedNetworkImage), findsNothing);
  });

  testWidgets('link ảnh đã lỗi: hiện thẳng ảnh minh hoạ, không gọi mạng lần nữa', (tester) async {
    const dead = 'https://lh3.googleusercontent.com/gps-cs-s/het-han=w800-h500-k-no';
    final place = _place(11, 'hotel', imageUrl: dead);
    PlaceImage.markFailed(dead);
    await _pump(tester, place);

    expect(_shownAsset(tester), place.fallbackAsset);
    expect(find.byType(CachedNetworkImage), findsNothing);
  });
}
