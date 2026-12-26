import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:provider/provider.dart';

import '../../config/app_theme.dart';
import '../../config/map_tiles.dart';
import '../../models/place_model.dart';
import '../../providers/location_provider.dart';
import '../../providers/place_provider.dart';
import '../../providers/route_provider.dart';
import '../../services/route_service.dart' show TravelMode;
import '../../widgets/location_widgets.dart';
import '../../widgets/place_image.dart';
import '../home/widgets/place_card.dart';
import '../home/widgets/search_filter_bar.dart';
import '../shell/main_shell.dart';
import 'assistant_sheet.dart';
import 'directions.dart';
import 'mascot.dart';
import 'my_location.dart';
import 'place_clusters.dart';
import 'place_marker_layer.dart';
import 'search_focus.dart';

/// Tab "Bản đồ": bản đồ toàn màn hình, tìm kiếm nổi phía trên, thẻ xem trước phía dưới.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  bool _showFilters = false;
  static const _defaultCenter = LatLng(10.7769, 106.7009); // TP. Hồ Chí Minh

  /// Phóng tới nhóm không quá mức này (ở zoom 17 trở lên ghim không còn bị gom theo lưới).
  static const _clusterFitMaxZoom = 18.0;

  final MapController _map = MapController();
  late final LocationProvider _location = context.read<LocationProvider>();
  late final RouteProvider _route = context.read<RouteProvider>();
  bool _mapReady = false;

  /// Tuyến (đích + cách đi) đã canh camera; tính lại tuyến khi đi chệch thì không canh lại cho đỡ giật.
  (int, TravelMode)? _fittedRoute;
  List<PlaceModel> _routePlaces = const [];
  String _fittedQuery = '';

  /// Camera đã do người dùng (kéo, tìm kiếm, chọn quán) điều khiển: không tự kéo về vị trí nữa.
  bool _cameraTouched = false;
  bool _centeredOnUser = false;

  /// Người dùng đã kéo/zoom bản đồ: hiện nút "Tìm kiếm khu vực này".
  bool _showAreaButton = false;

  // ── Nhân vật gợi ý (mascot.dart) ──
  /// Mức zoom khi nhân vật chỉ một ghim: từ 17 ghim không còn bị gom nhóm (PlaceClusterer.maxClusterZoom = 16).
  static const _mascotZoom = 17.0;
  final _mascot = GlobalKey<MapMascotState>();
  final _topBar = GlobalKey();
  Timer? _mascotTimer;

  /// Kết quả tìm kiếm lần dựng trước: đổi (gõ thêm, đổi bộ lọc) thì nhân vật thôi chỉ.
  List<PlaceModel>? _mascotResults;

  /// Ghim nhân vật đang chỉ (tô vàng).
  PlaceModel? _mascotPlace;

  /// Camera đang do nhân vật dời: không tính là người dùng di chuyển bản đồ.
  bool _mascotMoving = false;

  @override
  void initState() {
    super.initState();
    _location.addListener(_onLocationChanged);
    _route.addListener(_onRouteChanged);
  }

  @override
  void dispose() {
    _location.removeListener(_onLocationChanged);
    _route.removeListener(_onRouteChanged);
    _mascotTimer?.cancel();
    _map.dispose();
    super.dispose();
  }

  /// Lần đầu biết vị trí (bản đồ thường đã dựng sẵn từ trước): đưa camera về chỗ người dùng,
  /// trừ khi họ đã tự di chuyển bản đồ.
  void _onLocationChanged() {
    final pos = _location.position;
    if (pos != null) _route.updatePosition(pos); // đi chệch khỏi tuyến thì tìm lại
    if (pos == null || _centeredOnUser || _cameraTouched || !_mapReady) return;
    _centeredOnUser = true;
    _map.move(pos, 15);
  }

  /// Có tuyến mới (đích hoặc cách đi khác): canh camera vừa toàn tuyến, chừa chỗ cho bảng chỉ đường.
  void _onRouteChanged() {
    final target = _route.target, result = _route.result;
    if (target == null) {
      _fittedRoute = null;
      return;
    }
    final key = (target.id, _route.mode);
    if (result == null || key == _fittedRoute || !_mapReady || !mounted) return;
    _fittedRoute = key;
    _cameraTouched = true;
    final top = MediaQuery.paddingOf(context).top;
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: result.points,
        padding: EdgeInsets.fromLTRB(48, top + 48, 48, 330),
        maxZoom: 17,
      ),
    );
  }

  /// Nút "Vị trí của tôi": xin quyền nếu cần, đưa camera tới đủ gần để thấy các quán xung quanh.
  Future<void> _goToMyLocation() async {
    final pos = await locateWithFeedback(context);
    if (pos == null || !mounted) return;
    _centeredOnUser = true;
    _map.move(pos, math.max(_map.camera.zoom, 16));
  }

  LatLng _initialCenter(List<PlaceModel> places) {
    for (final p in places) {
      if (p.hasValidLocation) return LatLng(p.latitude, p.longitude);
    }
    return _defaultCenter;
  }

  /// Vừa tìm kiếm xong thì đưa camera tới các kết quả.
  ///
  /// Bản đồ được dựng sẵn (ẩn) từ trước khi mở tab; lúc đó chưa đưa camera đi đâu cả, để tìm rồi
  /// xoá từ khoá ở trang chủ không làm bản đồ kẹt ở góc nhìn của lần tìm cũ.
  void _maybeFitToSearch(PlaceProvider prov, {required bool visible}) {
    if (!visible) return;
    final q = prov.searchQuery.trim();
    if (q == _fittedQuery) return;
    _fittedQuery = q;
    if (q.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitTo(prov.places));
    // Canh xong các kết quả thì nhân vật chọn một nơi gần bạn để chỉ (như wwwroot/js/mascot.js trên web)
    _mascotTimer?.cancel();
    _mascotTimer = Timer(const Duration(milliseconds: 900), _suggestNearby);
  }

  /// Đưa cho nhân vật 5 nơi gần bạn nhất trong 20 kết quả đầu (chưa biết vị trí thì 5 kết quả đầu).
  void _suggestNearby() {
    if (!mounted) return;
    final prov = context.read<PlaceProvider>();
    final pool = [
      for (final p in prov.places.take(20))
        if (p.hasValidLocation) p,
    ];
    if (prov.hasUserLocation) {
      double d(PlaceModel p) => prov.distanceTo(p) ?? double.infinity;
      pool.sort((a, b) => d(a).compareTo(d(b)));
    }
    _mascot.currentState?.suggest(pool.take(5).toList());
  }

  /// Chạm vào nhân vật: khung chat trợ lý AI. Chưa có vị trí thì tìm quanh tâm bản đồ (center: máy chủ nói
  /// "quanh chỗ bạn đang xem"); chạm quán được gợi ý thì mở thẻ quán đó trên bản đồ.
  void _openChat() {
    showAssistantSheet(
      context,
      where: () {
        final pos = _location.position;
        final at = pos ?? (_mapReady ? _map.camera.center : null);
        return at == null ? null : (lat: at.latitude, lng: at.longitude, center: pos == null);
      },
      onOpen: (id) {
        final prov = context.read<PlaceProvider>();
        if (prov.byId(id) case final p? when p.hasValidLocation) _select(prov, p);
      },
    );
  }

  /// Đưa ghim [p] ra giữa phần bản đồ không bị khung tìm kiếm che, đủ gần để ghim đứng riêng.
  MascotReveal? _revealPin(PlaceModel p) {
    if (!_mapReady || !mounted) return null;
    final top = _topBar.currentContext?.size?.height ?? 0;
    final point = LatLng(p.latitude, p.longitude);
    _cameraTouched = true;
    _mascotMoving = true;
    try {
      // Tâm phần đang thấy thấp hơn tâm bản đồ nửa chiều cao khung tìm kiếm
      _map.move(point, math.max(_map.camera.zoom, _mascotZoom), offset: Offset(0, top / 2));
    } finally {
      _mascotMoving = false;
    }
    final tip = _map.camera.latLngToScreenOffset(point);
    const s = PlaceMarkerLayer.highlightSize;
    return (pin: Rect.fromLTRB(tip.dx - s / 2, tip.dy - s - 8, tip.dx + s / 2, tip.dy), top: top);
  }

  /// Đưa camera tới các kết quả gần người dùng nhất (không gom kết quả ở tỉnh khác vào khung nhìn).
  void _fitTo(List<PlaceModel> places) {
    if (!_mapReady || !mounted) return;
    _cameraTouched = true;
    final points = searchFocusPoints([
      for (final p in places)
        if (p.hasValidLocation) LatLng(p.latitude, p.longitude),
    ], user: _location.position);
    if (points.isEmpty) return;
    if (points.length == 1) {
      _map.move(points.first, 16);
      return;
    }
    final top = MediaQuery.paddingOf(context).top;
    _map.fitCamera(
      CameraFit.coordinates(coordinates: points, padding: EdgeInsets.fromLTRB(48, top + 140, 48, 120), maxZoom: 16),
    );
  }

  void _select(PlaceProvider prov, PlaceModel place) {
    _cameraTouched = true;
    prov.selectPlace(place);
    // Dời tâm lên một chút để thẻ xem trước không che marker
    _map.move(LatLng(place.latitude, place.longitude), math.max(_map.camera.zoom, 15), offset: const Offset(0, -70));
  }

  /// Phóng tới khu có địa điểm gần tâm bản đồ nhất: thu nhỏ hết cỡ thì tâm có thể đang ở biển
  /// hay nước khác, phóng to tại chỗ sẽ chẳng thấy quán nào.
  void _zoomToNearest(List<PlaceModel> places) {
    _cameraTouched = true;
    final center = _map.camera.center;
    PlaceModel? nearest;
    var best = double.infinity;
    for (final p in places) {
      if (!p.hasValidLocation) continue;
      final dLat = p.latitude - center.latitude, dLng = p.longitude - center.longitude;
      final d = dLat * dLat + dLng * dLng;
      if (d < best) {
        best = d;
        nearest = p;
      }
    }
    _map.move(nearest == null ? center : LatLng(nearest.latitude, nearest.longitude), 15);
  }

  /// Chạm vào nhóm: phóng tới để tách ghim; nhóm trùng toạ độ thì mở danh sách để chọn.
  void _openCluster(PlaceProvider prov, PlaceCluster cluster) {
    if (cluster.isSameSpot || _map.camera.zoom >= _clusterFitMaxZoom - 0.5) {
      _showClusterSheet(prov, cluster);
      return;
    }
    final top = MediaQuery.paddingOf(context).top;
    _cameraTouched = true;
    _map.fitCamera(
      CameraFit.bounds(
        bounds: cluster.bounds,
        padding: EdgeInsets.fromLTRB(56, top + 150, 56, 120),
        maxZoom: _clusterFitMaxZoom,
      ),
    );
  }

  Future<void> _showClusterSheet(PlaceProvider prov, PlaceCluster cluster) async {
    final picked = await showModalBottomSheet<PlaceModel>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _ClusterSheet(places: cluster.places),
    );
    if (picked != null && mounted) _select(prov, picked);
  }

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<PlaceProvider>();
    final colors = context.colors;
    final selected = prov.selectedPlace;
    // IndexedStack giữ cả animation của tab ẩn (Visibility.maintain) nên phải hỏi tab đang chọn
    final visible = context.select<ShellController, bool>((s) => s.index == ShellController.map);
    // Kết quả đổi (gõ thêm, đổi bộ lọc): huỷ gợi ý đang chờ, nhân vật thôi chỉ ghim có thể đã bị lọc mất
    if (!identical(prov.places, _mascotResults)) {
      _mascotResults = prov.places;
      _mascotTimer?.cancel();
      if (_mascot.currentState?.suggesting ?? false) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _mascot.currentState?.home());
      }
    }
    _maybeFitToSearch(prov, visible: visible);
    final locating = context.select<LocationProvider, bool>((l) => l.locating);
    final routeTarget = context.select<RouteProvider, PlaceModel?>((r) => r.target);
    final routing = routeTarget != null;
    if (routing && (_routePlaces.isEmpty || _routePlaces.first.id != routeTarget.id)) {
      _routePlaces = [routeTarget]; // giữ nguyên list để lớp ghim không phải gom nhóm lại mỗi lần dựng
    }

    return PopScope(
      // Đang chỉ đường thì nút Back tắt chỉ đường trước (chỉ khi đang ở tab Bản đồ)
      canPop: !(routing && visible),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && routing && visible) _route.clear();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // Nền bản đồ sáng ở cả chế độ tối
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          body: Stack(
            children: [
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  // Đã biết vị trí thì mở ngay tại chỗ người dùng: app gợi ý quán gần bạn
                  initialCenter: _location.position ?? _initialCenter(prov.places),
                  // Đủ gần để thấy ngay các quán nổi bật quanh trung tâm (xem PlaceMarkerLayer.browseMinZoom)
                  initialZoom: 15,
                  minZoom: 4,
                  maxZoom: 19,
                  onMapReady: () {
                    _mapReady = true;
                    if (_location.position != null) {
                      _centeredOnUser = true;
                    }
                  },
                  onPositionChanged: (_, hasGesture) {
                    // Bản đồ dời đi (kéo, chọn quán, "Vị trí của tôi"...) không do nhân vật: ghim đang chỉ trôi mất,
                    // nhân vật về góc. Chỉ khi đang gợi ý: lúc mở app bản đồ tự dời tới vị trí của bạn ngay sau
                    // lời chào, không được tắt lời chào
                    if (!_mascotMoving && (_mascot.currentState?.suggesting ?? false)) _mascot.currentState!.home();
                    if (hasGesture) {
                      _cameraTouched = true;
                      if (!_showAreaButton) setState(() => _showAreaButton = true);
                    }
                  },
                  onTap: (_, __) {
                    if (!routing) prov.selectPlace(null);
                  },
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                ),
                children: [
                  MapTiles.layer(),
                  const RouteLine(),
                  // Đang chỉ đường: chỉ còn ghim nơi đến cho bản đồ gọn
                  PlaceMarkerLayer(
                    places: routing ? _routePlaces : prov.places,
                    browsing: !routing && !prov.isFiltering,
                    selected: routing ? routeTarget : selected,
                    highlighted: routing ? null : _mascotPlace,
                    onSelect: (p) {
                      if (!routing) _select(prov, p);
                    },
                    onClusterTap: (c) => _openCluster(prov, c),
                  ),
                  const MyLocationLayer(),
                  _ZoomInHint(
                    enabled: !routing && !prov.isFiltering && selected == null,
                    onTap: () => _zoomToNearest(prov.places),
                  ),
                  MapTiles.attribution,
                ],
              ),

              // Tìm kiếm + bộ lọc nổi trên bản đồ (ẩn khi đang chỉ đường)
              if (!routing)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    key: _topBar,
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: PlaceSearchField(floating: true),
                          ),
                          const SizedBox(height: 10),
                          // Cách tìm chính là trợ lý AI; bộ lọc thủ công thu gọn sau nút "Lọc thủ công"
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Wrap(
                              spacing: 8,
                              children: [
                                ActionChip(
                                  avatar: Image.asset(
                                    'assets/assistant.png',
                                    width: 22,
                                    height: 22,
                                    excludeFromSemantics: true,
                                  ),
                                  label: const Text('Hỏi trợ lý AI'),
                                  onPressed: _openChat,
                                ),
                                FilterChip(
                                  avatar: Image.asset('assets/filter.png', width: 20, height: 20, excludeFromSemantics: true),
                                  showCheckmark: false,
                                  label: const Text('Lọc thủ công'),
                                  selected: _showFilters,
                                  onSelected: (v) => setState(() => _showFilters = v),
                                ),
                              ],
                            ),
                          ),
                          if (_showFilters) ...[
                            const SizedBox(height: 8),
                            const CategoryChips(floating: true),
                            const SizedBox(height: 8),
                            const PlaceFilterBar(floating: true),
                          ],
                          if (_showAreaButton || prov.hasArea)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Center(
                                child: _SearchAreaButton(
                                  active: prov.hasArea,
                                  onTap: () {
                                    if (prov.hasArea) {
                                      prov.setArea(null, null);
                                      setState(() => _showAreaButton = false);
                                    } else {
                                      final b = _map.camera.visibleBounds;
                                      prov.setArea(b.southWest, b.northEast);
                                    }
                                  },
                                ),
                              ),
                            ),
                          if (prov.isLoading)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                              child: LinearProgressIndicator(minHeight: 3, borderRadius: BorderRadius.circular(3)),
                            ),
                          if (prov.hasLoaded && prov.isFiltering)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _ResultNotice(count: prov.places.length, onClear: prov.clearFilters),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Nút nổi góc phải, ẩn khi đang xem một địa điểm (thẻ xem trước chiếm phía dưới)
              Positioned(
                right: 16,
                bottom: 34,
                child: _PopIn(
                  show: !routing && selected == null,
                  child: _MapButton(
                    icon: Icons.my_location_rounded,
                    tooltip: 'Vị trí của tôi',
                    busy: locating,
                    onTap: _goToMyLocation,
                  ),
                ),
              ),

              // Nhân vật gợi ý: đứng trên nút "Vị trí của tôi"; ẩn khi xem thẻ địa điểm hay chỉ đường.
              // TickerMode: tab khác đang mở thì nhân vật thôi nhún, không tốn khung hình
              Positioned.fill(
                child: TickerMode(
                  enabled: visible,
                  child: MapMascot(
                    key: _mascot,
                    enabled: visible && !routing && selected == null,
                    reveal: _revealPin,
                    onTarget: (p) => setState(() => _mascotPlace = p),
                    onOpen: (p) => _select(prov, p),
                    onChat: _openChat,
                  ),
                ),
              ),

              // Thẻ xem trước địa điểm đang chọn; chừa chỗ cho dòng ghi công "© Esri" bên dưới
              Positioned(
                left: 12,
                right: 12,
                bottom: 30,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(anim),
                      child: child,
                    ),
                  ),
                  child: routing
                      ? const RoutePanel(key: ValueKey('route'))
                      : selected == null
                      ? const SizedBox.shrink(key: ValueKey('none'))
                      : _PlacePreviewCard(
                          key: ValueKey(selected.id),
                          place: selected,
                          onClose: () => prov.selectPlace(null),
                        ),
                ),
              ),

              if (prov.error != null && !prov.hasLoaded)
                Center(
                  child: Container(
                    margin: const EdgeInsets.all(24),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: colors.card,
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      boxShadow: colors.softShadow,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 36, color: colors.danger),
                        const SizedBox(height: 10),
                        Text(prov.error!, textAlign: TextAlign.center, style: context.text.bodyMedium),
                        const SizedBox(height: 12),
                        FilledButton.tonal(onPressed: prov.load, child: const Text('Thử lại')),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultNotice extends StatelessWidget {
  final int count;
  final VoidCallback onClear;

  const _ResultNotice({required this.count, required this.onClear});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final empty = count == 0;
    return Container(
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(999),
        boxShadow: colors.softShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            empty ? Icons.search_off_rounded : Icons.place_rounded,
            size: 16,
            color: empty ? colors.danger : context.scheme.primary,
          ),
          const SizedBox(width: 6),
          Text(empty ? 'Không có địa điểm phù hợp' : '$count địa điểm phù hợp', style: context.text.labelMedium),
          TextButton(
            onPressed: onClear,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: context.text.labelMedium!.copyWith(fontWeight: FontWeight.w700),
            ),
            child: const Text('Xóa lọc'),
          ),
        ],
      ),
    );
  }
}

/// Hiện/ẩn nút nổi bằng hiệu ứng phóng; lúc ẩn thì không bấm được và trình đọc màn hình bỏ qua.
class _PopIn extends StatelessWidget {
  final bool show;
  final Widget child;

  const _PopIn({required this.show, required this.child});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !show,
      child: ExcludeSemantics(
        excluding: !show,
        child: AnimatedScale(scale: show ? 1 : 0, duration: const Duration(milliseconds: 180), child: child),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  /// Đang xử lý: hiện vòng xoay thay icon và tạm không nhận bấm.
  final bool busy;

  const _MapButton({required this.icon, required this.tooltip, required this.onTap, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: colors.card,
        shape: const CircleBorder(),
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: busy ? null : onTap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: colors.softShadow),
            child: busy
                ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2.5))
                : Icon(icon, color: colors.textPrimary),
          ),
        ),
      ),
    );
  }
}

/// Gợi ý phóng to khi đang xem tự do mà bản đồ thu quá nhỏ (lúc này không hiện ghim nào).
/// Nằm trong `FlutterMap.children` để đọc mức zoom hiện tại mỗi khung hình.
class _ZoomInHint extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;

  const _ZoomInHint({required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final show = enabled && MapCamera.of(context).zoom < PlaceMarkerLayer.browseMinZoom;
    final colors = context.colors;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 34),
        child: IgnorePointer(
          ignoring: !show,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: Material(
              color: colors.card,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), boxShadow: colors.softShadow),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.zoom_in_rounded, size: 20, color: context.scheme.primary),
                      const SizedBox(width: 8),
                      Text('Phóng to để xem địa điểm', style: context.text.labelLarge),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Danh sách các địa điểm chung một chỗ trên bản đồ (phóng to cũng không tách ra được).
class _ClusterSheet extends StatelessWidget {
  final List<PlaceModel> places;

  const _ClusterSheet({required this.places});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('${places.length} địa điểm tại đây', style: context.text.titleMedium),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: places.length,
                itemBuilder: (_, i) {
                  final p = places[i];
                  final color = p.type.color(colors);
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: color.withValues(alpha: 0.15),
                      child: Icon(p.type.icon, color: color, size: 20),
                    ),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: p.address == null
                        ? Text(p.categoryLabel)
                        : Text(p.address!, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.of(context).pop(p),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlacePreviewCard extends StatelessWidget {
  final PlaceModel place;
  final VoidCallback onClose;

  const _PlacePreviewCard({super.key, required this.place, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: colors.shadow, blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => openPlaceDetail(context, place),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 4, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(width: 86, height: 86, child: PlaceImage(place: place, displayWidth: 86)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              place.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            PlaceRatingLine(place: place),
                            const SizedBox(height: 4),
                            PlaceMetaLine(place: place),
                            if (place.address != null) ...[
                              const SizedBox(height: 4),
                              PlaceAddressLine(address: place.address!),
                            ],
                            if (PlaceOpenStatusLine.hasStatus(place)) ...[
                              const SizedBox(height: 4),
                              PlaceOpenStatusLine(place: place),
                            ],
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Đóng',
                      onPressed: onClose,
                      icon: Icon(Icons.close_rounded, color: colors.textMuted),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => openDirections(context, place),
                      icon: const Icon(Icons.directions_outlined, size: 20),
                      label: const Text('Chỉ đường'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => openPlaceDetail(context, place),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                      label: const Text('Xem chi tiết'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nút viên thuốc "Tìm kiếm khu vực này" / "Bỏ lọc khu vực" giữa đầu bản đồ.
class _SearchAreaButton extends StatelessWidget {
  final bool active;
  final VoidCallback onTap;

  const _SearchAreaButton({required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = active ? colors.textPrimary : context.scheme.primary;
    return Material(
      color: colors.card,
      shape: const StadiumBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(active ? Icons.close_rounded : Icons.search_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              Text(
                active ? 'Bỏ lọc khu vực' : 'Tìm kiếm khu vực này',
                style: context.text.labelLarge!.copyWith(color: color, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
