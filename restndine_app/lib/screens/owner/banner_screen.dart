import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../config/app_config.dart';
import '../../config/app_theme.dart';
import '../../models/owner_models.dart';
import '../../services/api_exception.dart';
import '../../services/owner_service.dart';
import '../../services/place_service.dart';
import '../../utils/launcher.dart';
import 'place_form_screen.dart' show pickPhoto;

/// Banner quảng cáo của một quán: chọn ảnh, thanh toán qua VNPay (mở trình duyệt), theo dõi trạng thái.
class BannerScreen extends StatefulWidget {
  final OwnerPlace item;

  const BannerScreen({super.key, required this.item});

  @override
  State<BannerScreen> createState() => _BannerScreenState();
}

class _BannerScreenState extends State<BannerScreen> with WidgetsBindingObserver {
  /// Giá một banner, khớp BannerPaymentService.BannerPriceVnd ở backend.
  static const priceLabel = '100.000 đ';

  final OwnerService _service = OwnerService();
  late BannerState _state = widget.item.banner;
  late String? _bannerUrl = AppConfig.resolveUrl(widget.item.place.bannerUrl);
  String? _imagePath;
  bool _busy = false;
  bool _awaitingPayment = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Thanh toán xong ở trình duyệt rồi quay lại app: tự kiểm tra trạng thái mới.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingPayment) _refresh();
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _refresh() async {
    try {
      final place = await PlaceService().getPlaceDetail(widget.item.place.id);
      if (!mounted) return;
      setState(() {
        _state = BannerState.of(place.bannerStatus);
        _bannerUrl = AppConfig.resolveUrl(place.bannerUrl);
        if (!_state.canRequest) {
          _awaitingPayment = false;
          _imagePath = null;
        }
      });
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  Future<void> _pick() async {
    final path = await pickPhoto();
    if (path != null && mounted) setState(() => _imagePath = path);
  }

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      final url = await _service.startBannerCheckout(widget.item.place.id, _imagePath!);
      if (!mounted) return;
      setState(() => _awaitingPayment = true);
      await Launcher.website(context, url);
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_state == BannerState.active ? 'Gỡ banner?' : 'Huỷ yêu cầu banner?'),
        content: const Text('Phí đã thanh toán không được hoàn lại.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Không')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Đồng ý', style: TextStyle(color: ctx.colors.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _service.deleteBanner(widget.item.place.id);
      if (!mounted) return;
      setState(() {
        _state = BannerState.none;
        _bannerUrl = null;
      });
      _snack('Đã xoá banner quảng cáo.');
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, color, bg, note) = switch (_state) {
      BannerState.active => (
          Icons.campaign_rounded,
          colors.success,
          colors.successContainer,
          'Banner đang hiển thị ở đầu danh sách và trên trang chủ.',
        ),
      BannerState.pending => (
          Icons.hourglass_top_rounded,
          colors.warning,
          colors.warningContainer,
          'Đã nhận thanh toán. Banner sẽ chạy sau khi Admin duyệt.',
        ),
      BannerState.rejected => (
          Icons.block_rounded,
          colors.danger,
          colors.dangerContainer,
          'Yêu cầu trước bị từ chối. Bạn có thể gửi banner khác.',
        ),
      BannerState.none => (
          Icons.campaign_outlined,
          colors.textSecondary,
          colors.field,
          'Banner giúp quán nổi bật ở đầu danh sách. Phí $priceLabel cho mỗi banner, thanh toán qua VNPay.',
        ),
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Banner quảng cáo'),
            Text(widget.item.place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
          ],
        ),
        actions: [IconButton(tooltip: 'Làm mới', onPressed: _refresh, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppTheme.radius)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_state.label, style: context.text.titleSmall!.copyWith(color: color)),
                      const SizedBox(height: 4),
                      Text(note, style: context.text.bodySmall!.copyWith(color: colors.textPrimary, height: 1.5)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (!_state.canRequest) ...[
            if (_bannerUrl != null) _preview(CachedNetworkImage(imageUrl: _bannerUrl!, fit: BoxFit.cover)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _busy ? null : _remove,
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(_state == BannerState.active ? 'Gỡ banner' : 'Huỷ yêu cầu'),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.danger,
                side: BorderSide(color: colors.danger.withValues(alpha: 0.4)),
              ),
            ),
          ] else if (!widget.item.isApproved)
            Text(
              'Quán cần được Admin duyệt trước khi mua banner.',
              style: context.text.bodyMedium!.copyWith(color: colors.textSecondary),
            )
          else ...[
            _preview(
              _imagePath != null
                  ? Image.file(File(_imagePath!), fit: BoxFit.cover)
                  : Material(
                      color: colors.field,
                      child: InkWell(
                        onTap: _pick,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_photo_alternate_outlined, size: 32, color: colors.textSecondary),
                              const SizedBox(height: 8),
                              Text('Chọn ảnh banner', style: context.text.labelLarge),
                              const SizedBox(height: 2),
                              Text('Ảnh ngang, tối đa 5 MB', style: context.text.bodySmall),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            if (_imagePath != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: _busy ? null : _pick, child: const Text('Chọn ảnh khác')),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _imagePath == null || _busy ? null : _pay,
              icon: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Icon(Icons.payment_rounded),
              label: const Text('Thanh toán $priceLabel qua VNPay'),
            ),
            if (_awaitingPayment) ...[
              const SizedBox(height: 16),
              Text(
                'Hoàn tất thanh toán trong trình duyệt rồi quay lại đây. Trạng thái sẽ tự cập nhật, '
                'hoặc bấm nút làm mới ở góc trên.',
                style: context.text.bodySmall,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _preview(Widget child) => ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        child: AspectRatio(aspectRatio: 2.4, child: child),
      );
}
