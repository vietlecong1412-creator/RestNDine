import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../config/app_theme.dart';
import '../../models/place_comparison.dart';
import '../../models/place_model.dart';
import '../../providers/place_provider.dart';
import '../../services/api_exception.dart';
import '../../services/place_service.dart';
import '../../utils/formatters.dart';
import '../../widgets/common.dart';
import '../place_detail/place_detail_screen.dart';

/// Nút "So sánh" ở màn chi tiết: chọn nơi thứ hai rồi mở bảng so sánh.
Future<void> openCompare(BuildContext context, PlaceModel first) async {
  final second = await showModalBottomSheet<PlaceModel>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _PickSecond(first: first),
  );
  if (second == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompareScreen(a: first, b: second)));
}

/// Chọn nơi thứ hai: gõ tên (không cần dấu); chưa gõ thì gợi ý các nơi gần nơi thứ nhất cùng loại.
class _PickSecond extends StatefulWidget {
  final PlaceModel first;

  const _PickSecond({required this.first});

  @override
  State<_PickSecond> createState() => _PickSecondState();
}

class _PickSecondState extends State<_PickSecond> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final prov = context.read<PlaceProvider>();
    final first = widget.first;
    final tokens = foldVietnamese(_query).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final List<PlaceModel> list;
    if (tokens.isEmpty) {
      double d(PlaceModel p) => distanceMeters(first.latitude, first.longitude, p.latitude, p.longitude);
      list = [
        for (final p in prov.places)
          if (p.id != first.id && p.type == first.type && p.hasValidLocation) p,
      ]..sort((x, y) => d(x).compareTo(d(y)));
    } else {
      final scored = [
        for (final p in prov.places)
          if (p.id != first.id) (p, p.searchScore(tokens)),
      ].where((x) => x.$2 > 0).toList()
        ..sort((x, y) => y.$2.compareTo(x.$2));
      list = [for (final x in scored) x.$1];
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'So ${first.name} với…',
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (tokens.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Gần ${first.name}', style: context.text.labelLarge),
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? const EmptyState(icon: Icons.search_off_rounded, title: 'Không tìm thấy địa điểm')
                : ListView.builder(
                    itemCount: list.length.clamp(0, 50),
                    itemBuilder: (_, i) {
                      final p = list[i];
                      return ListTile(
                        leading: Icon(p.type.icon),
                        title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(p.address ?? p.typeLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => Navigator.pop(context, p),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class CompareScreen extends StatefulWidget {
  final PlaceModel a, b;

  const CompareScreen({super.key, required this.a, required this.b});

  @override
  State<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends State<CompareScreen> {
  late Future<PlaceComparison> _future = _load();

  Future<PlaceComparison> _load() => PlaceService().compare(widget.a.id, widget.b.id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('So sánh địa điểm')),
      body: FutureBuilder<PlaceComparison>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            final msg = snap.error is ApiException ? (snap.error as ApiException).message : 'Không so sánh được.';
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: msg,
              actionLabel: 'Thử lại',
              onAction: () => setState(() => _future = _load()),
            );
          }
          final c = snap.data;
          if (c == null) return const Center(child: CircularProgressIndicator());
          return _CompareBody(c: c);
        },
      ),
    );
  }
}

class _CompareBody extends StatelessWidget {
  final PlaceComparison c;

  const _CompareBody({required this.c});

  void _open(BuildContext context, int id) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaceDetailScreen(placeId: id)));

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final a = c.a, b = c.b;
    Widget row(String label, Widget left, Widget right) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: context.text.labelLarge!.copyWith(color: colors.textSecondary)),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Expanded(child: left), const SizedBox(width: 12), Expanded(child: right)],
              ),
            ],
          ),
        );
    Text value(String text, {bool win = false, Color? color}) =>
        Text(text, style: context.text.bodyMedium!.copyWith(fontWeight: win ? FontWeight.w800 : null, color: color));
    Widget bullets(List<String> xs, String empty) => xs.isEmpty
        ? value(empty)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (final x in xs) Padding(padding: const EdgeInsets.only(bottom: 4), child: value('• $x'))],
          );
    Widget bar(int pct, bool win) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            value('$pct%', win: win),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: pct / 100,
                minHeight: 8,
                color: colors.success,
                backgroundColor: colors.border,
              ),
            ),
          ],
        );
    String rating(ComparedPlace p) =>
        p.rating == null ? 'Chưa có' : '${formatRating(p.rating!)}★ (${formatThousands(p.reviewCount)})';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.brand.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(AppTheme.radius),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Image.asset('assets/assistant.png', width: 24, height: 24, excludeFromSemantics: true),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(c.verdict, style: context.text.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              for (final p in c.points)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('• $p', style: context.text.bodyMedium!.copyWith(color: colors.textSecondary)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        row(
          'Địa điểm',
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
            onPressed: () => _open(context, a.id),
            child: Text(a.name, style: context.text.titleSmall!.copyWith(color: context.scheme.primary)),
          ),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
            onPressed: () => _open(context, b.id),
            child: Text(b.name, style: context.text.titleSmall!.copyWith(color: context.scheme.primary)),
          ),
        ),
        const Divider(),
        row('Điểm sao', value(rating(a), win: (a.rating ?? 0) > (b.rating ?? 0)),
            value(rating(b), win: (b.rating ?? 0) > (a.rating ?? 0))),
        const Divider(),
        row('Giá', value(a.price ?? 'Chưa rõ'), value(b.price ?? 'Chưa rõ')),
        const Divider(),
        row(
          'Giờ mở cửa',
          value(a.openText ?? 'Chưa rõ',
              color: a.isOpen == null ? null : (a.isOpen! ? colors.success : colors.danger)),
          value(b.openText ?? 'Chưa rõ',
              color: b.isOpen == null ? null : (b.isOpen! ? colors.success : colors.danger)),
        ),
        for (final x in c.aspects) ...[
          const Divider(),
          row('${x.label} (tỉ lệ khen)', bar(x.a, x.a > x.b), bar(x.b, x.b > x.a)),
        ],
        const Divider(),
        row('Khách khen', bullets(a.pros, 'Chưa có tóm tắt AI'), bullets(b.pros, 'Chưa có tóm tắt AI')),
        const Divider(),
        row('Khách chê', bullets(a.cons, '—'), bullets(b.cons, '—')),
      ],
    );
  }
}
