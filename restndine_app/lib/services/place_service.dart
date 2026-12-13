import 'package:dio/dio.dart';

import '../models/category_model.dart';
import '../models/place_detail.dart';
import '../models/place_comparison.dart';
import '../models/place_model.dart';
import '../utils/formatters.dart';
import 'api_exception.dart';
import 'api_service.dart';

/// Kết quả bấm "Hữu ích" cho một bình luận.
class HelpfulVoteResult {
  final int? helpfulCount;
  final bool alreadyVoted;
  final String? error;

  const HelpfulVoteResult({this.helpfulCount, this.alreadyVoted = false, this.error});

  bool get success => helpfulCount != null;
}

class PlaceService {
  final ApiService _api = ApiService();

  Future<List<CategoryModel>> getCategories() async {
    try {
      final response = await _api.dio.get('/api/places/categories');
      if (response.data is List) {
        return (response.data as List).map((e) => CategoryModel.fromJson(e as Map<String, dynamic>)).toList();
      }
      return [];
    } catch (_) {
      // Thiếu danh mục thì vẫn xem được địa điểm, không chặn màn hình
      return [];
    }
  }

  /// Toàn bộ địa điểm đã duyệt; tìm kiếm và lọc làm tại máy để phản hồi tức thì.
  /// Ném [ApiException] khi lỗi để giao diện phân biệt "lỗi mạng" với "không có kết quả".
  Future<List<PlaceModel>> getPlaces() async {
    try {
      final response = await _api.dio.get('/api/places');
      if (response.data is List) {
        return (response.data as List).map((e) => PlaceModel.fromJson(e as Map<String, dynamic>)).toList();
      }
      throw const ApiException('Dữ liệu trả về không hợp lệ.');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được danh sách địa điểm.');
    }
  }

  /// Tiện ích phổ biến nhất (nhãn + số nơi có), dùng cho bộ lọc "Tiện ích".
  Future<List<(String, int)>> getAmenities({int top = 30}) async {
    try {
      final response = await _api.dio.get('/api/places/amenities', queryParameters: {'top': top});
      if (response.data is List) {
        return [
          for (final e in response.data as List)
            if (e is Map && e['label'] is String) (e['label'] as String, (e['count'] as num?)?.toInt() ?? 0),
        ];
      }
    } catch (_) {}
    return const [];
  }

  /// Id các nơi có đủ mọi tiện ích trong [labels] (lọc ở server vì danh sách không kèm tiện ích).
  Future<Set<int>> getPlaceIdsWithAmenities(List<String> labels) async {
    try {
      final response = await _api.dio.get('/api/places', queryParameters: {'amenities': labels});
      if (response.data is List) {
        return {
          for (final e in response.data as List)
            if (e is Map && e['id'] is int) e['id'] as int,
        };
      }
      throw const ApiException('Dữ liệu trả về không hợp lệ.');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không lọc được theo tiện ích.');
    }
  }

  Future<PlaceModel> getPlaceDetail(int id) async {
    try {
      final response = await _api.dio.get('/api/places/$id');
      return PlaceModel.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được thông tin địa điểm.');
    }
  }

  /// Chi tiết đầy đủ: thông tin cơ bản (PlaceModel) + phần chỉ màn chi tiết cần (giờ theo tuần, tiện ích...).
  Future<(PlaceModel, PlaceDetail)> getPlaceDetailFull(int id) async {
    try {
      final response = await _api.dio.get('/api/places/$id');
      final json = response.data as Map<String, dynamic>;
      return (PlaceModel.fromJson(json), PlaceDetail.fromJson(json));
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được thông tin địa điểm.');
    }
  }

  /// Các ý "điểm cộng" trong tóm tắt AI của địa điểm (nhân vật gợi ý trên bản đồ nói ra);
  /// rỗng nếu nơi đó chưa được phân tích hoặc lỗi mạng.
  Future<List<String>> getAiPros(int id) async {
    try {
      final response = await _api.dio.get('/api/places/$id/ai-summary');
      return [
        for (final p in AiAnalysis.fromJson(response.data['analysis'])?.pros ?? const <AiPoint>[])
          if (p.text.trim().isNotEmpty) p.text.trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Một lượt chat với trợ lý AI (POST /api/assistant/chat, Controllers/AssistantController.cs).
  /// [messages]: cả hội thoại {role: user|assistant, text}; [seen]: id các quán đã được gợi ý (ưu tiên quán khác).
  /// Trả nguyên JSON: reply, places [{id, name, km, tag, reason}], quickReplies, remembered.
  /// Ném [ApiException] kèm lời báo của server (vd. trợ lý AI chưa bật).
  Future<Map<String, dynamic>> assistantChat(
    List<Map<String, String>> messages, {
    double? lat,
    double? lng,
    bool center = false,
    List<int> seen = const [],
  }) async {
    try {
      final response = await _api.dio.post(
        '/api/assistant/chat',
        data: {'messages': messages, 'lat': lat, 'lng': lng, 'center': center, 'seen': seen},
        // Qwen hiểu câu + viết lời tư vấn: thường 5–10 giây, lần đầu sau khi bật lâu hơn
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      return response.data as Map<String, dynamic>;
    } catch (e) {
      throw ApiException.from(e, fallback: 'Mình chưa trả lời được, bạn thử lại sau nhé.');
    }
  }

  /// So sánh hai nơi (GET /api/places/compare, cùng cách so với trang web).
  Future<PlaceComparison> compare(int a, int b) async {
    try {
      final response = await _api.dio.get('/api/places/compare', queryParameters: {'a': a, 'b': b});
      return PlaceComparison.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không so sánh được hai địa điểm.');
    }
  }

  /// Bài đánh giá theo trang (cuộn vô hạn), có sắp xếp và lọc.
  Future<ReviewPage> getReviews(
    int placeId, {
    ReviewSort sort = ReviewSort.relevant,
    int page = 1,
    int pageSize = 10,
    Set<int> stars = const {},
    String? query,
    bool withPhotos = false,
  }) async {
    try {
      final response = await _api.dio.get(
        '/api/places/$placeId/reviews',
        queryParameters: {
          'sort': sort.name,
          'page': page,
          'pageSize': pageSize,
          if (stars.isNotEmpty) 'stars': stars.toList(),
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
          if (withPhotos) 'withPhotos': true,
        },
      );
      return ReviewPage.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được bài đánh giá.');
    }
  }

  /// Các nơi đã lưu (mới lưu trước): id → thời điểm lưu.
  Future<Map<int, DateTime>> getSavedIds() async {
    try {
      final response = await _api.dio.get('/api/saved');
      final result = <int, DateTime>{};
      for (final i in (response.data['items'] as List? ?? const [])) {
        if (i is! Map) continue;
        final id = ((i['place'] as Map?)?['id'] as num?)?.toInt();
        if (id != null) result.putIfAbsent(id, () => parseServerDate(i['createdAt']) ?? DateTime.now());
      }
      return result;
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tải được danh sách đã lưu.');
    }
  }

  /// Đường dẫn công khai (vd. /danh-sach/CfDJ8…) xem danh sách "Yêu thích"; ai có link cũng xem được.
  Future<String> shareSavedPath() async {
    try {
      final response = await _api.dio.get('/api/saved/share');
      return response.data['path'] as String;
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không tạo được link chia sẻ.');
    }
  }

  /// Lưu / bỏ lưu vào danh sách "Yêu thích"; trả về trạng thái mới.
  Future<bool> setSaved(int placeId, bool saved) async {
    try {
      final response = saved
          ? await _api.dio.post('/api/saved/$placeId')
          : await _api.dio.delete('/api/saved/$placeId');
      return response.data['saved'] == true;
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không lưu được địa điểm.');
    }
  }

  /// Ném [ApiException] kèm lý do khi server từ chối.
  Future<PlaceCommentModel> addComment(int placeId, String content, int rating) async {
    try {
      final response = await _api.dio.post(
        '/api/places/$placeId/comments',
        data: {'content': content, 'rating': rating},
      );
      if (response.data['success'] == true && response.data['comment'] != null) {
        return PlaceCommentModel.fromJson(response.data['comment']);
      }
      throw ApiException(response.data['message'] ?? 'Không gửi được đánh giá.');
    } catch (e) {
      throw ApiException.from(e, fallback: 'Không gửi được đánh giá. Vui lòng thử lại.');
    }
  }

  Future<HelpfulVoteResult> voteCommentHelpful(int commentId) async {
    try {
      final response = await _api.dio.post('/api/places/comments/$commentId/helpful');
      if (response.data['success'] == true) {
        return HelpfulVoteResult(helpfulCount: response.data['helpfulCount'] as int?);
      }
      return const HelpfulVoteResult(error: 'Không ghi nhận được bình chọn.');
    } catch (e) {
      final err = ApiException.from(e, fallback: 'Không ghi nhận được bình chọn.');
      // Server trả 400 khi người dùng đã bình chọn bình luận này
      return HelpfulVoteResult(alreadyVoted: err.statusCode == 400, error: err.message);
    }
  }
}
