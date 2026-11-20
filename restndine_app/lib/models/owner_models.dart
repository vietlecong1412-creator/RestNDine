import '../utils/formatters.dart';
import 'place_model.dart';

/// Trạng thái banner quảng cáo của một địa điểm (khớp enum BannerStatus ở backend).
enum BannerState {
  none('Chưa có banner'),
  pending('Chờ Admin duyệt'),
  active('Đang chạy'),
  rejected('Bị từ chối');

  final String label;
  const BannerState(this.label);

  static BannerState of(int value) => value >= 0 && value < values.length ? values[value] : none;

  /// Chưa có hoặc bị từ chối thì được gửi yêu cầu mới (cùng quy tắc với BannerPaymentService).
  bool get canRequest => this == none || this == rejected;
}

/// Một địa điểm trong "Quán của tôi": thông tin địa điểm kèm số liệu chỉ chủ quán cần.
class OwnerPlace {
  final PlaceModel place;

  /// Chưa duyệt thì chỉ chủ quán và Admin thấy địa điểm.
  final bool isApproved;
  final int commentCount;
  final double? averageRating;
  final int unreadMessages;

  const OwnerPlace({
    required this.place,
    required this.isApproved,
    this.commentCount = 0,
    this.averageRating,
    this.unreadMessages = 0,
  });

  BannerState get banner => BannerState.of(place.bannerStatus);

  factory OwnerPlace.fromJson(Map<String, dynamic> json) => OwnerPlace(
        place: PlaceModel.fromJson(json),
        isApproved: json['isApproved'] == true,
        commentCount: json['commentCount'] is int ? json['commentCount'] as int : 0,
        averageRating: json['averageRating'] is num ? (json['averageRating'] as num).toDouble() : null,
        unreadMessages: json['unreadMessages'] is int ? json['unreadMessages'] as int : 0,
      );
}

/// Một cuộc trò chuyện trong hộp thư của chủ quán: một khách nhắn về một quán.
class OwnerConversation {
  final int placeId;
  final String placeName;
  final String customerId;
  final String customerName;
  final String lastMessage;
  final bool lastMessageMine;
  final DateTime lastMessageAt;
  final int unreadCount;

  const OwnerConversation({
    required this.placeId,
    required this.placeName,
    required this.customerId,
    required this.customerName,
    required this.lastMessage,
    required this.lastMessageMine,
    required this.lastMessageAt,
    required this.unreadCount,
  });

  factory OwnerConversation.fromJson(Map<String, dynamic> json) => OwnerConversation(
        placeId: json['placeId'] is int ? json['placeId'] as int : 0,
        placeName: json['placeName'] ?? '',
        customerId: json['customerId'] ?? '',
        customerName: json['customerName'] ?? 'Khách hàng',
        lastMessage: json['lastMessage'] ?? '',
        lastMessageMine: json['lastMessageMine'] == true,
        lastMessageAt: parseServerDate(json['lastMessageAt']) ?? DateTime.now(),
        unreadCount: json['unreadCount'] is int ? json['unreadCount'] as int : 0,
      );
}

/// Dữ liệu form thêm/sửa địa điểm gửi lên server.
class OwnerPlaceInput {
  final String name;
  final String? address;
  final String? description;
  final double latitude;
  final double longitude;
  final String? priceRange;
  final String? phoneNumber;
  final String? openingHours;
  final String? website;
  final int? starRating;
  final String? amenities;
  final List<int> categoryIds;

  /// Đường dẫn ảnh bìa mới chọn từ máy; null = giữ ảnh hiện tại.
  final String? imagePath;

  const OwnerPlaceInput({
    required this.name,
    this.address,
    this.description,
    required this.latitude,
    required this.longitude,
    this.priceRange,
    this.phoneNumber,
    this.openingHours,
    this.website,
    this.starRating,
    this.amenities,
    required this.categoryIds,
    this.imagePath,
  });

  /// Các trường dạng chữ của multipart form (không gồm file ảnh và danh mục).
  Map<String, String> toFields() => {
        'Name': name,
        'Latitude': latitude.toString(),
        'Longitude': longitude.toString(),
        'Address': ?address,
        'Description': ?description,
        'PriceRange': ?priceRange,
        'PhoneNumber': ?phoneNumber,
        'OpeningHours': ?openingHours,
        'Website': ?website,
        if (starRating != null) 'StarRating': starRating.toString(),
        'Amenities': ?amenities,
      };
}
