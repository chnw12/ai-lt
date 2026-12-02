// 도트(픽셀) 화면에 쓰는 공통 부품.
// 목업(ai-lt-setup/mockup-src/*.dc.html)의 색·테두리·움직임을 그대로 옮겼다.
//   - 색: 남색 테두리(#1f2233), 흰 패널, 각진 모서리, 딱딱한 그림자
//   - 움직임: CSS steps() 처럼 프레임을 뚝뚝 끊어서 (부드럽게 X)
//   - 화면 전환: 검은 화면이 오른쪽에서 왼쪽으로 7칸에 걸쳐 빠지는 와이프
import 'package:flutter/material.dart';

/// 목업 색 모음
class Px {
  static const ink = Color(0xFF1F2233); // 테두리·글자
  static const sub = Color(0xFF4A4F63); // 보조 글자
  static const faint = Color(0xFF8A90A6); // 대기 중 글자
  static const paper = Color(0xFFF3F1EA); // 글로만 보기 바탕
  static const memo = Color(0xFFFAF8F2); // 상담 메모 카드
  static const sand = Color(0xFFE6E1D6); // 표 머리, 안내 칸
  static const blue = Color(0xFF3E6FD8); // 주 버튼
  static const blueDark = Color(0xFF2F4F9E);
  static const blueSoft = Color(0xFFEEF3FF); // 내 말 칸
  static const red = Color(0xFFB3261E); // 기한·빠진 증거
  static const green = Color(0xFF2E6B3A);
  static const chatLine = Color(0xFFDCE7FF); // 서류 초안: 상담에서 가져온 말
  static const fillIn = Color(0xFFFFE58A); // 서류 초안: 직접 채울 곳
  static const warn = Color(0xFFFFF8E1);

  /// 목업 제목·버튼 글꼴 (assets/fonts/DoHyeon-Regular.ttf)
  static const title = 'DoHyeon';
}

/// 앱 전체 테마. 기존 화면(사건 적기 등)도 도트 느낌이 나도록 모서리를 각지게.
ThemeData pixelTheme() {
  const square = RoundedRectangleBorder(borderRadius: BorderRadius.zero);
  const side = BorderSide(color: Px.ink, width: 2);
  final base = ThemeData(colorSchemeSeed: Px.blue, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: Px.paper,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: Px.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: Border(bottom: side),
      titleTextStyle: TextStyle(fontFamily: Px.title, fontSize: 22, color: Px.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(backgroundColor: Px.blue, shape: square, side: side),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          foregroundColor: Px.ink, backgroundColor: Colors.white, shape: square, side: side),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Px.blue,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(side: side),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.zero),
    ),
    cardTheme: const CardThemeData(shape: RoundedRectangleBorder(side: side)),
    dialogTheme: const DialogThemeData(
        shape: RoundedRectangleBorder(side: BorderSide(color: Px.ink, width: 3))),
    snackBarTheme: const SnackBarThemeData(
        backgroundColor: Px.ink, behavior: SnackBarBehavior.floating, shape: square),
  );
}

/// 흰 바탕 + 남색 테두리 + 오른쪽 아래 딱딱한 그림자 (목업 패널)
BoxDecoration pxBox({
  Color color = Colors.white,
  double border = 3,
  double shadow = 4,
  Color borderColor = Px.ink,
}) =>
    BoxDecoration(
      color: color,
      border: Border.all(color: borderColor, width: border),
      boxShadow: shadow == 0 ? null : [BoxShadow(color: Px.ink, offset: Offset(shadow, shadow))],
    );

// ───────── 도트 그림 ─────────

/// 도트 한 덩어리 (x, y, 너비, 높이, 색). 좌표는 칸 단위.
class PixelRect {
  const PixelRect(this.x, this.y, this.w, this.h, this.color);
  final int x, y, w, h;
  final Color color;
}

/// 16×16 같은 작은 도트 그림. 칸을 크게 키워도 흐려지지 않게 직접 칠한다.
class PixelSprite extends StatelessWidget {
  const PixelSprite(this.rects, {super.key, this.grid = 16, required this.size, this.label});
  final List<PixelRect> rects;
  final int grid;
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        image: label != null,
        child: CustomPaint(size: Size.square(size), painter: _SpritePainter(rects, grid)),
      );
}

class _SpritePainter extends CustomPainter {
  _SpritePainter(this.rects, this.grid);
  final List<PixelRect> rects;
  final int grid;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / grid;
    final paint = Paint()..isAntiAlias = false;
    for (final r in rects) {
      paint.color = r.color;
      canvas.drawRect(Rect.fromLTWH(r.x * cell, r.y * cell, r.w * cell, r.h * cell), paint);
    }
  }

  @override
  bool shouldRepaint(_SpritePainter old) => old.rects != rects;
}

/// 목업에 있던 캐릭터 3종 (임시 오리지널 캐릭터. 캐릭터 이미지 받으면 여기만 바꾸면 됨)
class Sprites {
  static const _k = Px.ink;

  /// 홈 안내 캐릭터 (귀 달린 동그란 얼굴, 둠칫둠칫)
  static const guide = <PixelRect>[
    PixelRect(4, 1, 1, 1, _k),
    PixelRect(11, 1, 1, 1, _k),
    PixelRect(4, 2, 8, 1, _k),
    PixelRect(3, 3, 1, 1, _k),
    PixelRect(12, 3, 1, 1, _k),
    PixelRect(2, 4, 1, 8, _k),
    PixelRect(13, 4, 1, 8, _k),
    PixelRect(3, 12, 1, 1, _k),
    PixelRect(12, 12, 1, 1, _k),
    PixelRect(4, 13, 8, 1, _k),
    PixelRect(4, 3, 8, 1, Color(0xFFF6CF98)),
    PixelRect(3, 4, 10, 8, Color(0xFFF6CF98)),
    PixelRect(4, 12, 8, 1, Color(0xFFF6CF98)),
    PixelRect(4, 4, 3, 1, Color(0xFFFFF1D6)),
    PixelRect(5, 6, 1, 2, _k),
    PixelRect(10, 6, 1, 2, _k),
    PixelRect(4, 8, 2, 1, Color(0xFFEC8F7C)),
    PixelRect(10, 8, 2, 1, Color(0xFFEC8F7C)),
    PixelRect(7, 9, 2, 1, _k),
    PixelRect(6, 11, 1, 1, Px.blue),
    PixelRect(7, 11, 2, 1, Px.blueDark),
    PixelRect(9, 11, 1, 1, Px.blue),
    PixelRect(4, 14, 2, 1, _k),
    PixelRect(10, 14, 2, 1, _k),
  ];

  /// 상담사 (안경, 넥타이)
  static const counselor = <PixelRect>[
    PixelRect(4, 1, 8, 1, Color(0xFF3A2D28)),
    PixelRect(3, 2, 10, 2, Color(0xFF3A2D28)),
    PixelRect(3, 4, 1, 3, Color(0xFF3A2D28)),
    PixelRect(12, 4, 1, 3, Color(0xFF3A2D28)),
    PixelRect(4, 4, 8, 5, Color(0xFFF3CFA6)),
    PixelRect(4, 5, 3, 2, _k),
    PixelRect(9, 5, 3, 2, _k),
    PixelRect(5, 5, 1, 1, Color(0xFFE8F0FF)),
    PixelRect(10, 5, 1, 1, Color(0xFFE8F0FF)),
    PixelRect(7, 5, 2, 1, _k),
    PixelRect(4, 7, 1, 1, Color(0xFFEC9F8A)),
    PixelRect(11, 7, 1, 1, Color(0xFFEC9F8A)),
    PixelRect(7, 8, 2, 1, Color(0xFFB5644F)),
    PixelRect(5, 9, 6, 1, Color(0xFFF3CFA6)),
    PixelRect(3, 10, 10, 6, Color(0xFF4D6A8F)),
    PixelRect(7, 10, 2, 4, Colors.white),
    PixelRect(7, 11, 2, 3, Color(0xFFC95B4A)),
    PixelRect(3, 10, 1, 6, _k),
    PixelRect(12, 10, 1, 6, _k),
  ];

  /// 상담 받는 내 캐릭터 뒷모습
  static const meBack = <PixelRect>[
    PixelRect(4, 1, 1, 1, _k),
    PixelRect(11, 1, 1, 1, _k),
    PixelRect(4, 2, 8, 1, _k),
    PixelRect(3, 3, 1, 1, _k),
    PixelRect(12, 3, 1, 1, _k),
    PixelRect(2, 4, 1, 12, _k),
    PixelRect(13, 4, 1, 12, _k),
    PixelRect(4, 3, 8, 1, Color(0xFFE9BD84)),
    PixelRect(3, 4, 10, 12, Color(0xFFE9BD84)),
    PixelRect(6, 5, 4, 1, Color(0xFFD9A96D)),
  ];
}

// ───────── 뚝뚝 끊기는 움직임 ─────────

/// 일정 시간마다 프레임 번호를 0,1,2.. 로 넘겨 주는 위젯 (CSS steps() 대신).
/// [repeat] 가 0 이면 계속, 아니면 그 횟수만큼 돌고 마지막에 0번 프레임으로 멈춘다.
class FrameTicker extends StatefulWidget {
  const FrameTicker({
    super.key,
    required this.frames,
    required this.period,
    required this.builder,
    this.repeat = 0,
    this.pingPong = false,
    this.enabled = true,
  });

  final int frames;
  final Duration period; // 한 바퀴 시간
  final Widget Function(BuildContext context, int frame) builder;
  final int repeat;
  final bool pingPong; // 0→끝→0 으로 왕복 (구름)
  final bool enabled;

  @override
  State<FrameTicker> createState() => _FrameTickerState();
}

class _FrameTickerState extends State<FrameTicker> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.period);

  bool _still = false; // 폰 설정 "애니메이션 줄이기"가 켜져 있으면 멈춘 그림만

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still != _still || (!_c.isAnimating && !still && widget.enabled)) {
      _still = still;
      _start();
    }
  }

  void _start() {
    if (!widget.enabled || _still) {
      _c.stop();
      _c.value = 0;
      return;
    }
    if (widget.repeat == 0) {
      _c.repeat(reverse: widget.pingPong);
    } else {
      _c.value = 0;
      _runTimes(widget.repeat);
    }
  }

  Future<void> _runTimes(int n) async {
    for (var i = 0; i < n && mounted && widget.enabled && !_still; i++) {
      await _c.forward(from: 0).orCancel.catchError((_) {});
    }
    if (mounted) _c.value = 0;
  }

  @override
  void didUpdateWidget(FrameTicker old) {
    super.didUpdateWidget(old);
    if (old.enabled != widget.enabled || old.period != widget.period) {
      _c.duration = widget.period;
      _start();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final f = (_c.value * widget.frames).floor().clamp(0, widget.frames - 1);
          return widget.builder(context, _c.value >= 1 && widget.repeat > 0 ? 0 : f);
        },
      );
}

/// 새 카드가 생길 때 3칸에 걸쳐 뚝뚝 나타나기 (목업 .in)
class PixelPopIn extends StatefulWidget {
  const PixelPopIn({super.key, required this.child});
  final Widget child;

  @override
  State<PixelPopIn> createState() => _PixelPopInState();
}

class _PixelPopInState extends State<PixelPopIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 250));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
    } else if (_c.value == 0 && !_c.isAnimating) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final v = (_c.value * 3).ceil() / 3; // 3칸
          return Opacity(
            opacity: v.clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(0, 6 * (1 - v)), child: child),
          );
        },
      );
}

/// "· · ·" 점이 하나씩 깜빡이는 말풍선 글자 (확인 중)
class PixelDots extends StatelessWidget {
  const PixelDots({super.key, this.size = 22, this.color = Px.ink});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => FrameTicker(
        frames: 6,
        period: const Duration(milliseconds: 1200),
        builder: (context, f) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Opacity(
              // 점마다 0.4초씩 늦게, 반 바퀴는 흐리게 (목업 .dots)
              opacity: ((f - i * 2) % 6) < 3 ? 1 : 0.2,
              child: Text('·',
                  style: TextStyle(fontFamily: Px.title, fontSize: size, color: color, height: 1)),
            ),
        ]),
      );
}

/// 누르면 2px 눌리는 각진 버튼 (목업 .chip / .btn)
class PixelButton extends StatefulWidget {
  const PixelButton({
    super.key,
    required this.onTap,
    required this.child,
    this.color = Colors.white,
    this.minHeight = 46,
    this.shadow = 3,
    this.border = 3,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.alignment = Alignment.centerLeft,
  });

  final VoidCallback? onTap;
  final Widget child;
  final Color color;
  final double minHeight;
  final double shadow;
  final double border;
  final EdgeInsets padding;
  final Alignment alignment;

  @override
  State<PixelButton> createState() => _PixelButtonState();
}

class _PixelButtonState extends State<PixelButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final off = _down ? 2.0 : 0.0;
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: Transform.translate(
          offset: Offset(off, off),
          child: Container(
            constraints: BoxConstraints(minHeight: widget.minHeight),
            alignment: widget.alignment,
            padding: widget.padding,
            decoration: pxBox(
                color: widget.color, border: widget.border, shadow: _down ? 0 : widget.shadow),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

// ───────── 화면 전환: 검은 화면 와이프 ─────────

/// 새 화면을 띄우며 검은 판이 오른쪽→왼쪽으로 7칸에 걸쳐 빠져나간다 (목업 .wipe)
class PixelWipeRoute<T> extends PageRouteBuilder<T> {
  PixelWipeRoute({required WidgetBuilder builder})
      : super(
          transitionDuration: const Duration(milliseconds: 500),
          reverseTransitionDuration: const Duration(milliseconds: 250),
          pageBuilder: (context, _, __) => builder(context),
          transitionsBuilder: (context, anim, _, child) => AnimatedBuilder(
            animation: anim,
            child: child,
            builder: (context, child) {
              if (anim.status == AnimationStatus.reverse) {
                return Opacity(opacity: anim.value, child: child);
              }
              final step = (anim.value * 7).floor() / 7; // 7칸
              return Stack(children: [
                Positioned.fill(child: child!),
                if (step < 1)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: FractionalTranslation(
                        translation: Offset(-step, 0),
                        child: const ColoredBox(color: Colors.black),
                      ),
                    ),
                  ),
              ]);
            },
          ),
        );
}

/// 화면 이동은 모두 이걸로 (도트 와이프)
Future<T?> pxPush<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(context).push<T>(PixelWipeRoute<T>(builder: builder));

/// 남색 바탕에 흰 글자 이름표 (상담사, 지금 위치)
class PixelTag extends StatelessWidget {
  const PixelTag(this.text, {super.key, this.size = 16});
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        color: Px.ink,
        child:
            Text(text, style: TextStyle(fontFamily: Px.title, fontSize: size, color: Colors.white)),
      );
}

/// 점선 테두리 상자 (확인 중 카드)
class DashedBox extends StatelessWidget {
  const DashedBox({super.key, required this.child, this.color = Px.faint, this.fill});
  final Widget child;
  final Color color;
  final Color? fill;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _DashPainter(color, fill),
        child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: child),
      );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color, this.fill);
  final Color color;
  final Color? fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (fill != null) canvas.drawRect(Offset.zero & size, Paint()..color = fill!);
    final p = Paint()
      ..color = color
      ..isAntiAlias = false;
    const dash = 6.0, gap = 4.0, w = 2.0;
    for (double x = 0; x < size.width; x += dash + gap) {
      final l = (x + dash).clamp(0, size.width).toDouble();
      canvas.drawRect(Rect.fromLTRB(x, 0, l, w), p);
      canvas.drawRect(Rect.fromLTRB(x, size.height - w, l, size.height), p);
    }
    for (double y = 0; y < size.height; y += dash + gap) {
      final b = (y + dash).clamp(0, size.height).toDouble();
      canvas.drawRect(Rect.fromLTRB(0, y, w, b), p);
      canvas.drawRect(Rect.fromLTRB(size.width - w, y, size.width, b), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color || old.fill != fill;
}
