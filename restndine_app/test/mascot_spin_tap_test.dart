import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/config/app_theme.dart';
import 'package:restndine_app/models/place_model.dart';
import 'package:restndine_app/screens/map/mascot.dart';

PlaceModel _place(int id) => PlaceModel.fromJson({
      'id': id,
      'name': 'Quán Số $id',
      'latitude': 10.77,
      'longitude': 106.70,
      'categories': const [],
    });

void main() {
  testWidgets('Menu -> "Hôm nay ăn gì?" -> chạm tên quán: mở quán, không lọt xuống bản đồ', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const pin = Rect.fromLTRB(170, 380, 212, 430);
    PlaceModel? opened;
    var mapTaps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Stack(children: [
          Positioned.fill(child: GestureDetector(onTap: () => mapTaps++, behavior: HitTestBehavior.opaque)),
          Positioned.fill(
            child: MapMascot(
              enabled: true,
              reveal: (p) => (pin: pin, top: 200),
              onTarget: (_) {},
              onOpen: (p) => opened = p,
              ask: (_) async => (results: const <(PlaceModel, String?)>[], error: null),
              spinPool: () => [_place(7)],
            ),
          ),
        ]),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Hỏi nhân vật'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.textContaining('Hôm nay ăn gì?'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('Chốt!'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('Quán Số 7'));
    expect(mapTaps, 0, reason: 'chạm tên quán lọt xuống bản đồ');
    expect(opened?.id, 7);
  });
}
