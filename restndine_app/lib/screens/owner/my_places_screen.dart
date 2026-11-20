import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/app_theme.dart';
import '../../models/owner_models.dart';
import '../../providers/place_provider.dart';
import '../../services/api_exception.dart';
import '../../services/owner_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';
import '../../widgets/place_image.dart';
import '../home/widgets/place_card.dart' show openPlaceDetail;
import 'banner_screen.dart';
import 'owner_inbox_screen.dart';
import 'place_form_screen.dart';
import 'place_photos_screen.dart';

/// "Quán của tôi": các địa điểm chủ quán đang quản lý, kèm trạng thái duyệt, banner và tin chưa đọc.
class MyPlacesScreen extends StatefulWidget {
  const MyPlacesScreen({super.key});

  @override
  State<MyPlacesScreen> createState() => _MyPlacesScreenState();
}

class _MyPlacesScreenState extends State<MyPlacesScreen> {
  final OwnerService _service = OwnerService();
  final TextEditingController _search = TextEditingController();
  List<OwnerPlace>? _places;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await _service.getMyPlaces();
      // Quán cần chú ý lên đầu: có tin chưa đọc, rồi quán nhiều đánh giá, rồi quán mới thêm
      list.sort((a, b) {
        final unread = b.unreadMessages.compareTo(a.unreadMessages);
        if (unread != 0) return unread;
        final pending = (a.isApproved ? 1 : 0).compareTo(b.isApproved ? 1 : 0);
        if (pending != 0) return pending;
        final reviews = b.commentCount.compareTo(a.commentCount);
        return reviews != 0 ? reviews : b.place.id.compareTo(a.place.id);
      });
      if (mounted) setState(() => _places = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Sau khi thêm/sửa/xoá: tải lại danh sách của tôi và danh sách công khai (bản đồ, Khám phá).
  Future<void> _changed(String message) async {
    _snack(message);
    context.read<PlaceProvider>().load();
    await _load();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _add() async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const PlaceFormScreen()),
    );
    if (message != null && mounted) _changed(message);
  }

  Future<void> _edit(OwnerPlace item) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PlaceFormScreen(existing: item)),
    );
    if (message != null && mounted) _changed(message);
  }

  /// Màn hình con (ảnh, banner, hộp thư) chỉ đổi số liệu của tôi, không cần tải lại danh sách công khai.
  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  Future<void> _delete(OwnerPlace item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá địa điểm?'),
        content: Text('"${item.place.name}" cùng ảnh và đánh giá của nó sẽ bị xoá vĩnh viễn.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Hủy')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.colors.danger,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 44),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _service.deletePlace(item.place.id);
      if (mounted) _changed('Đã xoá địa điểm.');
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  void _showActions(OwnerPlace item) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget action(IconData icon, String title, VoidCallback onTap, {String? subtitle, Color? color}) => ListTile(
              leading: Icon(icon, color: color),
              title: Text(title, style: color == null ? null : TextStyle(color: color)),
              subtitle: subtitle == null ? null : Text(subtitle),
              onTap: () {
                Navigator.of(ctx).pop();
                onTap();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(item.place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ctx.text.titleMedium),
                ),
              ),
              action(Icons.edit_outlined, 'Sửa thông tin', () => _edit(item)),
              action(Icons.photo_library_outlined, 'Ảnh album', () => _open(PlacePhotosScreen(item: item)),
                  subtitle: '${item.place.images.length} ảnh'),
              action(Icons.campaign_outlined, 'Banner quảng cáo', () => _open(BannerScreen(item: item)),
                  subtitle: item.banner.label),
              action(
                Icons.forum_outlined,
                'Tin nhắn của khách',
                () => _open(OwnerInboxScreen(placeId: item.place.id, placeName: item.place.name)),
                subtitle: item.unreadMessages > 0 ? '${item.unreadMessages} tin chưa đọc' : null,
              ),
              if (item.isApproved)
                action(Icons.visibility_outlined, 'Xem trang quán', () => openPlaceDetail(context, item.place)),
              action(Icons.delete_outline_rounded, 'Xoá địa điểm', () => _delete(item), color: ctx.colors.danger),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Quán của tôi')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Thêm quán'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final places = _places;
    if (_error != null && places == null) {
      return EmptyState(
        icon: Icons.storefront_outlined,
        title: 'Không tải được danh sách',
        message: _error,
        actionLabel: 'Thử lại',
        onAction: _load,
        tint: context.colors.danger,
      );
    }
    if (places == null) return const Center(child: CircularProgressIndicator());
    if (places.isEmpty) {
      return EmptyState(
        icon: Icons.storefront_outlined,
        title: 'Bạn chưa có địa điểm nào',
        message: 'Thêm quán của bạn để khách tìm thấy trên bản đồ. Địa điểm mới cần Admin duyệt trước khi hiển thị.',
        actionLabel: 'Thêm quán',
        actionIcon: Icons.add_rounded,
        onAction: _add,
      );
    }

    final tokens = foldVietnamese(_query).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final shown = tokens.isEmpty ? places : places.where((p) => p.place.searchScore(tokens) > 0).toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: shown.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) return _header(places.length, shown.length);
          final item = shown[i - 1];
          return _PlaceTile(item: item, onTap: () => _showActions(item));
        },
      ),
    );
  }

  Widget _header(int total, int shown) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Ít quán thì không cần ô tìm
          if (total > 6)
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Tìm trong $total quán của bạn',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Xóa',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 12),
            child: Text(
              _query.isEmpty ? '$total địa điểm' : '$shown / $total địa điểm',
              style: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaceTile extends StatelessWidget {
  final OwnerPlace item;
  final VoidCallback onTap;

  const _PlaceTile({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final place = item.place;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  child: SizedBox(width: 76, height: 76, child: PlaceImage(place: place, displayWidth: 76)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(place.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                      if (place.address != null) ...[
                        const SizedBox(height: 2),
                        Text(place.address!, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          item.isApproved
                              ? Pill(
                                  label: 'Đang hiển thị',
                                  icon: Icons.check_circle_outline_rounded,
                                  color: colors.success,
                                  background: colors.successContainer,
                                )
                              : Pill(
                                  label: 'Chờ duyệt',
                                  icon: Icons.hourglass_top_rounded,
                                  color: colors.warning,
                                  background: colors.warningContainer,
                                ),
                          if (item.commentCount > 0)
                            Pill(
                              label: '${formatRating(item.averageRating ?? 0)} · ${item.commentCount} đánh giá',
                              icon: Icons.star_rounded,
                              color: colors.textSecondary,
                              background: colors.field,
                            ),
                          if (item.banner != BannerState.none)
                            Pill(
                              label: 'Banner: ${item.banner.label.toLowerCase()}',
                              icon: Icons.campaign_outlined,
                              color: colors.textSecondary,
                              background: colors.field,
                            ),
                          if (item.unreadMessages > 0)
                            Pill(
                              label: '${item.unreadMessages} tin mới',
                              icon: Icons.mark_chat_unread_outlined,
                              color: Colors.white,
                              background: colors.brand,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(Icons.more_vert_rounded, color: colors.textMuted, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
