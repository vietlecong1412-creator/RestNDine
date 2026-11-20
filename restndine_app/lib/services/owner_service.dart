import 'package:dio/dio.dart';
import '../models/owner_models.dart';
import '../models/place_model.dart';
import 'api_exception.dart';
import 'api_service.dart';

/// API dành cho chủ quán (/api/owner): quán của tôi, ảnh, banner, hộp thư.
/// Mọi hàm ném [ApiException] kèm thông báo tiếng Việt khi lỗi.
class OwnerService {
  final ApiService _api = ApiService();

  // Tải ảnh lên qua mạng di động có thể lâu hơn mức chờ mặc định
  static final _upload = Options(sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 60));

  Future<List<OwnerPlace>> getMyPlaces() async {
    try {
      final res = await _api.dio.get('/api/owner/places');
      return (res.data as List).map((e) => OwnerPlace.fromJson(e as Map<String, dynamic>)).toList();
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được danh sách quán của bạn.');
    }
  }

  Future<FormData> _form(OwnerPlaceInput input) async {
    final form = FormData.fromMap(input.toFields());
    for (final id in input.categoryIds) {
      form.fields.add(MapEntry('CategoryIds', id.toString()));
    }
    if (input.imagePath != null) {
      form.files.add(MapEntry('Image', await MultipartFile.fromFile(input.imagePath!)));
    }
    return form;
  }

  /// Trả về thông báo của server ("đang chờ Admin duyệt"...).
  Future<String> createPlace(OwnerPlaceInput input) async {
    try {
      final res = await _api.dio.post('/api/owner/places', data: await _form(input), options: _upload);
      return res.data['message'] as String? ?? 'Đã gửi địa điểm.';
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không thêm được địa điểm.');
    }
  }

  Future<String> updatePlace(int id, OwnerPlaceInput input) async {
    try {
      final res = await _api.dio.put('/api/owner/places/$id', data: await _form(input), options: _upload);
      return res.data['message'] as String? ?? 'Đã cập nhật địa điểm.';
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không cập nhật được địa điểm.');
    }
  }

  Future<void> deletePlace(int id) async {
    try {
      await _api.dio.delete('/api/owner/places/$id');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không xoá được địa điểm.');
    }
  }

  Future<PlaceImageModel> addImage(int placeId, String path) async {
    try {
      final form = FormData.fromMap({'image': await MultipartFile.fromFile(path)});
      final res = await _api.dio.post('/api/owner/places/$placeId/images', data: form, options: _upload);
      return PlaceImageModel.fromJson(res.data['image'] as Map<String, dynamic>);
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được ảnh lên.');
    }
  }

  Future<void> deleteImage(int placeId, int imageId) async {
    try {
      await _api.dio.delete('/api/owner/places/$placeId/images/$imageId');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không xoá được ảnh.');
    }
  }

  /// Tải ảnh banner lên và nhận URL thanh toán VNPay để mở bằng trình duyệt.
  Future<String> startBannerCheckout(int placeId, String imagePath) async {
    try {
      final form = FormData.fromMap({'bannerImage': await MultipartFile.fromFile(imagePath)});
      final res = await _api.dio.post('/api/owner/places/$placeId/banner/checkout', data: form, options: _upload);
      final url = res.data['paymentUrl'] as String?;
      if (url == null || url.isEmpty) throw const ApiException('Không tạo được giao dịch thanh toán.');
      return url;
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tạo được giao dịch thanh toán.');
    }
  }

  Future<void> deleteBanner(int placeId) async {
    try {
      await _api.dio.delete('/api/owner/places/$placeId/banner');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không xoá được banner.');
    }
  }

  Future<List<OwnerConversation>> getConversations() async {
    try {
      final res = await _api.dio.get('/api/owner/conversations');
      return (res.data['conversations'] as List)
          .map((e) => OwnerConversation.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được hộp thư.');
    }
  }
}
