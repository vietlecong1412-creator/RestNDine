import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/place_model.dart';
import '../../services/place_service.dart';
import '../../utils/formatters.dart';

/// Ghim đã được đưa ra giữa bản đồ ([pin], cùng toạ độ với bản đồ) và mép trên phần bản đồ
/// không bị khung tìm kiếm che ([top]).
typedef MascotReveal = ({Rect pin, double top});

/// Nhân vật ghim ở góc phải dưới bản đồ, bản app của wwwroot/js/mascot.js trên web.
///
/// Mở bản đồ thì vẫy tay chào. Tìm kiếm xong, [MapMascotState.suggest] chọn ngẫu nhiên một nơi
/// gần bạn, nhờ bản đồ đưa ghim nơi đó ra giữa ([reveal]) rồi nhảy tới chỉ vào và nói một điểm cộng
/// trong tóm tắt AI của nơi đó. Chạm vào nhân vật: hỏi bằng câu tự nhiên ([ask]) hoặc nhờ chọn giúp quán
/// ăn hôm nay ([spinPool]). Là lớp phủ cả bản đồ (Positioned.fill) nhưng chỉ các nút và hộp thoại
/// nhận chạm: kéo bản đồ xuyên qua nhân vật được.
class MapMascot extends StatefulWidget {
  const MapMascot({
    super.key,
    required this.enabled,
    required this.reveal,
    required this.onTarget,
    required this.onOpen,
    this.ask,
    this.spinPool,
  });

  /// false thì thu nhỏ ẩn đi và về góc (đang xem thẻ địa điểm, đang chỉ đường).
  final bool enabled;

  /// Đưa ghim của nơi được chọn ra giữa phần bản đồ đang thấy; null nếu không đưa được.
  final MascotReveal? Function(PlaceModel place) reveal;

  /// Nơi đang được chỉ, để tô vàng ghim; null khi nhân vật về góc.
  final ValueChanged<PlaceModel?> onTarget;

  /// Chạm tên nơi trong hộp thoại.
  final ValueChanged<PlaceModel> onOpen;

  /// Hỏi bằng câu tự nhiên: tối đa 3 nơi kèm lý do, hoặc lời báo lỗi.
  final Future<({List<(PlaceModel, String?)> results, String? error})> Function(String question)? ask;

  /// Các quán ăn đang mở gần bạn cho nút "Hôm nay ăn gì?".
  final List<PlaceModel> Function()? spinPool;

  @override
  State<MapMascot> createState() => MapMascotState();
}

class MapMascotState extends State<MapMascot> with TickerProviderStateMixin {
  /// Khung vẽ 120×150 thu về 52 px bề ngang.
  static const _size = Size(52, 65);

  /// Góc nhà: ngay trên nút "Vị trí của tôi" (right 16, bottom 34, cao 48).
  static const _homeRight = 14.0, _homeBottom = 92.0;

  static const _greeting = 'Xin chào! 👋 Hôm nay bạn muốn đi đâu? Gõ vào ô tìm kiếm, hoặc chạm vào mình để hỏi nhé.';

  // Trong một lần mở app: chỉ chào một lần; bấm ẩn thì ẩn tới khi mở lại app
  static bool _greeted = false;
  static bool _hidden = false;

  // Nhịp một lần nhảy (ms): nhún lấy đà, bay (lâu hơn khi đi xa), tiếp đất nhún lại
  static const _crouchMs = 140.0, _landMs = 280.0;

  final _service = PlaceService();
  final _random = math.Random();
  final _openName = TapGestureRecognizer();
  final _askCtrl = TextEditingController();
  final _askFocus = FocusNode();

  /// Một nút bấm cho mỗi tên nơi trong câu trả lời; tạo lại mỗi lần trả lời.
  List<TapGestureRecognizer> _answerLinks = [];

  /// Một vòng 4,8 s: nhún 2 lần, chọc tay 3 lần, chớp mắt 1 lần.
  late final _idle = AnimationController(vsync: this, duration: const Duration(milliseconds: 4800));
  late final _hop = AnimationController(vsync: this, value: 1);
  late final _wave = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  late final _talk = AnimationController(vsync: this, duration: const Duration(milliseconds: 2240));

  Timer? _greetTimer, _quietTimer;
  int _token = 0;

  /// Máy bật "giảm chuyển động": không nhún, không nhảy, đổi chỗ ngay.
  bool _still = false;
  Size _area = Size.zero;

  /// Mép trên phần bản đồ không bị khung tìm kiếm che (từ lần [MapMascot.reveal] gần nhất).
  double _top = 0;

  // Góc trên trái của nhân vật trong lớp phủ. [_to] null là đứng ở góc nhà (theo cỡ lớp phủ);
  // đang nhảy thì đi từ [_from] tới [_to].
  Offset? _from, _to;
  double _flyMs = 600, _lift = 0, _dir = 0;

  bool _suggesting = false, _pointing = false, _speaking = false;
  PlaceModel? _target;

  // Hộp thoại: [_sayHead] + tên [_sayPlace] + [_sayTail]; không có nơi thì [_sayText] (null = lời chào);
  // [_answer] là danh sách trả lời câu hỏi [_question]; [_asking] là ô hỏi. [_bubbleAt] là chỗ nhân vật đứng lúc nói
  PlaceModel? _sayPlace;
  String _sayHead = '', _sayTail = '';
  String? _sayText, _question;
  List<(PlaceModel, String?)>? _answer;
  bool _asking = false;
  Rect? _bubbleAt;

  /// Đang chọn nơi hoặc đang chỉ: màn hình bản đồ gọi [home] khi kết quả tìm kiếm đổi hay bản đồ bị dời đi.
  bool get suggesting => _suggesting;

  @override
  void initState() {
    super.initState();
    if (!_greeted && !_hidden) _greetTimer = Timer(const Duration(milliseconds: 700), _greet);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _idle.value = 0;
    } else if (!_idle.isAnimating) {
      _idle.repeat();
    }
  }

  @override
  void didUpdateWidget(MapMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Bị ẩn (mở thẻ địa điểm, chỉ đường): về góc sau khung hình này, vì home báo onTarget cho màn hình cha
    if (oldWidget.enabled && !widget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) home();
      });
    }
  }

  @override
  void dispose() {
    _greetTimer?.cancel();
    _quietTimer?.cancel();
    _openName.dispose();
    _askCtrl.dispose();
    _askFocus.dispose();
    for (final r in _answerLinks) {
      r.dispose();
    }
    _idle.dispose();
    _hop.dispose();
    _wave.dispose();
    _talk.dispose();
    super.dispose();
  }

  /// Chọn ngẫu nhiên một nơi trong [places] (nên là vài nơi gần người dùng nhất), ưu tiên nơi có
  /// điểm cộng trong tóm tắt AI, rồi nhảy tới chỉ vào ghim và nói gợi ý.
  Future<void> suggest(List<PlaceModel> places) async {
    if (_hidden || !widget.enabled || places.isEmpty || _area.isEmpty) return;
    home();
    final my = ++_token;
    _suggesting = true;
    final pool = [...places]..shuffle(_random);
    final first = pool.take(3).toList();
    final pros = await Future.wait(first.map((p) => _service.getAiPros(p.id)));
    if (my != _token || !mounted || !widget.enabled) return;

    final i = pros.indexWhere((p) => p.isNotEmpty);
    final pick = i < 0 ? pool.first : first[i];
    if (!await _pointAt(pick, my)) return;
    _say(
      place: pick,
      head: 'Sao bạn không thử đến ',
      tail: '?${i < 0 ? _ratingTail(pick) : ' Khách khen: ${_lowerFirst(pros[i][_random.nextInt(pros[i].length)])}'}',
    );
  }

  /// Nhờ bản đồ đưa ghim [pick] ra giữa rồi nhảy tới chỉ vào; false nếu không đưa được hoặc bị lượt khác cắt ngang.
  Future<bool> _pointAt(PlaceModel pick, int my) async {
    final shown = widget.reveal(pick);
    if (shown == null) {
      _suggesting = false;
      return false;
    }
    if (_speaking) setState(() => _speaking = false); // hộp thoại "đang nghĩ" tắt trước khi nhảy
    _top = shown.top;
    _target = pick;
    widget.onTarget(pick);
    if (!await _moveTo(_beside(shown.pin)) || my != _token || !mounted) return false;
    setState(() => _pointing = true);
    return true;
  }

  /// Chạm vào nhân vật: mở ô hỏi (đang mở thì đóng).
  void _menu() {
    if (_speaking && _asking) return home();
    home();
    _say(asking: true);
    _askFocus.requestFocus();
  }

  Future<void> _ask(String question) async {
    final q = question.trim();
    final ask = widget.ask;
    if (q.isEmpty || ask == null) return;
    _askFocus.unfocus(); // đóng bàn phím: bản đồ cao lại trước khi đưa ghim ra giữa
    final my = ++_token;
    _suggesting = true;
    _say(text: 'Để mình nghĩ chút… 🤔');
    _quietTimer?.cancel();
    final r = await ask(q);
    if (my != _token || !mounted) return;
    if (r.results.isEmpty) {
      _suggesting = false;
      _say(text: r.error ?? 'Mình chưa tìm được chỗ nào hợp. Bạn thử tả khác đi?');
      return;
    }
    if (!await _pointAt(r.results.first.$1, my)) return;
    _askCtrl.clear();
    _say(answer: r.results, question: q, seconds: 30); // danh sách dài hơn: cho đọc lâu hơn
  }

  Future<void> _spin() async {
    _askFocus.unfocus();
    final pool = widget.spinPool?.call() ?? const <PlaceModel>[];
    final my = ++_token;
    if (pool.isEmpty) {
      _say(text: 'Quanh đây chưa có quán ăn nào đang mở để mình chọn 😅');
      return;
    }
    _suggesting = true;
    final pick = pool[_random.nextInt(pool.length)];
    if (!_still) {
      // Quay: tên quán đổi liên tục, chậm dần rồi dừng
      _wave.forward(from: 0);
      for (var d = 60.0; d < 320; d *= 1.18) {
        _say(text: '🎲 ${pool[_random.nextInt(pool.length)].name}');
        await Future<void>.delayed(Duration(milliseconds: d.round()));
        if (my != _token || !mounted) return;
      }
    }
    if (!await _pointAt(pick, my)) return;
    _say(place: pick, head: 'Chốt! Hôm nay ăn ở ', tail: ' nhé 😋');
  }

  /// Huỷ gợi ý đang chạy, tắt hộp thoại, về góc nhà.
  void home() {
    if (!_suggesting && !_speaking && _target == null && _to == null && !_hop.isAnimating) return;
    _token++;
    _quietTimer?.cancel();
    _suggesting = false;
    if (_target != null) {
      _target = null;
      widget.onTarget(null);
    }
    if (!mounted) return;
    if (_asking) _askFocus.unfocus();
    _wave.stop();
    _talk.stop();
    setState(() {
      _speaking = false;
      _pointing = false;
    });
    if (_to != null || _hop.isAnimating) unawaited(_moveTo(null));
  }

  void _greet() {
    if (!mounted || _hidden || !widget.enabled) return;
    _greeted = true;
    if (!_still) _wave.forward(from: 0);
    _say();
  }

  /// Nói một câu (không truyền gì = lời chào). Ô hỏi ([asking]) không tự tắt vì người dùng đang gõ.
  void _say({
    PlaceModel? place,
    String head = '',
    String tail = '',
    String? text,
    List<(PlaceModel, String?)>? answer,
    String? question,
    bool asking = false,
    int seconds = 15,
  }) {
    _quietTimer?.cancel();
    for (final r in _answerLinks) {
      r.dispose();
    }
    _answerLinks = [
      for (final (p, _) in answer ?? const <(PlaceModel, String?)>[]) TapGestureRecognizer()..onTap = () => _open(p),
    ];
    setState(() {
      _speaking = true;
      _sayPlace = place;
      _sayHead = head;
      _sayTail = tail;
      _sayText = text;
      _answer = answer;
      _question = question;
      _asking = asking;
      _bubbleAt = _pos() & _size;
    });
    if (!_still && !asking) _talk.forward(from: 0);
    if (!asking) _quietTimer = Timer(Duration(seconds: seconds), home);
  }

  void _open(PlaceModel place) {
    home();
    widget.onOpen(place);
  }

  void _hide() {
    home();
    _greetTimer?.cancel();
    setState(() => _hidden = true);
  }

  /// Bản đồ đổi cỡ (bàn phím đóng/mở) trong lúc đang chỉ: ghim dời chỗ trên màn hình, nhân vật đi theo.
  void _follow() {
    final target = _target;
    if (!mounted || !_pointing || target == null) return;
    final shown = widget.reveal(target);
    if (shown == null) return home();
    _top = shown.top;
    final to = _beside(shown.pin);
    setState(() {
      _from = _to = to;
      _bubbleAt = to & _size;
    });
  }

  Offset get _home => Offset(_area.width - _homeRight - _size.width, _area.height - _homeBottom - _size.height);

  /// Chỗ đứng cạnh ghim: tay trái (mép trái nhân vật, 47% chiều cao) chạm mép phải ghim, ngang phần đầu ghim.
  Offset _beside(Rect pin) => Offset(
    _clamp(pin.right + 2, 4, _area.width - _size.width - 4),
    _clamp(pin.top + pin.height * .35 - _size.height * .47, _top + 4, _area.height - _size.height - 4),
  );

  static double _clamp(double v, double lo, double hi) => math.max(lo, math.min(hi, v));

  double get _totalMs => _crouchMs + _flyMs + _landMs;

  /// Phần đường bay đã đi (0..1) của lần nhảy đang chạy.
  double get _flight => ((_hop.value * _totalMs - _crouchMs) / _flyMs).clamp(0.0, 1.0);

  /// Chỗ đang đứng (giữa chừng nếu đang nhảy, chưa tính độ cao của cú nhảy).
  Offset _pos() {
    final to = _to ?? _home;
    return Offset.lerp(_from ?? to, to, Curves.easeInOut.transform(_flight))!;
  }

  /// Nhảy tới [to] (null = về góc nhà). false nếu bị lần nhảy khác hoặc việc huỷ màn hình cắt ngang.
  Future<bool> _moveTo(Offset? to) async {
    final from = _pos(), dest = to ?? _home;
    final d = (dest - from).distance;
    setState(() {
      _from = from;
      _to = to;
      _dir = (dest.dx - from.dx).sign;
    });
    if (_still || d < 1) {
      _hop.value = 1;
      return true;
    }
    _flyMs = _clamp(400 + d * .5, 450, 900);
    _lift = _clamp(d * .25, 50, 140);
    _hop.duration = Duration(milliseconds: _totalMs.round());
    try {
      await _hop.forward(from: 0).orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) {
      // Đã ẩn: để lại nút nhỏ đứng yên ở góc nhà để gọi nhân vật về
      return Stack(
        children: [
          if (widget.enabled)
            Positioned(
              right: _homeRight + 8,
              bottom: _homeBottom + 8,
              child: _ShowButton(onTap: () => setState(() => _hidden = false)),
            ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final area = box.biggest;
        if (area != _area) {
          if (!_area.isEmpty && _pointing) WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
          _area = area;
          // Góc nhà tính theo cỡ lớp phủ, hộp thoại đang nói ở góc nhà phải dời theo: mở app chậm thì lời chào
          // đến khi chưa biết cỡ màn hình thật (cỡ 0), bàn phím mở cũng đẩy góc nhà lên
          if (_speaking && _to == null) _bubbleAt = _pos() & _size;
        }
        return Stack(
          children: [
            if (_bubbleAt != null) _bubble(context, _bubbleAt!),
            AnimatedBuilder(
              animation: Listenable.merge([_hop, _idle, _wave, _talk]),
              builder: (context, _) => _figure(context),
            ),
          ],
        );
      },
    );
  }

  Widget _figure(BuildContext context) {
    final colors = context.colors;
    // Dáng người theo từng chặng của cú nhảy: nhún xuống, duỗi người bay lên và nghiêng theo hướng đi, tiếp đất bẹp ra
    final ms = _hop.value * _totalMs;
    var sx = 1.0, sy = 1.0, tilt = 0.0, lift = 0.0;
    if (_hop.isAnimating) {
      if (ms < _crouchMs) {
        final k = Curves.easeOut.transform(ms / _crouchMs);
        sx = 1 + .12 * k;
        sy = 1 - .18 * k;
      } else if (ms < _crouchMs + _flyMs) {
        final p = (ms - _crouchMs) / _flyMs, k = math.min(1.0, p * 2);
        lift = -_lift * 4 * p * (1 - p);
        sx = .92 + .08 * k;
        sy = 1.1 - .1 * k;
        tilt = _dir * 10 * math.pi / 180 * math.sin(math.pi * p);
      } else {
        final k = Curves.easeOut.transform(((ms - _crouchMs - _flyMs) / _landMs).clamp(0.0, 1.0));
        sx = 1.12 - .12 * k;
        sy = .85 + .15 * k;
      }
    }
    final at = _pos();
    return Positioned(
      left: at.dx,
      top: at.dy + lift - 6,
      width: _size.width + 8,
      height: _size.height + 6,
      child: IgnorePointer(
        ignoring: !widget.enabled,
        child: ExcludeSemantics(
          excluding: !widget.enabled,
          child: AnimatedScale(
            scale: widget.enabled ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.bottomLeft,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: _size.width,
                  height: _size.height,
                  // Chạm vào nhân vật để hỏi (lúc không có hàm hỏi thì chỉ để nhìn)
                  child: Semantics(
                    button: widget.ask != null,
                    label: widget.ask != null ? 'Hỏi nhân vật' : null,
                    child: GestureDetector(
                      onTap: widget.ask != null ? _menu : null,
                      child: Transform.rotate(
                        angle: tilt,
                        alignment: Alignment.bottomCenter,
                        child: Transform.scale(
                          scaleX: sx,
                          scaleY: sy,
                          alignment: Alignment.bottomCenter,
                          child: CustomPaint(painter: _painter(colors.brand)),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(top: 0, right: 0, child: _HideButton(onTap: _hide)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  _MascotPainter _painter(Color body) {
    final t = _idle.value;
    const deg = math.pi / 180;
    return _MascotPainter(
      body: body,
      bob: -2 * (1 - math.cos(4 * math.pi * t)),
      shadow: (1 - math.cos(4 * math.pi * t)) / 2,
      blink: t < .93 ? 1 : (t < .96 ? 1 - 30 * (t - .93) : .1 + 22.5 * (t - .96)),
      armLeft: _pointing ? (58 + 5 * math.sin(6 * math.pi * t)) * deg : 0,
      armRight: _wave.isAnimating ? _waveAngle(_wave.value) : 0,
      look: _pointing ? -3 : 0,
      mouthOpen: _talk.isAnimating && (_talk.value * 7) % 1 < .5,
    );
  }

  /// Vẫy tay: 0 → -115° → -80° → -115° → -80° → -115° → 0, như keyframes m-wave trên web.
  static double _waveAngle(double v) {
    const keys = [0.0, .2, .35, .5, .65, .8, 1.0];
    const angles = [0.0, -115.0, -80.0, -115.0, -80.0, -115.0, 0.0];
    for (var i = 1; i < keys.length; i++) {
      if (v <= keys[i]) {
        final k = Curves.easeInOut.transform((v - keys[i - 1]) / (keys[i] - keys[i - 1]));
        return (angles[i - 1] + (angles[i] - angles[i - 1]) * k) * math.pi / 180;
      }
    }
    return 0;
  }

  /// Hộp thoại mở về phía giữa màn hình; phía trên không đủ chỗ (bị khung tìm kiếm che) thì mở xuống dưới.
  Widget _bubble(BuildContext context, Rect m) {
    final colors = context.colors;
    final toLeft = m.center.dx >= _area.width / 2;
    final above = m.top - _top >= 130;
    final maxWidth = math.max(140.0, math.min(270.0, toLeft ? m.right - 8 : _area.width - m.left - 8));
    final place = _sayPlace, answer = _answer;
    final link = TextStyle(
      color: context.scheme.primary,
      fontWeight: FontWeight.w700,
      decoration: TextDecoration.underline,
    );
    final line = answer != null
        ? TextSpan(
            children: [
              TextSpan(text: 'Hợp với “$_question” nhất là:'),
              for (var i = 0; i < answer.length; i++) ...[
                TextSpan(text: '\n${i + 1}. '),
                TextSpan(text: answer[i].$1.name, style: link, recognizer: _answerLinks[i]),
                if (answer[i].$2 != null) TextSpan(text: ' — ${_lowerFirst(answer[i].$2!)}'),
              ],
            ],
          )
        : place != null
        ? TextSpan(
            children: [
              TextSpan(text: _sayHead),
              TextSpan(text: place.name, style: link, recognizer: _openName..onTap = () => _open(place)),
              TextSpan(text: _sayTail),
            ],
          )
        : TextSpan(text: _sayText ?? _greeting);
    final textStyle = context.text.bodyMedium!.copyWith(color: colors.textPrimary, height: 1.4);
    final box = Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 2, 8),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
        boxShadow: colors.softShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: _asking
                  ? _askForm(context, textStyle)
                  : Semantics(liveRegion: true, child: Text.rich(line, style: textStyle)),
            ),
          ),
          IconButton(
            tooltip: 'Đóng',
            onPressed: home,
            icon: Icon(Icons.close_rounded, size: 18, color: colors.textMuted),
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
    final tail = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 19),
      child: CustomPaint(
        size: const Size(14, 8),
        painter: _TailPainter(colors.card, down: above),
      ),
    );
    return Positioned(
      left: toLeft ? null : m.left,
      right: toLeft ? _area.width - m.right : null,
      bottom: above ? _area.height - m.top + 2 : null,
      top: above ? null : m.bottom + 2,
      child: IgnorePointer(
        ignoring: !_speaking,
        child: ExcludeSemantics(
          excluding: !_speaking,
          child: AnimatedOpacity(
            opacity: _speaking ? 1 : 0,
            duration: _still ? Duration.zero : const Duration(milliseconds: 200),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: toLeft ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: above ? [box, tail] : [tail, box],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _askForm(BuildContext context, TextStyle textStyle) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Bạn muốn đi đâu? Cứ tả như nói chuyện nhé.', style: textStyle),
        const SizedBox(height: 8),
        TextField(
          controller: _askCtrl,
          focusNode: _askFocus,
          maxLength: 300,
          textInputAction: TextInputAction.search,
          onSubmitted: _ask,
          decoration: InputDecoration(
            isDense: true,
            counterText: '',
            hintText: 'Mình muốn…',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: 'Hỏi',
              icon: Icon(Icons.send_rounded, color: context.scheme.primary),
              onPressed: () => _ask(_askCtrl.text),
            ),
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: _spin,
          style: TextButton.styleFrom(backgroundColor: colors.brand.withValues(alpha: 0.1)),
          child: const Text('🎲 Hôm nay ăn gì?'),
        ),
      ],
    );
  }

  static String _ratingTail(PlaceModel p) {
    final r = p.rating, n = p.totalReviews ?? 0;
    return r == null || n == 0 ? '' : ' Nơi này được ${formatRating(r)}★ từ $n lượt đánh giá.';
  }

  /// "Nhân viên thân thiện." → "nhân viên thân thiện." để nối sau "Khách khen:"; giữ từ viết hoa hết (BBQ).
  static String _lowerFirst(String s) {
    final word = s.split(' ').first;
    if (s.isEmpty || (word.length > 1 && word == word.toUpperCase())) return s;
    return s[0].toLowerCase() + s.substring(1);
  }
}

/// Nút nhỏ ở góc nhân vật để ẩn nó (người không thích hình động vẫn tắt được).
class _ShowButton extends StatelessWidget {
  final VoidCallback onTap;

  const _ShowButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: 'Hiện nhân vật',
      child: Material(
        color: colors.card,
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: const SizedBox(
            width: 44,
            height: 44,
            child: Center(child: Text('📍', style: TextStyle(fontSize: 20))),
          ),
        ),
      ),
    );
  }
}

class _HideButton extends StatelessWidget {
  final VoidCallback onTap;

  const _HideButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: 'Ẩn nhân vật',
      child: InkResponse(
        onTap: onTap,
        radius: 16,
        child: SizedBox(
          width: 28,
          height: 28,
          child: Center(
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(color: colors.card, shape: BoxShape.circle, boxShadow: colors.softShadow),
              child: Icon(Icons.close_rounded, size: 13, color: colors.textMuted),
            ),
          ),
        ),
      ),
    );
  }
}

/// Đuôi hộp thoại chỉ về nhân vật.
class _TailPainter extends CustomPainter {
  final Color color;
  final bool down;

  const _TailPainter(this.color, {required this.down});

  @override
  void paint(Canvas canvas, Size size) {
    final path = down
        ? (Path()
            ..moveTo(0, 0)
            ..lineTo(size.width, 0)
            ..lineTo(size.width / 2, size.height))
        : (Path()
            ..moveTo(0, size.height)
            ..lineTo(size.width, size.height)
            ..lineTo(size.width / 2, 0));
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.color != color || old.down != down;
}

/// Vẽ nhân vật theo đúng hình SVG của bản web (khung 120×150): thân ghim cam có mặt, hai tay, bóng dưới chân.
class _MascotPainter extends CustomPainter {
  const _MascotPainter({
    required this.body,
    required this.bob,
    required this.shadow,
    required this.blink,
    required this.armLeft,
    required this.armRight,
    required this.look,
    required this.mouthOpen,
  });

  final Color body;

  /// Nhún (đơn vị khung vẽ, âm là lên) và độ thu của bóng dưới chân lúc nhún lên (0..1).
  final double bob, shadow;

  /// Độ mở mắt (0,1 là nhắm).
  final double blink;

  /// Góc tay quanh vai (radian, dương là theo chiều kim đồng hồ).
  final double armLeft, armRight;

  /// Mắt liếc ngang (đơn vị khung vẽ).
  final double look;
  final bool mouthOpen;

  static const _ink = Color(0xFF1F2937), _arm = Color(0xFFC2410C);
  static final _bodyPath = Path()
    ..moveTo(60, 14)
    ..arcToPoint(const Offset(100, 54), radius: const Radius.circular(40))
    ..cubicTo(100, 82, 72, 108, 63, 124)
    ..quadraticBezierTo(60, 130, 57, 124)
    ..cubicTo(48, 108, 20, 82, 20, 54)
    ..arcToPoint(const Offset(60, 14), radius: const Radius.circular(40))
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 120, size.height / 150);
    final fill = Paint();
    final s = 1 - .15 * shadow;
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(60, 141), width: 36 * s, height: 9 * s),
      fill..color = Colors.black.withValues(alpha: .18 - .06 * shadow),
    );
    canvas.translate(0, bob);
    _drawArm(canvas, const Offset(27, 75), const Offset(30, 76), const Offset(12, 92), const Offset(11, 93), armLeft);
    _drawArm(
      canvas,
      const Offset(93, 75),
      const Offset(90, 76),
      const Offset(108, 92),
      const Offset(109, 93),
      armRight,
    );
    canvas.drawPath(_bodyPath, fill..color = body);
    canvas.drawPath(
      _bodyPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.save();
    canvas.translate(39, 32);
    canvas.rotate(-40 * math.pi / 180);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 14, height: 7), fill..color = const Color(0x59FFFFFF));
    canvas.restore();
    canvas.drawCircle(const Offset(60, 56), 27, fill..color = Colors.white);

    // Mắt và đốm sáng trong mắt: chớp bằng cách co theo chiều dọc quanh tâm mắt
    canvas.save();
    canvas.translate(look, 53);
    canvas.scale(1, blink);
    canvas.translate(0, -53);
    fill.color = _ink;
    canvas.drawOval(Rect.fromCenter(center: const Offset(50, 53), width: 8.4, height: 11.2), fill);
    canvas.drawOval(Rect.fromCenter(center: const Offset(70, 53), width: 8.4, height: 11.2), fill);
    fill.color = Colors.white;
    canvas.drawCircle(const Offset(51.6, 50.8), 1.6, fill);
    canvas.drawCircle(const Offset(71.6, 50.8), 1.6, fill);
    canvas.restore();

    fill.color = const Color(0x8CFB7185);
    canvas.drawOval(Rect.fromCenter(center: const Offset(41.5, 63), width: 9, height: 5.6), fill);
    canvas.drawOval(Rect.fromCenter(center: const Offset(78.5, 63), width: 9, height: 5.6), fill);
    if (mouthOpen) {
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(60, 66), width: 8, height: 6.8),
        fill..color = const Color(0xFF9F1239),
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(53.5, 63.5)
          ..quadraticBezierTo(60, 70, 66.5, 63.5),
        Paint()
          ..color = _ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  static void _drawArm(Canvas canvas, Offset shoulder, Offset from, Offset to, Offset hand, double angle) {
    canvas.save();
    canvas.translate(shoulder.dx, shoulder.dy);
    canvas.rotate(angle);
    canvas.translate(-shoulder.dx, -shoulder.dy);
    canvas.drawLine(
      from,
      to,
      Paint()
        ..color = _arm
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(hand, 5.5, Paint()..color = Colors.white);
    canvas.drawCircle(
      hand,
      5.5,
      Paint()
        ..color = _arm
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MascotPainter o) =>
      o.body != body ||
      o.bob != bob ||
      o.shadow != shadow ||
      o.blink != blink ||
      o.armLeft != armLeft ||
      o.armRight != armRight ||
      o.look != look ||
      o.mouthOpen != mouthOpen;
}
