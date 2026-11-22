// Kiểm thử trọn luồng trên máy ảo, nối với backend chạy trên máy (http://10.0.2.2:5229, CSDL SQL Server).
//   flutter drive --no-dds -d emulator-5554 --driver=test_driver/integration_test.dart
//     --target=integration_test/app_test.dart --dart-define=TEST_PASSWORD=<mật khẩu customer1>
// Một luồng duy nhất trên cùng một app (dựng lại app giữa các test làm provider cũ bị dùng sau khi huỷ).
// Không gửi đánh giá thật (luồng gửi đã kiểm thử ở web/API); chỉ kiểm tra form.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:restndine_app/main.dart';
import 'package:restndine_app/screens/auth/login_screen.dart';
import 'package:restndine_app/screens/place_detail/place_detail_screen.dart';

const placeId = 344; // Sushi BON Quận 2: 121 bài đánh giá, có tóm tắt AI
const password = String.fromEnvironment('TEST_PASSWORD');

final reviewsTab = find.descendant(
  of: find.byType(SliverPersistentHeader),
  matching: find.text('Đánh giá'),
);

Future<void> waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return;
  }
  throw TestFailure('Không thấy $finder sau ${timeout.inSeconds}s');
}

void step(String name) => debugPrint('BƯỚC: $name');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('luồng chính của app', (tester) async {
    expect(
      password,
      isNotEmpty,
      reason: 'chạy với --dart-define=TEST_PASSWORD=...',
    );
    await tester.pumpWidget(const RestNDineApp());

    step('mở app vào bản đồ, có 3 tab điều hướng');
    await waitFor(tester, find.text('Bản đồ'));
    for (final t in ['Bản đồ', 'Khám phá', 'Tài khoản']) {
      expect(find.text(t), findsWidgets);
    }

    step('đăng nhập customer1');
    await tester.tap(find.text('Tài khoản').last);
    await tester.pump(const Duration(seconds: 2));
    final logout = find.text('Đăng xuất');
    // Còn phiên cũ thì đăng xuất trước, để lần nào cũng kiểm thử luồng đăng nhập
    if (logout.evaluate().isNotEmpty) {
      await tester.ensureVisible(logout.first);
      await tester.tap(logout.first);
      final confirm = find.widgetWithText(FilledButton, 'Đăng xuất');
      await waitFor(tester, confirm);
      await tester.tap(confirm);
    }
    {
      await waitFor(tester, find.text('Đăng nhập / Đăng ký'));
      await tester.tap(find.text('Đăng nhập / Đăng ký'));
      final email = find.widgetWithText(TextField, 'ten@vidu.com');
      await waitFor(tester, email);
      await tester.enterText(email, 'customer1@gmail.com');
      await tester.enterText(
        find.widgetWithText(TextField, 'Nhập mật khẩu'),
        password,
      );
      // Gửi đúng một lần (Done trên bàn phím gọi _submit). Bấm thêm nút "Đăng nhập" sẽ gửi lần hai,
      // và lần pop thứ hai của màn đăng nhập đóng nhầm màn chi tiết vừa mở.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await waitFor(tester, logout);
    }
    // Chờ màn đăng nhập đóng hẳn trước khi mở trang khác
    final loginDeadline = DateTime.now().add(const Duration(seconds: 20));
    while (find.byType(LoginScreen).evaluate().isNotEmpty &&
        DateTime.now().isBefore(loginDeadline)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(LoginScreen), findsNothing);

    step('link ?place= mở chi tiết: tab, trạng thái mở cửa, tóm tắt AI');
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pushNamed('/?place=$placeId');
    final sw = Stopwatch()..start();
    try {
      await waitFor(tester, reviewsTab, timeout: const Duration(seconds: 90));
    } finally {
      final retry = find.byTooltip('Thử lại').evaluate().isNotEmpty;
      debugPrint(
        'THỜI GIAN mở chi tiết: ${sw.elapsedMilliseconds} ms${retry ? ' · màn hình báo lỗi tải (Thử lại)' : ''}'
        ' · PlaceDetailScreen=${find.byType(PlaceDetailScreen).evaluate().length}'
        ' · Sushi=${find.textContaining('Sushi BON').evaluate().length}'
        ' · tab=${find.text('Tổng quan').evaluate().length}',
      );
    }
    expect(find.textContaining('Sushi BON'), findsWidgets);
    for (final t in ['Tổng quan', 'Đánh giá', 'Giới thiệu', 'Ảnh']) {
      expect(find.text(t), findsWidgets, reason: 'thiếu tab $t');
    }
    expect(
      find.textContaining(
        RegExp(r'Đang mở cửa|Đã đóng cửa|Đóng cửa|Mở cửa lúc'),
      ),
      findsWidgets,
    );
    final scrollable = find
        .descendant(
          of: find.byType(PlaceDetailScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Tóm tắt AI'),
      300,
      scrollable: scrollable,
    );
    expect(find.text('Tóm tắt AI'), findsOneWidget);

    step('form đánh giá không chọn sẵn sao, chưa chọn thì báo lỗi');
    final writeBtn = find.byIcon(Icons.rate_review_outlined).first;
    await tester.scrollUntilVisible(
      find.byIcon(Icons.rate_review_outlined),
      -300,
      scrollable: scrollable,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(writeBtn);
    await waitFor(tester, find.text('Gửi đánh giá'));
    expect(find.text('Chạm vào sao để chấm điểm'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).last,
      'Kiểm thử: món ăn ổn, phục vụ nhanh.',
    );
    await tester.tap(find.text('Gửi đánh giá'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Bạn hãy chọn số sao trước nhé.'), findsOneWidget);
    tester
        .state<NavigatorState>(find.byType(Navigator).last)
        .pop(); // đóng form, không gửi
    await tester.pump(const Duration(seconds: 1));

    step('tab Đánh giá: cuộn hết 100+ bài, đo độ mượt');
    await tester.ensureVisible(reviewsTab);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(reviewsTab);
    await tester.pump(const Duration(seconds: 2));
    final end = find.textContaining(RegExp(r'^Đã hiện \d+ / \d+ bài$'));
    await binding.watchPerformance(() async {
      for (var i = 0; i < 300 && end.evaluate().isEmpty; i++) {
        await tester.fling(scrollable, const Offset(0, -900), 2500);
        await tester.pump(const Duration(milliseconds: 300));
      }
    }, reportKey: 'reviews_scroll');
    await waitFor(tester, end);
    final text = tester.widget<Text>(end).data!;
    debugPrint('KẾT QUẢ: $text');
    final m = RegExp(r'Đã hiện (\d+) / (\d+)').firstMatch(text)!;
    expect(m.group(1), m.group(2), reason: text);
    expect(int.parse(m.group(1)!), greaterThanOrEqualTo(100));
  });
}
