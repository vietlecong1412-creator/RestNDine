import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../services/api_exception.dart';
import '../../services/place_service.dart';

/// Một tin trong khung chat; [places] là các quán trợ lý gợi ý kèm theo.
class _Msg {
  _Msg(this.role, this.text, {this.places = const [], this.remembered = const [], this.error = false});

  final String role, text;
  final List<Map<String, dynamic>> places;
  final List<String> remembered;
  final bool error;
}

/// Khung chat trợ lý AI tìm quán (bản app của wwwroot/js/assistant-chat.js), mở khi chạm nhân vật trên bản đồ.
/// [where]: vị trí để tìm quanh đó (center = tâm bản đồ vì chưa có vị trí người dùng); [onOpen]: chạm một quán gợi ý.
Future<void> showAssistantSheet(
  BuildContext context, {
  required ({double lat, double lng, bool center})? Function() where,
  required void Function(int placeId) onOpen,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.8,
      child: _AssistantChat(where: where, onOpen: onOpen),
    ),
  );
}

class _AssistantChat extends StatefulWidget {
  const _AssistantChat({required this.where, required this.onOpen});

  final ({double lat, double lng, bool center})? Function() where;
  final void Function(int placeId) onOpen;

  @override
  State<_AssistantChat> createState() => _AssistantChatState();
}

class _AssistantChatState extends State<_AssistantChat> {
  static const _welcome =
      'Chào bạn! 👋 Cứ nói như nói chuyện: bạn muốn ăn gì, đi với ai, đi bằng gì. '
      'Mình sẽ chọn 1–2 chỗ hợp nhất cho bạn, không phải lướt cả trăm quán.';
  static const _startChips = ['Trưa nay ăn gì?', 'Cà phê yên tĩnh làm việc', 'Đi nhậu với bạn, xe máy'];

  // shortcut: hội thoại và quán đã gợi ý chỉ giữ trong lúc app mở (người đăng nhập thì máy chủ nhớ lịch sử),
  // muốn giữ qua lần mở app thì lưu vào bộ nhớ máy
  static final List<_Msg> _msgs = [];
  static final List<int> _seen = [];
  static List<String> _chips = _startChips;

  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom());
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent + 200,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _send(String raw) async {
    final text = raw.replaceFirst(RegExp(r'^[^\p{L}\d]+', unicode: true), '').trim(); // bỏ biểu tượng đầu chip
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _busy = true;
      _chips = const [];
      _msgs.add(_Msg('user', text));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom());
    final w = widget.where();
    _Msg reply;
    var chips = const <String>[];
    try {
      final d = await PlaceService().assistantChat(
        [
          // Tin lỗi không gửi lại cho AI
          for (final m in _msgs.where((m) => !m.error).toList().reversed.take(12).toList().reversed)
            {'role': m.role, 'text': m.text},
        ],
        lat: w?.lat,
        lng: w?.lng,
        center: w?.center ?? false,
        seen: List.of(_seen),
      );
      final places = [for (final p in (d['places'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
      reply = _Msg(
        'assistant',
        d['reply'] as String? ?? '',
        places: places,
        remembered: [for (final r in (d['remembered'] as List? ?? const [])) '$r'],
      );
      chips = [for (final c in (d['quickReplies'] as List? ?? const [])) '$c'];
      for (final p in places) {
        final id = p['id'] as int;
        _seen
          ..remove(id)
          ..add(id);
      }
      if (_seen.length > 30) _seen.removeRange(0, _seen.length - 30);
    } on ApiException catch (e) {
      reply = _Msg('assistant', e.message, error: true);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msgs.add(reply);
      _chips = chips;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
            child: Row(
              children: [
                Image.asset('assets/assistant.png', width: 28, height: 28, excludeFromSemantics: true),
                const SizedBox(width: 8),
                Expanded(child: Text('Trợ lý tìm quán', style: context.text.titleMedium)),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _msgs.clear();
                          _chips = _startChips;
                        }),
                  child: const Text('Trò chuyện mới'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                _bubble(context, _Msg('assistant', _welcome)),
                for (final m in _msgs) _bubble(context, m),
                if (_busy)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Semantics(
                        label: 'Đang trả lời',
                        child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: colors.brand),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_chips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [for (final c in _chips) ActionChip(label: Text(c), onPressed: () => _send(c))],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: TextField(
                controller: _input,
                maxLength: 300,
                textInputAction: TextInputAction.send,
                onSubmitted: _send,
                decoration: InputDecoration(
                  isDense: true,
                  counterText: '',
                  hintText: 'Mình muốn ăn…',
                  border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
                  suffixIcon: IconButton(
                    tooltip: 'Gửi',
                    icon: Icon(Icons.send_rounded, color: colors.brand),
                    onPressed: _busy ? null : () => _send(_input.text),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(BuildContext context, _Msg m) {
    final colors = context.colors;
    final mine = m.role == 'user';
    final style = context.text.bodyMedium!.copyWith(
      color: mine ? Colors.white : (m.error ? colors.danger : colors.textPrimary),
      height: 1.4,
    );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.85),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: mine ? colors.brand : (m.error ? colors.dangerContainer : colors.field),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(m.text, style: style),
              ),
              for (final p in m.places) _placeCard(context, p),
              if (m.remembered.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                    '📝 Mình sẽ nhớ: ${m.remembered.join(', ')}',
                    style: context.text.bodySmall!.copyWith(color: colors.textMuted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _placeCard(BuildContext context, Map<String, dynamic> p) {
    final colors = context.colors;
    final km = (p['km'] as num).toDouble();
    final familiar = p['tag'] == 'quen';
    final reason = p['reason'] as String?;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.brand.withValues(alpha: 0.4)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            Navigator.pop(context);
            widget.onOpen(p['id'] as int);
          },
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p['name']}', style: context.text.titleSmall),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '📍 ${km < 1 ? '${(km * 1000).round()} m' : '${'$km'.replaceAll('.', ',')} km'} · ',
                      style: context.text.bodySmall!.copyWith(color: colors.textSecondary),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: familiar ? colors.successContainer : colors.aiContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        familiar ? 'Quán quen' : 'Chưa đến',
                        style: context.text.labelSmall!.copyWith(color: familiar ? colors.success : colors.ai),
                      ),
                    ),
                  ],
                ),
                if (reason != null && reason.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(reason, style: context.text.bodySmall!.copyWith(color: colors.textSecondary)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
