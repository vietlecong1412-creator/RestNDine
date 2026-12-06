import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../config/app_config.dart';
import '../../config/app_theme.dart';
import '../../models/place_detail.dart';
import '../../models/place_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/place_provider.dart';
import '../../services/api_exception.dart';
import '../../services/place_service.dart';
import '../../utils/formatters.dart';
import '../../utils/launcher.dart';
import '../../widgets/common.dart';
import '../auth/auth_flow.dart';
import '../chat/chat_screen.dart';
import '../compare/compare_screen.dart';
import '../home/widgets/place_card.dart' show PlaceOpenStatusLine;
import '../map/directions.dart';
import 'widgets/ai_summary_card.dart';
import 'widgets/detail_sections.dart';
import 'widgets/gallery.dart';
import 'widgets/review_card.dart';
import 'widgets/review_widgets.dart';

/// Các tab của màn chi tiết (Giá chỉ có ở khách sạn có báo giá, Ảnh chỉ khi có ảnh).
enum DetailTab {
  overview('Tổng quan'),
  reviews('Đánh giá'),
  about('Giới thiệu'),
  prices('Giá phòng'),
  photos('Ảnh');

  const DetailTab(this.label);
  final String label;
}

class PlaceDetailScreen extends StatefulWidget {
  final int placeId;

  /// Dữ liệu sẵn có từ danh sách: hiện ngay ảnh, tên, địa chỉ trong lúc tải chi tiết.
  final PlaceModel? preview;

  const PlaceDetailScreen({super.key, required this.placeId, this.preview});

  @override
  State<PlaceDetailScreen> createState() => _PlaceDetailScreenState();
}

class _PlaceDetailScreenState extends State<PlaceDetailScreen> {
  static const _expandedHeight = 300.0;

  final PlaceService _placeService = PlaceService();
  final ScrollController _scroll = ScrollController();

  PlaceModel? _place;
  PlaceDetail? _detail;
  bool _isLoading = true;
  String? _error;
  bool _collapsed = false;
  DetailTab _tab = DetailTab.overview;
  bool _saved = false;
  bool _saving = false;

  // Bài đánh giá (tab Đánh giá): trang đã tải, bộ lọc
  final List<ReviewModel> _reviews = [];
  int _reviewPage = 1;
  int _reviewTotal = 0;
  bool _reviewHasMore = true;
  bool _reviewLoading = false;
  String? _reviewError;
  ReviewSort _sort = ReviewSort.relevant;
  final Set<int> _stars = {};
  bool _withPhotos = false;
  String _query = '';
  int _reviewRequest = 0;

  final Map<int, int> _helpfulCounts = {};
  final Set<int> _votedComments = {};
  final Set<int> _votingComments = {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadPlace();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final collapsed = _scroll.offset > _expandedHeight - kToolbarHeight - 12;
    if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
    // Gần cuối danh sách đánh giá thì tải trang kế tiếp
    if (_tab == DetailTab.reviews && _scroll.position.extentAfter < 600) _loadReviews();
  }

  Future<void> _loadPlace() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final (place, detail) = await _placeService.getPlaceDetailFull(widget.placeId);
      if (!mounted) return;
      setState(() {
        _place = place;
        _detail = detail;
        _saved = detail.isSaved;
        _isLoading = false;
        _helpfulCounts.clear(); // số liệu mới từ server đã gồm các lượt bình chọn
        if (!_tabs.contains(_tab)) _tab = DetailTab.overview;
      });
      if (_tab == DetailTab.reviews) _loadReviews(reset: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == 404 ? 'Địa điểm không tồn tại hoặc đã bị ẩn.' : e.message;
        _isLoading = false;
      });
    }
  }

  List<DetailTab> get _tabs {
    final d = _detail;
    return [
      DetailTab.overview,
      DetailTab.reviews,
      DetailTab.about,
      if (d != null && d.offers.isNotEmpty) DetailTab.prices,
      if (d != null && d.photos.isNotEmpty) DetailTab.photos,
    ];
  }

  void _selectTab(DetailTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    // Đưa thanh tab lên sát đầu màn hình nếu đang cuộn sâu
    final top = _expandedHeight - kToolbarHeight;
    if (_scroll.hasClients && _scroll.offset > top + 200) _scroll.jumpTo(top + 200);
    if (tab == DetailTab.reviews && _reviews.isEmpty) _loadReviews(reset: true);
  }

  Future<void> _loadReviews({bool reset = false}) async {
    if (_place == null) return;
    if (!reset && (_reviewLoading || !_reviewHasMore)) return;
    final request = ++_reviewRequest;
    setState(() {
      _reviewLoading = true;
      _reviewError = null;
      if (reset) {
        _reviews.clear();
        _reviewPage = 1;
        _reviewHasMore = true;
      }
    });
    try {
      final page = await _placeService.getReviews(
        widget.placeId,
        sort: _sort,
        page: _reviewPage,
        stars: _stars,
        query: _query,
        withPhotos: _withPhotos,
      );
      if (!mounted || request != _reviewRequest) return;
      setState(() {
        _reviews.addAll(page.items);
        _reviewTotal = page.total;
        _reviewHasMore = page.hasMore;
        _reviewPage += 1;
        _reviewLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || request != _reviewRequest) return;
      setState(() {
        _reviewError = e.message;
        _reviewLoading = false;
      });
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _writeReview(PlaceModel p) async {
    if (!await ensureLoggedIn(context, message: 'Đăng nhập để chia sẻ đánh giá của bạn.')) return;
    if (!mounted) return;
    final posted = await showReviewComposer(context, place: p);
    if (posted == true && mounted) {
      _toast('Cảm ơn bạn đã chia sẻ đánh giá!');
      await _loadPlace();
      if (_tab == DetailTab.reviews) _loadReviews(reset: true);
    }
  }

  Future<void> _toggleSave(PlaceModel p) async {
    if (_saving) return;
    if (!await ensureLoggedIn(context, message: 'Đăng nhập để lưu địa điểm yêu thích.')) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      final saved = await _placeService.setSaved(p.id, !_saved);
      if (!mounted) return;
      setState(() => _saved = saved);
      context.read<PlaceProvider>().markSaved(p.id, saved);
      _toast(saved ? 'Đã lưu vào "Yêu thích"' : 'Đã bỏ lưu');
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _voteHelpful(int commentId) async {
    if (_votedComments.contains(commentId) || _votingComments.contains(commentId)) return;
    if (!await ensureLoggedIn(context, message: 'Đăng nhập để bình chọn đánh giá hữu ích.')) return;
    if (!mounted) return;

    setState(() => _votingComments.add(commentId));
    final result = await _placeService.voteCommentHelpful(commentId);
    if (!mounted) return;
    setState(() {
      _votingComments.remove(commentId);
      if (result.success) _helpfulCounts[commentId] = result.helpfulCount!;
      if (result.success || result.alreadyVoted) _votedComments.add(commentId);
    });
    if (!result.success && result.error != null) _toast(result.error!);
  }

  Future<void> _openChat(PlaceModel p) async {
    if (!await ensureLoggedIn(context, message: 'Đăng nhập để nhắn tin với chủ quán.')) return;
    if (!mounted) return;
    if (p.ownerId == context.read<AuthProvider>().user?.id) {
      _toast('Đây là địa điểm của bạn. Hãy trả lời khách trên trang web RestNDine.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(placeId: p.id, placeName: p.name, receiverId: p.ownerId!, place: p),
      ),
    );
  }

  void _copyLink(PlaceModel p) => Launcher.copy(context, '${AppConfig.baseUrl}/?place=${p.id}', 'liên kết địa điểm');

  @override
  Widget build(BuildContext context) {
    final p = _place ?? widget.preview;
    if (p == null) {
      return _isLoading ? const _DetailSkeleton() : _DetailError(message: _error, onRetry: _loadPlace);
    }

    final colors = context.colors;
    final auth = context.watch<AuthProvider>();
    final isOwner = p.hasOwner && p.ownerId == auth.user?.id;
    final canChat = _place != null && p.hasOwner && !isOwner;
    final detail = _detail;

    return Scaffold(
      backgroundColor: colors.card,
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadPlace();
          if (_tab == DetailTab.reviews) await _loadReviews(reset: true);
        },
        edgeOffset: kToolbarHeight + MediaQuery.paddingOf(context).top,
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            _buildAppBar(p),
            SliverToBoxAdapter(
              child: _Overview(
                place: p,
                detail: detail,
                isOwner: isOwner,
                saved: _saved,
                saving: _saving,
                onReviewsTap: () => _selectTab(DetailTab.reviews),
                onDirections: () => openDirections(context, p),
                onSave: () => _toggleSave(p),
                onCall: p.hasPhone ? () => Launcher.call(context, p.phoneNumber!) : null,
                onWriteReview: () => _writeReview(p),
                onShare: () => _copyLink(p),
                onCompare: () => openCompare(context, p),
              ),
            ),
            if (detail == null && _error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Expanded(child: ErrorBanner(message: _error!)),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                          tooltip: 'Thử lại', onPressed: _loadPlace, icon: const Icon(Icons.refresh_rounded)),
                    ],
                  ),
                ),
              )
            else if (detail == null)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Column(children: [ReviewSkeleton(), ReviewSkeleton()]),
                ),
              )
            else ...[
              SliverPersistentHeader(
                pinned: true,
                delegate: _TabStripDelegate(
                  tabs: _tabs,
                  selected: _tab,
                  onSelect: _selectTab,
                  background: colors.card,
                  divider: colors.border,
                ),
              ),
              ..._withoutFirstDivider(_tabSlivers(p, detail, isOwner, auth)),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
      bottomNavigationBar: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        child: canChat
            ? _ChatBar(onChat: () => _openChat(p))
            : const SizedBox(width: double.infinity),
      ),
    );
  }

  /// Mục đầu tiên nằm ngay dưới dải tab: bỏ đường kẻ của mục để không thành hai đường kẻ liền nhau.
  static List<Widget> _withoutFirstDivider(List<Widget> slivers) {
    if (slivers.isEmpty || slivers.first is! SliverToBoxAdapter) return slivers;
    final child = (slivers.first as SliverToBoxAdapter).child;
    final Widget? first = switch (child) {
      _Section s => _Section(title: s.title, trailing: s.trailing, divider: false, child: s.child),
      _InfoSection s => _InfoSection(place: s.place, detail: s.detail, divider: false),
      _ => null,
    };
    return first == null ? slivers : [SliverToBoxAdapter(child: first), ...slivers.skip(1)];
  }

  List<Widget> _tabSlivers(PlaceModel p, PlaceDetail d, bool isOwner, AuthProvider auth) {
    Widget box(Widget child) => SliverToBoxAdapter(child: child);
    switch (_tab) {
      case DetailTab.overview:
        return [
          box(_InfoSection(place: p, detail: d)),
          if (p.displayPrice != null)
            box(_Section(
              title: d.pricePerNight ? 'Giá mỗi đêm' : 'Giá mỗi người',
              child: PriceBlock(place: p, detail: d),
            )),
          if (d.popularTimes.isNotEmpty)
            box(_Section(title: 'Thời gian đông khách', child: PopularTimesChart(days: d.popularTimes))),
          if (d.googleSummary != null)
            box(_Section(title: 'Giới thiệu ngắn', child: ExpandableText(d.googleSummary!, maxLines: 4))),
          box(Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: AiSummaryCard(analysis: d.ai),
          )),
          if (p.hasValidLocation)
            box(_Section(
              title: 'Vị trí',
              child: LocationPreview(place: p, onOpen: () => openDirections(context, p)),
            )),
          if (p.reviewCount > 0)
            box(_Section(
              title: 'Đánh giá',
              trailing: TextButton(
                onPressed: () => _selectTab(DetailTab.reviews),
                child: const Text('Xem tất cả'),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReviewSummaryBlock(place: p, detail: d, onTopic: _searchTopic),
                  for (final r in d.reviewPreview.take(3)) ...[
                    const Divider(height: 24),
                    _reviewCard(r),
                  ],
                ],
              ),
            ))
          else
            box(_Section(title: 'Đánh giá', child: _EmptyReviews(onWrite: () => _writeReview(p)))),
        ];
      case DetailTab.reviews:
        return [
          if (p.reviewCount > 0)
            box(Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: ReviewSummaryBlock(place: p, detail: d, onTopic: _searchTopic),
            )),
          box(_reviewTools(p)),
          if (_reviews.isEmpty && !_reviewLoading && _reviewError == null)
            box(Padding(
              padding: const EdgeInsets.all(20),
              child: (_stars.isEmpty && !_withPhotos && _query.isEmpty)
                  ? _EmptyReviews(onWrite: () => _writeReview(p))
                  : Text('Không có bài đánh giá phù hợp với bộ lọc.', textAlign: TextAlign.center,
                      style: context.text.bodyMedium),
            )),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverList.separated(
              itemCount: _reviews.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) => _reviewCard(_reviews[i]),
            ),
          ),
          if (_reviewLoading)
            box(const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: ReviewSkeleton(),
            )),
          if (_reviewError != null)
            box(Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Expanded(child: ErrorBanner(message: _reviewError!)),
                  IconButton(onPressed: _loadReviews, icon: const Icon(Icons.refresh_rounded)),
                ],
              ),
            )),
          if (!_reviewHasMore && _reviews.isNotEmpty)
            box(Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Đã hiện ${formatThousands(_reviews.length)} / ${formatThousands(_reviewTotal)} bài',
                  textAlign: TextAlign.center, style: context.text.bodySmall),
            )),
        ];
      case DetailTab.about:
        return [
          if (p.description != null)
            box(_Section(title: 'Mô tả', child: ExpandableText(p.description!, maxLines: 6))),
          if (d.attributes.isEmpty && p.amenityList.isNotEmpty)
            box(_Section(
              title: p.type == PlaceType.hotel ? 'Tiện nghi' : 'Tiện ích',
              child: AttributeGroupView(group: AttributeGroup('', [for (final a in p.amenityList) (a, true)])),
            )),
          for (final g in d.attributes)
            box(_Section(title: g.group, child: AttributeGroupView(group: g))),
          if (d.attributes.isEmpty && p.amenityList.isEmpty && p.description == null)
            box(Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Chưa có thông tin giới thiệu.', textAlign: TextAlign.center, style: context.text.bodyMedium),
            )),
        ];
      case DetailTab.prices:
        return [box(_Section(title: 'Giá phòng', child: HotelOffersView(detail: d)))];
      case DetailTab.photos:
        return [
          box(Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: PhotoGridView(place: p, photos: d.photos),
          )),
        ];
    }
  }

  void _searchTopic(String topic) {
    setState(() {
      _query = topic;
      _tab = DetailTab.reviews;
    });
    _loadReviews(reset: true);
  }

  Widget _reviewCard(ReviewModel r) => ReviewCard(
        review: r,
        helpfulCount: _helpfulCounts[r.id] ?? r.helpfulCount,
        voted: r.votedByMe || _votedComments.contains(r.id),
        voting: _votingComments.contains(r.id),
        onHelpful: () => _voteHelpful(r.id),
      );

  Widget _reviewTools(PlaceModel p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _ReviewSearchField(
                  initial: _query,
                  onSubmit: (q) {
                    _query = q;
                    _loadReviews(reset: true);
                  },
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<ReviewSort>(
                tooltip: 'Sắp xếp',
                initialValue: _sort,
                onSelected: (s) {
                  setState(() => _sort = s);
                  _loadReviews(reset: true);
                },
                itemBuilder: (_) => [for (final s in ReviewSort.values) PopupMenuItem(value: s, child: Text(s.label))],
                child: Chip(
                  avatar: const Icon(Icons.sort_rounded, size: 18),
                  label: Text(_sort.label),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var s = 5; s >= 1; s--)
                FilterChip(
                  label: Text('$s ★'),
                  selected: _stars.contains(s),
                  visualDensity: VisualDensity.compact,
                  onSelected: (on) {
                    setState(() => on ? _stars.add(s) : _stars.remove(s));
                    _loadReviews(reset: true);
                  },
                ),
              FilterChip(
                label: const Text('Có ảnh'),
                avatar: const Icon(Icons.photo_outlined, size: 16),
                selected: _withPhotos,
                visualDensity: VisualDensity.compact,
                onSelected: (on) {
                  setState(() => _withPhotos = on);
                  _loadReviews(reset: true);
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _writeReview(p),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Viết đánh giá'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBar(PlaceModel p) {
    final colors = context.colors;
    final collapsedStyle = context.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;

    return SliverAppBar(
      pinned: true,
      stretch: true,
      expandedHeight: _expandedHeight,
      backgroundColor: colors.card,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: _collapsed ? collapsedStyle : SystemUiOverlayStyle.light,
      automaticallyImplyLeading: false,
      leadingWidth: 64,
      leading: Center(
        child: _CircleButton(
          icon: Icons.arrow_back_rounded,
          tooltip: 'Quay lại',
          solid: !_collapsed,
          onTap: () => Navigator.of(context).maybePop(),
        ),
      ),
      titleSpacing: 0,
      title: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: _collapsed ? 1 : 0,
        child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
      ),
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.parallax,
        stretchModes: const [StretchMode.zoomBackground],
        background: HeaderGallery(place: p),
      ),
    );
  }
}

/// Ô tìm trong bài đánh giá (gõ xong bấm tìm).
class _ReviewSearchField extends StatefulWidget {
  final String initial;
  final ValueChanged<String> onSubmit;

  const _ReviewSearchField({required this.initial, required this.onSubmit});

  @override
  State<_ReviewSearchField> createState() => _ReviewSearchFieldState();
}

class _ReviewSearchFieldState extends State<_ReviewSearchField> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initial);

  @override
  void didUpdateWidget(covariant _ReviewSearchField old) {
    super.didUpdateWidget(old);
    if (widget.initial != _ctrl.text && widget.initial != old.initial) _ctrl.text = widget.initial;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _ctrl,
      textInputAction: TextInputAction.search,
      onSubmitted: widget.onSubmit,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Tìm trong đánh giá',
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        suffixIcon: _ctrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  _ctrl.clear();
                  widget.onSubmit('');
                  setState(() {});
                },
              ),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
      ),
      onChanged: (_) => setState(() {}),
    );
  }
}

/// Thanh tab dính dưới phần đầu.
class _TabStripDelegate extends SliverPersistentHeaderDelegate {
  final List<DetailTab> tabs;
  final DetailTab selected;
  final ValueChanged<DetailTab> onSelect;
  final Color background;
  final Color divider;

  _TabStripDelegate({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.background,
    required this.divider,
  });

  @override
  double get minExtent => 50;

  @override
  double get maxExtent => 50;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final primary = context.scheme.primary;
    return Container(
      decoration: BoxDecoration(
        color: background,
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final t in tabs)
            InkWell(
              onTap: () => onSelect(t),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: t == selected ? primary : Colors.transparent, width: 3),
                  ),
                ),
                child: Text(
                  t.label,
                  style: context.text.titleSmall!.copyWith(
                    color: t == selected ? primary : context.colors.textSecondary,
                    fontWeight: t == selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TabStripDelegate old) =>
      old.selected != selected || old.tabs.length != tabs.length || old.background != background;
}

class _EmptyReviews extends StatelessWidget {
  final VoidCallback onWrite;

  const _EmptyReviews({required this.onWrite});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: context.colors.field,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        children: [
          Icon(Icons.rate_review_outlined, size: 36, color: context.colors.textMuted),
          const SizedBox(height: 10),
          Text('Chưa có đánh giá nào', style: context.text.titleSmall),
          const SizedBox(height: 4),
          Text('Hãy là người đầu tiên chia sẻ trải nghiệm tại đây!',
              textAlign: TextAlign.center, style: context.text.bodySmall),
          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            onPressed: onWrite,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Viết đánh giá'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          ),
        ],
      ),
    );
  }
}

/// Phần đầu: danh mục, tên, điểm, loại · mức giá, trạng thái mở cửa và các nút hành động nhanh.
class _Overview extends StatelessWidget {
  final PlaceModel place;
  final PlaceDetail? detail;
  final bool isOwner;
  final bool saved;
  final bool saving;
  final VoidCallback onReviewsTap;
  final VoidCallback onDirections;
  final VoidCallback onSave;
  final VoidCallback? onCall;
  final VoidCallback onWriteReview;
  final VoidCallback onShare;
  final VoidCallback onCompare;

  const _Overview({
    required this.place,
    required this.detail,
    required this.isOwner,
    required this.saved,
    required this.saving,
    required this.onReviewsTap,
    required this.onDirections,
    required this.onSave,
    required this.onCall,
    required this.onWriteReview,
    required this.onShare,
    required this.onCompare,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hotelClass = detail?.hotelClass;
    final level = place.priceLevel;
    final typeLine = [
      place.typeLabel,
      if (hotelClass != null && hotelClass != place.typeLabel) hotelClass,
      if (level != null) r'$' * level,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (place.hasBanner || isOwner) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (place.hasBanner) const SponsoredBadge(),
                if (isOwner)
                  Pill(
                    label: 'Địa điểm của bạn',
                    icon: Icons.storefront_rounded,
                    color: colors.success,
                    background: colors.successContainer,
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text(place.name, style: context.text.headlineSmall),
          const SizedBox(height: 8),
          if (place.reviewCount > 0)
            InkWell(
              onTap: onReviewsTap,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(formatRating(place.averageRating),
                      style: context.text.titleSmall!.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(width: 5),
                  RatingStars(rating: place.averageRating, size: 16),
                  const SizedBox(width: 5),
                  Text(
                    '(${formatThousands(place.reviewCount)})',
                    style: context.text.bodySmall!.copyWith(
                      decoration: TextDecoration.underline,
                      decorationColor: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            Text('Chưa có đánh giá', style: context.text.bodySmall),
          const SizedBox(height: 4),
          Text(typeLine, style: context.text.bodyMedium!.copyWith(color: colors.textSecondary)),
          if (PlaceOpenStatusLine.hasStatus(place)) ...[
            const SizedBox(height: 4),
            PlaceOpenStatusLine(place: place),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              _QuickAction(icon: Icons.directions_outlined, label: 'Chỉ đường', onTap: onDirections),
              _QuickAction(
                icon: saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                label: saved ? 'Đã lưu' : 'Lưu',
                onTap: saving ? null : onSave,
              ),
              _QuickAction(icon: Icons.call_outlined, label: 'Gọi điện', onTap: onCall),
              _QuickAction(icon: Icons.rate_review_outlined, label: 'Đánh giá', onTap: onWriteReview),
              _QuickAction(icon: Icons.share_outlined, label: 'Chia sẻ', onTap: onShare),
              _QuickAction(icon: Icons.compare_arrows_rounded, label: 'So sánh', onTap: onCompare),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _QuickAction({required this.icon, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final enabled = onTap != null;
    return Expanded(
      child: Opacity(
        opacity: enabled ? 1 : 0.38,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppTheme.radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: scheme.onPrimaryContainer),
                ),
                const SizedBox(height: 8),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Khối nội dung có tiêu đề, ngăn cách bằng đường kẻ mảnh.
class _Section extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final Widget child;

  /// false cho mục đầu tiên ngay dưới dải tab (dải tab đã có đường kẻ dưới)
  final bool divider;

  const _Section({required this.title, this.trailing, required this.child, this.divider = true});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (divider) ...[const Divider(), const SizedBox(height: 16)],
          Row(
            children: [
              Expanded(
                child: Text(title, style: context.text.titleLarge!.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              ?trailing,
            ],
          ),
          SizedBox(height: trailing == null ? 12 : 6),
          child,
        ],
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  final PlaceModel place;
  final PlaceDetail detail;
  final bool divider;

  const _InfoSection({required this.place, required this.detail, this.divider = true});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (place.address != null)
        _InfoRow(
          icon: Icons.location_on_outlined,
          value: place.address!,
          label: 'Địa chỉ · giữ để sao chép',
          actionIcon: Icons.directions_outlined,
          onTap: () => openDirections(context, place),
          onLongPress: () => Launcher.copy(context, place.address!, 'địa chỉ'),
        ),
      if (detail.locatedIn != null)
        _InfoRow(icon: Icons.apartment_rounded, value: detail.locatedIn!, label: 'Nằm trong'),
      if (detail.weeklyHours.isNotEmpty || PlaceOpenStatusLine.hasStatus(place))
        WeeklyHoursTile(place: place, hours: detail.weeklyHours)
      else if (place.openingHours != null)
        _InfoRow(icon: Icons.schedule_rounded, value: place.openingHours!, label: 'Giờ mở cửa'),
      if (detail.checkin != null || detail.checkout != null)
        _InfoRow(
          icon: Icons.room_service_outlined,
          value: 'Nhận phòng ${detail.checkin ?? '—'} · Trả phòng ${detail.checkout ?? '—'}',
          label: 'Giờ nhận / trả phòng',
        ),
      if (place.hasPhone)
        _InfoRow(
          icon: Icons.call_outlined,
          value: place.phoneNumber!,
          label: 'Số điện thoại',
          actionIcon: Icons.phone_forwarded_outlined,
          onTap: () => Launcher.call(context, place.phoneNumber!),
          onLongPress: () => Launcher.copy(context, place.phoneNumber!, 'số điện thoại'),
        ),
      if (place.website != null)
        _InfoRow(
          icon: Icons.language_rounded,
          value: place.website!.replaceFirst(RegExp(r'^https?://(www\.)?'), '').replaceFirst(RegExp(r'/$'), ''),
          label: 'Website',
          actionIcon: Icons.open_in_new_rounded,
          onTap: () => Launcher.website(context, place.website!),
        ),
      for (final (text, href) in detail.links)
        _InfoRow(
          icon: Icons.restaurant_menu_rounded,
          value: text,
          label: 'Liên kết',
          actionIcon: Icons.open_in_new_rounded,
          onTap: () => Launcher.website(context, href),
        ),
      if (detail.plusCode != null)
        _InfoRow(
          icon: Icons.grid_view_rounded,
          value: detail.plusCode!,
          label: 'Plus code · giữ để sao chép',
          onLongPress: () => Launcher.copy(context, detail.plusCode!, 'plus code'),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return _Section(title: 'Thông tin', divider: divider, child: Column(children: rows));
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final IconData? actionIcon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _InfoRow({
    required this.icon,
    required this.value,
    required this.label,
    this.actionIcon,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(AppTheme.radius),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: colors.field, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 21, color: colors.textSecondary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600, height: 1.4)),
                  const SizedBox(height: 1),
                  Text(label, style: context.text.bodySmall!.copyWith(color: colors.textMuted)),
                ],
              ),
            ),
            if (actionIcon != null) ...[
              const SizedBox(width: 8),
              Icon(actionIcon, size: 20, color: context.scheme.primary),
            ],
          ],
        ),
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool solid;
  final VoidCallback onTap;

  const _CircleButton({required this.icon, required this.tooltip, required this.solid, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: solid ? colors.card.withValues(alpha: 0.94) : Colors.transparent,
        boxShadow: solid ? const [BoxShadow(color: Color(0x26000000), blurRadius: 10, offset: Offset(0, 2))] : null,
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, size: 22, color: colors.textPrimary),
      ),
    );
  }
}

class _ChatBar extends StatelessWidget {
  final VoidCallback onChat;

  const _ChatBar({required this.onChat});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onChat,
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                  label: const Text('Nhắn tin với chủ quán'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.card,
      extendBodyBehindAppBar: true,
      appBar: AppBar(backgroundColor: Colors.transparent),
      body: const SkeletonPulse(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBox(height: 300, radius: 0),
            Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: 120, height: 22, radius: 99),
                  SizedBox(height: 14),
                  SkeletonBox(width: 260, height: 26),
                  SizedBox(height: 12),
                  SkeletonBox(width: 180, height: 14),
                  SizedBox(height: 24),
                  SkeletonBox(height: 70, radius: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailError extends StatelessWidget {
  final String? message;
  final VoidCallback onRetry;

  const _DetailError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: EmptyState(
        icon: Icons.wrong_location_outlined,
        title: 'Không tải được địa điểm',
        message: message,
        actionLabel: 'Thử lại',
        onAction: onRetry,
        tint: context.colors.danger,
      ),
    );
  }
}
