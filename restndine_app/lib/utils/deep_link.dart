/// Lấy id địa điểm từ link chia sẻ: "/?place=12", "/Place/Details/12" (có thể kèm máy chủ).
int? placeIdFromLink(String? link) {
  if (link == null || link.isEmpty) return null;
  final uri = Uri.tryParse(link);
  if (uri == null) return null;
  final q = int.tryParse(uri.queryParameters['place'] ?? '');
  if (q != null && q > 0) return q;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (seg.length == 3 && seg[0].toLowerCase() == 'place' && seg[1].toLowerCase() == 'details') {
    final id = int.tryParse(seg[2]);
    if (id != null && id > 0) return id;
  }
  return null;
}

/// Id địa điểm từ link đã mở app lúc khởi động; MainShell lấy ra (một lần) sau khung hình đầu.
int? pendingLaunchPlaceId;
