import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:provider/provider.dart';
import '../../config/app_theme.dart';
import '../../config/map_tiles.dart';
import '../../models/place_model.dart';
import '../../providers/location_provider.dart';
import '../../services/api_exception.dart';
import '../../services/route_service.dart';
import '../../utils/formatters.dart';
import '../home/widgets/place_card.dart' show openPlaceDetail;

/// Máy chủ OSRM công khai: giữ yêu cầu nhỏ.
const tourMaxStops = 10;

/// Thứ tự ghé: luôn đi tới quán gần nhất chưa ghé (láng giềng gần nhất, đủ tốt với ≤10 điểm).
/// Không có [start] thì bắt đầu từ quán đầu danh sách.
List<PlaceModel> tourOrder(List<PlaceModel> places, {LatLng? start}) {
  final left = [...places];
  final out = <PlaceModel>[];
  var cur = start ?? (left.isEmpty ? null : LatLng(left.first.latitude, left.first.longitude));
  while (left.isNotEmpty) {
    double d(PlaceModel p) => distanceMeters(cur!.latitude, cur.longitude, p.latitude, p.longitude);
    var best = left.first;
    for (final p in left) {
      if (d(p) < d(best)) best = p;
    }
    left.remove(best);
    out.add(best);
    cur = LatLng(best.latitude, best.longitude);
  }
  return out;
}

/// Food tour: đi lần lượt các quán đã lưu theo thứ tự ngắn, vẽ đường trên bản đồ, ghi từng chặng.
class TourScreen extends StatefulWidget {
  final List<PlaceModel> places;

  const TourScreen({super.key, required this.places});

  @override
  State<TourScreen> createState() => _TourScreenState();
}

class _TourScreenState extends State<TourScreen> {
  LatLng? _me;
  late List<PlaceModel> _order = widget.places.where((p) => p.hasValidLocation).take(tourMaxStops).toList();
  RouteResult? _route;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _plan();
  }

  Future<void> _plan() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Có vị trí thì xuất phát từ mình; không có (từ chối quyền, tắt GPS) vẫn đi được từ quán đầu
    final loc = context.read<LocationProvider>();
    try {
      _me = loc.position ?? await loc.locate();
    } catch (_) {
      _me = null;
    }
    _order = tourOrder(_order, start: _me);
    try {
      final route = await RouteService().fetchVia(
        [?_me, for (final p in _order) LatLng(p.latitude, p.longitude)],
        TravelMode.drive,
      );
      if (mounted) setState(() => _route = route);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final scheme = context.scheme;
    final points = [?_me, for (final p in _order) LatLng(p.latitude, p.longitude)];
    final skipped = widget.places.length - _order.length;

    return Scaffold(
      appBar: AppBar(title: Text('Food tour ${_order.length} điểm')),
      body: Column(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.42,
            child: FlutterMap(
              options: MapOptions(
                initialCameraFit: CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(40), maxZoom: 16),
              ),
              children: [
                MapTiles.layer(),
                if (route != null)
                  PolylineLayer(polylines: [
                    Polyline(points: route.points, strokeWidth: 5, color: scheme.primary, borderStrokeWidth: 2, borderColor: Colors.white),
                  ]),
                MarkerLayer(markers: [
                  if (_me != null)
                    Marker(
                      point: _me!,
                      width: 18,
                      height: 18,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A73E8),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                        ),
                      ),
                    ),
                  for (final (i, p) in _order.indexed)
                    Marker(point: LatLng(p.latitude, p.longitude), width: 30, height: 30, child: _Num(i + 1)),
                ]),
                MapTiles.attribution,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _loading
                    ? 'Đang tính lộ trình…'
                    : _error ??
                        '🛵 Tổng ${formatDistance(route!.distance)}, khoảng ${formatDuration(route.duration)} đi xe'
                            '${_me != null ? ' từ vị trí của bạn' : ''}'
                            '${skipped > 0 ? ' · bỏ qua $skipped quán (tối đa $tourMaxStops, hoặc thiếu toạ độ)' : ''}.',
                style: context.text.titleSmall,
              ),
            ),
          ),
          if (_error != null) TextButton(onPressed: _plan, child: const Text('Thử lại')),
          Expanded(
            child: ListView.separated(
              itemCount: _order.length,
              separatorBuilder: (_, __) => const Divider(height: 1, indent: 64),
              itemBuilder: (_, i) {
                final p = _order[i];
                // Chặng tới quán i: có vị trí thì chặng 0 là từ mình tới quán đầu
                final legIndex = _me != null ? i : i - 1;
                final leg = route != null && legIndex >= 0 && legIndex < route.legs.length ? route.legs[legIndex] : null;
                return ListTile(
                  leading: _Num(i + 1),
                  title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    leg == null
                        ? (p.address ?? p.typeLabel)
                        : '${i == 0 ? 'Từ vị trí của bạn' : 'Từ điểm $i'}: ${formatDistance(leg.$1)} · ${formatDuration(leg.$2)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => openPlaceDetail(context, p),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Num extends StatelessWidget {
  final int n;

  const _Num(this.n);

  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.scheme.primary,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
        ),
        child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      );
}
