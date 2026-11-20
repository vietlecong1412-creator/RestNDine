import 'package:flutter_test/flutter_test.dart';
import 'package:restndine_app/models/owner_models.dart';

void main() {
  test('đọc địa điểm của chủ quán kèm trạng thái duyệt, đánh giá và tin chưa đọc', () {
    final item = OwnerPlace.fromJson({
      'id': 7,
      'name': 'Quán Thử',
      'latitude': 10.85,
      'longitude': 106.76,
      'bannerStatus': 1,
      'isApproved': false,
      'commentCount': 12,
      'averageRating': 4.3,
      'unreadMessages': 2,
      'categories': [
        {'id': 3, 'name': 'Quán cà phê', 'slug': 'cafe', 'icon': ''},
      ],
      'images': [
        {'id': 5, 'imageUrl': '/images/places/a.jpg'},
      ],
    });

    expect(item.place.name, 'Quán Thử');
    expect(item.isApproved, isFalse);
    expect(item.banner, BannerState.pending);
    expect(item.commentCount, 12);
    expect(item.averageRating, 4.3);
    expect(item.unreadMessages, 2);
    expect(item.place.images.single.id, 5);
  });

  test('thiếu số liệu thì coi như chưa có gì, không lỗi', () {
    final item = OwnerPlace.fromJson({'id': 1, 'name': 'A', 'latitude': 1.0, 'longitude': 2.0});
    expect(item.isApproved, isFalse);
    expect(item.banner, BannerState.none);
    expect(item.commentCount, 0);
    expect(item.averageRating, isNull);
  });

  test('chỉ được gửi yêu cầu banner khi chưa có hoặc bị từ chối', () {
    expect(BannerState.of(0).canRequest, isTrue);
    expect(BannerState.of(1).canRequest, isFalse);
    expect(BannerState.of(2).canRequest, isFalse);
    expect(BannerState.of(3).canRequest, isTrue);
    expect(BannerState.of(99), BannerState.none);
  });

  test('đọc một cuộc trò chuyện trong hộp thư', () {
    final c = OwnerConversation.fromJson({
      'placeId': 9,
      'placeName': 'Quán B',
      'customerId': 'u1',
      'customerName': 'Lan',
      'lastMessage': 'Quán còn bàn không?',
      'lastMessageMine': false,
      'lastMessageAt': '2026-11-11T03:00:00Z',
      'unreadCount': 3,
    });
    expect(c.customerName, 'Lan');
    expect(c.unreadCount, 3);
    expect(c.lastMessageMine, isFalse);
    expect(c.lastMessageAt.toUtc(), DateTime.utc(2026, 11, 11, 3));
  });

  test('form gửi lên: toạ độ dùng dấu chấm, bỏ các ô để trống', () {
    const input = OwnerPlaceInput(
      name: 'Quán C',
      latitude: 10.5,
      longitude: 106.25,
      phoneNumber: '0900000000',
      categoryIds: [1],
    );
    expect(input.toFields(), {
      'Name': 'Quán C',
      'Latitude': '10.5',
      'Longitude': '106.25',
      'PhoneNumber': '0900000000',
    });
  });
}
