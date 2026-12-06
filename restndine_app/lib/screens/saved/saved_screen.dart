import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/app_config.dart';
import '../../config/app_theme.dart';
import '../../models/place_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/place_provider.dart';
import '../../services/api_exception.dart';
import '../../services/place_service.dart';
import '../../widgets/place_image.dart';
import '../../utils/launcher.dart';
import '../home/widgets/place_card.dart';
import '../tour/tour_screen.dart';

/// Danh sách "Đã lưu" (danh sách mặc định "Yêu thích"): lưu gần nhất trước, bấm ★ để bỏ lưu.
class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  final _service = PlaceService();
  final Set<int> _busy = {};

  Future<void> _refresh() =>
      context.read<PlaceProvider>().loadSaved(signedIn: context.read<AuthProvider>().isAuthenticated);

  Future<void> _unsave(PlaceModel place) async {
    if (!_busy.add(place.id)) return;
    setState(() {});
    final prov = context.read<PlaceProvider>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await _service.setSaved(place.id, false);
      prov.markSaved(place.id, saved);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text('Đã bỏ lưu "${place.name}"'),
          // Snackbar có nút thì mặc định không tự tắt
          persist: false,
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'Hoàn tác',
            onPressed: () async {
              try {
                prov.markSaved(place.id, await _service.setSaved(place.id, true));
              } on ApiException catch (e) {
                messenger.showSnackBar(SnackBar(content: Text(e.message)));
              }
            },
          ),
        ));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      _busy.remove(place.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _share() async {
    try {
      final path = await _service.shareSavedPath();
      if (mounted) await Launcher.copy(context, '${AppConfig.baseUrl}$path', 'liên kết danh sách');
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<PlaceProvider>();
    final places = prov.savedPlaces;
    final loading = !prov.hasSavedList || (!prov.hasLoaded && prov.isLoading);

    return Scaffold(
      appBar: AppBar(
        title: Text(places.isEmpty ? 'Đã lưu' : 'Đã lưu (${places.length})'),
        actions: [
          if (places.where((p) => p.hasValidLocation).length >= 2)
            IconButton(
              tooltip: 'Lộ trình food tour',
              icon: const Icon(Icons.route_rounded),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => TourScreen(places: places))),
            ),
          if (places.isNotEmpty)
            IconButton(tooltip: 'Chia sẻ danh sách', icon: const Icon(Icons.ios_share_rounded), onPressed: _share),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : places.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(32, 96, 32, 32),
                    children: [
                      Icon(Icons.star_outline_rounded, size: 56, color: context.colors.textMuted),
                      const SizedBox(height: 12),
                      Text('Chưa lưu địa điểm nào',
                          textAlign: TextAlign.center, style: context.text.titleMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Bấm "Lưu" ở trang chi tiết để giữ lại quán bạn muốn ghé.',
                        textAlign: TextAlign.center,
                        style: context.text.bodyMedium!.copyWith(color: context.colors.textMuted),
                      ),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: places.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, indent: 116),
                    itemBuilder: (_, i) => _SavedTile(
                      place: places[i],
                      busy: _busy.contains(places[i].id),
                      onUnsave: () => _unsave(places[i]),
                    ),
                  ),
      ),
    );
  }
}

class _SavedTile extends StatelessWidget {
  final PlaceModel place;
  final bool busy;
  final VoidCallback onUnsave;

  const _SavedTile({required this.place, required this.busy, required this.onUnsave});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => openPlaceDetail(context, place),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: SizedBox(width: 88, height: 88, child: PlaceImage(place: place, displayWidth: 88)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(place.name,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                  const SizedBox(height: 3),
                  PlaceRatingLine(place: place),
                  const SizedBox(height: 3),
                  PlaceMetaLine(place: place),
                  if (PlaceOpenStatusLine.hasStatus(place)) ...[
                    const SizedBox(height: 3),
                    PlaceOpenStatusLine(place: place),
                  ],
                ],
              ),
            ),
            IconButton(
              tooltip: 'Bỏ lưu',
              onPressed: busy ? null : onUnsave,
              icon: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.star_rounded, color: context.scheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}
