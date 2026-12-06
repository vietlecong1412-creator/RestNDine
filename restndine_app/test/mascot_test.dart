import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/config/app_theme.dart';
import 'package:restndine_app/models/place_model.dart';
import 'package:restndine_app/screens/map/mascot.dart';
import 'package:restndine_app/services/api_service.dart';

/// Tóm tắt AI giả: chỉ nơi 1 có điểm cộng.
class _AiApi implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final analysis = o.path.endsWith('/1/ai-summary')
        ? {
            'summary': 'Quán phở đông khách.',
            'pros': [
              {'text': 'Nước dùng đậm đà, thịt bò mềm.'},
            ],
          }
        : null;
    return ResponseBody.fromString(jsonEncode({'success': true, 'analysis': analysis}), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

PlaceModel _place(int id) => PlaceModel.fromJson({
      'id': id,
      'name': 'Phở Số $id',
      'latitude': 10.77,
      'longitude': 106.70,
      'rating': 4.5,
      'totalReviews': 120,
      'categories': const [],
    });

void main() {
  testWidgets('Nhân vật: chào, chỉ vào ghim nơi có điểm cộng AI, chạm tên thì mở, bấm ẩn thì biến mất', (tester) async {
    FlutterSecureStorage.setMockInitialValues({}); // ApiService đọc token trước mỗi request
    ApiService().dio.httpClientAdapter = _AiApi();
    tester.view.physicalSize = Size.zero; // mở app chậm: các khung hình đầu chưa biết cỡ màn hình thật
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final key = GlobalKey<MapMascotState>();
    const pin = Rect.fromLTRB(170, 380, 212, 430);
    PlaceModel? revealed, target, opened;
    var mapTaps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Stack(children: [
          // Bản đồ bên dưới: chạm vào hộp thoại không được lọt xuống (lọt xuống thì bỏ chọn / chọn nhầm ghim)
          Positioned.fill(child: GestureDetector(onTap: () => mapTaps++, behavior: HitTestBehavior.opaque)),
          Positioned.fill(
            child: MapMascot(
              key: key,
              enabled: true,
              reveal: (p) {
                revealed = p;
                return (pin: pin, top: 200);
              },
              onTarget: (p) => target = p,
              onOpen: (p) => opened = p,
            ),
          ),
        ]),
      ),
    ));

    // Vừa mở bản đồ: chào trước khi biết cỡ màn hình; có cỡ rồi thì hộp thoại phải nằm ngay trên nhân vật
    await tester.pump(const Duration(milliseconds: 800));
    tester.view.physicalSize = const Size(390, 780);
    await tester.pump();
    final greeting = tester.getRect(find.textContaining('Xin chào'));
    final figure = tester.getRect(find.byTooltip('Ẩn nhân vật'));
    expect(greeting.top, greaterThan(0));
    expect(figure.top - greeting.bottom, inInclusiveRange(0, 40), reason: 'hộp thoại ngay trên nhân vật');

    // Tìm xong: trong 2 nơi chỉ nơi 1 có điểm cộng AI nên nhân vật chọn nơi 1, đưa ghim ra giữa rồi nhảy tới
    key.currentState!.suggest([_place(2), _place(1)]);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(revealed?.id, 1);
    expect(target?.id, 1, reason: 'ghim nơi đang chỉ được tô vàng');
    expect(
      find.textContaining('Sao bạn không thử đến Phở Số 1? Khách khen: nước dùng đậm đà, thịt bò mềm.'),
      findsOneWidget,
    );

    // Chạm tên nơi trong hộp thoại: mở nơi đó, nhân vật thôi chỉ
    await tester.tapOnText(find.textRange.ofSubstring('Phở Số 1'));
    expect(opened?.id, 1);
    expect(target, isNull);
    expect(mapTaps, 0, reason: 'chạm tên nơi không lọt xuống bản đồ');
    await tester.pump(const Duration(seconds: 2));

    // Nút ẩn: nhân vật biến mất
    await tester.tap(find.byTooltip('Ẩn nhân vật'));
    await tester.pump();
    expect(find.byTooltip('Ẩn nhân vật'), findsNothing);

    // Còn nút nhỏ để gọi nhân vật về
    await tester.tap(find.byTooltip('Hiện nhân vật'));
    await tester.pump();
    expect(find.byTooltip('Ẩn nhân vật'), findsOneWidget);
    expect(find.byTooltip('Hiện nhân vật'), findsNothing);
  });
}
