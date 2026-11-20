import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../config/app_theme.dart';
import '../../models/owner_models.dart';
import '../../models/place_model.dart';
import '../../services/api_exception.dart';
import '../../services/owner_service.dart';
import '../../widgets/common.dart';
import 'place_form_screen.dart' show pickPhoto;

/// Ảnh album của một quán: thêm ảnh từ thư viện, xoá ảnh. Ảnh bìa đổi trong "Sửa thông tin".
class PlacePhotosScreen extends StatefulWidget {
  final OwnerPlace item;

  const PlacePhotosScreen({super.key, required this.item});

  @override
  State<PlacePhotosScreen> createState() => _PlacePhotosScreenState();
}

class _PlacePhotosScreenState extends State<PlacePhotosScreen> {
  final OwnerService _service = OwnerService();
  late final List<PlaceImageModel> _images = [...widget.item.place.images];
  bool _uploading = false;
  final Set<int> _deleting = {};

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _add() async {
    final path = await pickPhoto();
    if (path == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final image = await _service.addImage(widget.item.place.id, path);
      if (mounted) setState(() => _images.add(image));
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _delete(PlaceImageModel image) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xoá ảnh này?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Hủy')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Xoá', style: TextStyle(color: ctx.colors.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting.add(image.id));
    try {
      await _service.deleteImage(widget.item.place.id, image.id);
      if (mounted) setState(() => _images.remove(image));
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _deleting.remove(image.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Ảnh album'),
            Text(widget.item.place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _uploading ? null : _add,
        icon: _uploading
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
            : const Icon(Icons.add_photo_alternate_outlined),
        label: Text(_uploading ? 'Đang tải lên…' : 'Thêm ảnh'),
      ),
      body: _images.isEmpty
          ? const EmptyState(
              icon: Icons.photo_library_outlined,
              title: 'Chưa có ảnh album',
              message: 'Thêm ảnh không gian, món ăn để khách xem trong trang quán.',
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: _images.length,
              itemBuilder: (context, i) {
                final image = _images[i];
                final busy = _deleting.contains(image.id);
                return ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CachedNetworkImage(
                        imageUrl: image.imageUrl,
                        fit: BoxFit.cover,
                        memCacheWidth: 500,
                        placeholder: (_, __) => ColoredBox(color: context.colors.skeleton),
                        errorWidget: (_, __, ___) => ColoredBox(
                          color: context.colors.field,
                          child: Icon(Icons.broken_image_outlined, color: context.colors.textMuted),
                        ),
                      ),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Material(
                          color: Colors.black54,
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: 'Xoá ảnh',
                            visualDensity: VisualDensity.compact,
                            onPressed: busy ? null : () => _delete(image),
                            icon: busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
