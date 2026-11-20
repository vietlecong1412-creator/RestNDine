import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:provider/provider.dart';
import '../../config/app_theme.dart';
import '../../config/map_tiles.dart';
import '../../models/category_model.dart';
import '../../models/owner_models.dart';
import '../../providers/location_provider.dart';
import '../../services/api_exception.dart';
import '../../services/owner_service.dart';
import '../../services/place_service.dart';
import '../../widgets/place_image.dart';

/// Chọn một ảnh từ thư viện, thu nhỏ vừa đủ để tải lên nhanh (server giới hạn 5 MB).
Future<String?> pickPhoto() async {
  final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
  return file?.path;
}

/// Form thêm địa điểm mới hoặc sửa địa điểm đang có. Trả về thông báo thành công khi đóng.
class PlaceFormScreen extends StatefulWidget {
  final OwnerPlace? existing;

  const PlaceFormScreen({super.key, this.existing});

  @override
  State<PlaceFormScreen> createState() => _PlaceFormScreenState();
}

class _PlaceFormScreenState extends State<PlaceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final OwnerService _service = OwnerService();
  late final _place = widget.existing?.place;

  late final _name = TextEditingController(text: _place?.name);
  late final _address = TextEditingController(text: _place?.address);
  late final _phone = TextEditingController(text: _place?.phoneNumber);
  late final _price = TextEditingController(text: _place?.priceRange);
  late final _hours = TextEditingController(text: _place?.openingHours);
  late final _website = TextEditingController(text: _place?.website);
  late final _description = TextEditingController(text: _place?.description);
  late final _amenities = TextEditingController(text: _place?.amenities);

  List<CategoryModel> _categories = const [];
  late final Set<int> _selected = {...?_place?.categories.map((c) => c.id)};
  late LatLng? _location = _place != null && _place.hasValidLocation ? LatLng(_place.latitude, _place.longitude) : null;
  late int? _stars = _place?.starRating;
  String? _imagePath;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.existing != null;
  bool get _isHotel => _categories.any((c) => c.slug == 'hotel' && _selected.contains(c.id));

  @override
  void initState() {
    super.initState();
    PlaceService().getCategories().then((list) {
      if (mounted) setState(() => _categories = list);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _price, _hours, _website, _description, _amenities]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickLocation() async {
    final start = _location ?? context.read<LocationProvider>().position;
    final picked = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(builder: (_) => LocationPickerScreen(initial: start)),
    );
    if (picked != null && mounted) setState(() => _location = picked);
  }

  Future<void> _pickImage() async {
    final path = await pickPhoto();
    if (path != null && mounted) setState(() => _imagePath = path);
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final valid = _formKey.currentState!.validate();
    String? problem;
    if (_selected.isEmpty) {
      problem = 'Vui lòng chọn ít nhất một loại địa điểm.';
    } else if (_location == null) {
      problem = 'Vui lòng chọn vị trí của địa điểm trên bản đồ.';
    }
    setState(() => _error = problem);
    if (!valid || problem != null) return;

    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final input = OwnerPlaceInput(
      name: _name.text.trim(),
      address: text(_address),
      description: text(_description),
      latitude: _location!.latitude,
      longitude: _location!.longitude,
      priceRange: text(_price),
      phoneNumber: text(_phone),
      openingHours: text(_hours),
      website: text(_website),
      starRating: _isHotel ? _stars : null,
      amenities: _isHotel ? text(_amenities) : null,
      categoryIds: _selected.toList(),
      imagePath: _imagePath,
    );

    setState(() => _saving = true);
    try {
      final message =
          _isEdit ? await _service.updatePlace(_place!.id, input) : await _service.createPlace(input);
      if (mounted) Navigator.of(context).pop(message);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Sửa thông tin quán' : 'Thêm quán mới')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            _CoverPicker(existing: widget.existing, imagePath: _imagePath, onPick: _pickImage),
            const SizedBox(height: 20),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Tên quán *', counterText: ''),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Vui lòng nhập tên quán' : null,
            ),
            const SizedBox(height: 16),
            Text('Loại địa điểm *', style: context.text.labelLarge),
            const SizedBox(height: 8),
            if (_categories.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator(minHeight: 3))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in _categories)
                    FilterChip(
                      label: Text('${c.icon ?? ''} ${c.name}'.trim()),
                      selected: _selected.contains(c.id),
                      onSelected: (on) => setState(() => on ? _selected.add(c.id) : _selected.remove(c.id)),
                    ),
                ],
              ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _address,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Địa chỉ', hintText: 'Số nhà, đường, phường'),
            ),
            const SizedBox(height: 12),
            _LocationTile(location: _location, onTap: _pickLocation),
            const SizedBox(height: 16),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Số điện thoại'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _price,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Mức giá', hintText: 'VD: 50.000 – 150.000đ'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _hours,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Giờ mở cửa', hintText: 'VD: T2-CN: 07:00–22:00'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _website,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Website'),
            ),
            if (_isHotel) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<int?>(
                initialValue: _stars,
                decoration: const InputDecoration(labelText: 'Hạng sao khách sạn'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Không xếp hạng')),
                  for (var s = 1; s <= 5; s++) DropdownMenuItem(value: s, child: Text('$s sao')),
                ],
                onChanged: (v) => setState(() => _stars = v),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amenities,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Tiện ích', hintText: 'VD: Hồ bơi, Wifi, Bãi đỗ xe'),
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _description,
              minLines: 3,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Giới thiệu', alignLabelWithHint: true),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: colors.danger, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_error!, style: context.text.bodyMedium!.copyWith(color: colors.danger))),
                ],
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: _saving
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : Text(_isEdit ? 'Lưu thay đổi' : 'Gửi địa điểm'),
            ),
            if (!_isEdit) ...[
              const SizedBox(height: 10),
              Text(
                'Địa điểm mới cần Admin duyệt trước khi hiện trên bản đồ.',
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CoverPicker extends StatelessWidget {
  final OwnerPlace? existing;
  final String? imagePath;
  final VoidCallback onPick;

  const _CoverPicker({required this.existing, required this.imagePath, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Sửa quán thì luôn có ảnh đang hiện (ảnh thật hoặc ảnh minh hoạ) nên chữ phải nổi trên ảnh
    final hasImage = imagePath != null || existing != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imagePath != null)
              Image.file(File(imagePath!), fit: BoxFit.cover)
            else if (existing != null)
              PlaceImage(place: existing!.place)
            else
              ColoredBox(color: colors.field),
            Material(
              color: hasImage ? Colors.black26 : Colors.transparent,
              child: InkWell(
                onTap: onPick,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_a_photo_outlined, size: 32, color: hasImage ? Colors.white : colors.textSecondary),
                      const SizedBox(height: 8),
                      Text(
                        hasImage ? 'Đổi ảnh bìa' : 'Chọn ảnh bìa',
                        style: context.text.labelLarge!.copyWith(color: hasImage ? Colors.white : colors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocationTile extends StatelessWidget {
  final LatLng? location;
  final VoidCallback onTap;

  const _LocationTile({required this.location, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final chosen = location != null;
    return Material(
      color: colors.field,
      borderRadius: BorderRadius.circular(AppTheme.radius),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: Icon(Icons.place_rounded, color: chosen ? context.scheme.primary : colors.textMuted),
        title: Text(chosen ? 'Đã chọn vị trí trên bản đồ' : 'Chọn vị trí trên bản đồ *'),
        subtitle: chosen
            ? Text('${location!.latitude.toStringAsFixed(5)}, ${location!.longitude.toStringAsFixed(5)}')
            : const Text('Để khách tìm thấy quán và được chỉ đường'),
        trailing: Icon(Icons.chevron_right_rounded, color: colors.textMuted),
      ),
    );
  }
}

/// Chọn vị trí bằng cách kéo bản đồ sao cho ghim ở giữa trỏ đúng chỗ quán.
class LocationPickerScreen extends StatefulWidget {
  final LatLng? initial;

  const LocationPickerScreen({super.key, this.initial});

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  // Trung tâm TP.HCM khi chưa biết vị trí nào
  static const _fallback = LatLng(10.7769, 106.7009);
  final MapController _map = MapController();
  late LatLng _center = widget.initial ?? _fallback;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _goToMe() async {
    final pos = await context.read<LocationProvider>().locate();
    if (pos != null && mounted) _map.move(pos, 17);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chọn vị trí quán')),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _center,
              initialZoom: widget.initial == null ? 13 : 17,
              minZoom: 5,
              maxZoom: 19,
              interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              onPositionChanged: (camera, _) => _center = camera.center,
            ),
            children: [MapTiles.layer(), MapTiles.attribution],
          ),
          // Ghim cố định giữa màn hình, mũi nhọn trỏ đúng tâm bản đồ
          IgnorePointer(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 44),
                child: Icon(Icons.location_pin, size: 48, color: context.scheme.primary),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: 12,
            child: Material(
              color: context.colors.card,
              elevation: 2,
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Text('Kéo bản đồ để ghim nằm đúng vị trí quán', style: context.text.bodyMedium),
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 100,
            child: FloatingActionButton.small(
              heroTag: 'picker-me',
              tooltip: 'Vị trí của tôi',
              onPressed: _goToMe,
              child: const Icon(Icons.my_location_rounded),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: SafeArea(
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(_center),
                icon: const Icon(Icons.check_rounded),
                label: const Text('Chọn vị trí này'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
