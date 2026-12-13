// 도트 배경 장면 2개: 홈(도시 낮 풍경 + 둠칫둠칫 캐릭터), 상담실(책상 너머 상담사).
// 목업 좌표(가로 390 기준)를 그대로 쓰고, 폰 크기에 맞게 통째로 키우거나 줄인다.
import 'package:flutter/material.dart';

import 'pixel.dart';

/// 목업 390px 기준 좌표로 그린 장면을 주어진 칸에 꽉 채운다.
class _DesignCanvas extends StatelessWidget {
  const _DesignCanvas({
    required this.width,
    required this.height,
    required this.children,
    this.alignment = Alignment.center,
  });
  final double width, height;
  final List<Widget> children;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: alignment,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(clipBehavior: Clip.hardEdge, children: children),
          ),
        ),
      );
}

Widget _box(double l, double t, double w, double h, Color c, {double border = 0, Widget? child}) =>
    Positioned(
      left: l,
      top: t,
      width: w,
      height: h,
      child: Container(
        decoration: BoxDecoration(
          color: c,
          border: border == 0 ? null : Border.all(color: Px.ink, width: border),
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );

// ───────── 홈 ─────────

/// 홈 배경: 하늘(3단), 떠가는 구름, 건물 실루엣, 보도블록
class HomeBackdrop extends StatelessWidget {
  const HomeBackdrop({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: _DesignCanvas(
          width: 390,
          height: 844,
          alignment: Alignment.topCenter,
          children: [
            _box(0, 0, 390, 844, const Color(0xFFA3BFEB)),
            _box(0, 0, 390, 135, const Color(0xFF8FB0E6)),
            _box(0, 270, 390, 180, const Color(0xFFBDD1F1)),
            const _Cloud(left: 30, top: 170, w: 64, h: 14, bump: 16, bumpH: 10),
            const _Cloud(left: 250, top: 220, w: 48, h: 12, bump: 12, bumpH: 8),
            _box(0, 300, 70, 150, const Color(0xFF8EA3C9)),
            _box(76, 260, 46, 190, const Color(0xFF7F95BD)),
            _box(270, 280, 54, 170, const Color(0xFF7F95BD)),
            _box(330, 320, 60, 130, const Color(0xFF8EA3C9)),
            // 건물 창문 (작은 도트)
            for (final (x, y) in const [
              (86, 280),
              (102, 280),
              (86, 310),
              (102, 310),
              (86, 340),
              (280, 300),
              (300, 300),
              (280, 330),
              (300, 330)
            ])
              _box(x.toDouble(), y.toDouble(), 8, 10, const Color(0xFFC8D7F0)),
            // 보도블록
            Positioned(
              left: 0,
              right: 0,
              top: 450,
              bottom: 0,
              child: CustomPaint(painter: _StripePainter()),
            ),
          ],
        ),
      );
}

class _StripePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFD4CFC6));
    final p = Paint()..color = const Color(0xFFC6C0B6);
    for (double x = 30; x < size.width; x += 32) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 2, size.height), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 14초 동안 28칸에 걸쳐 오른쪽으로 60px 갔다가 돌아오는 구름
class _Cloud extends StatelessWidget {
  const _Cloud({
    required this.left,
    required this.top,
    required this.w,
    required this.h,
    required this.bump,
    required this.bumpH,
  });
  final double left, top, w, h, bump, bumpH;

  @override
  Widget build(BuildContext context) => Positioned(
        left: left,
        top: top - bumpH,
        child: FrameTicker(
          frames: 28,
          period: const Duration(seconds: 14),
          pingPong: true,
          builder: (context, f) => Transform.translate(
            offset: Offset(60 * f / 27, 0),
            child: SizedBox(
              width: w + bump * 2,
              height: h + bumpH,
              child: Stack(children: [
                Positioned(
                    left: 0,
                    top: bumpH,
                    width: w,
                    height: h,
                    child: const ColoredBox(color: Colors.white)),
                Positioned(
                    left: bump,
                    top: 0,
                    width: w,
                    height: h,
                    child: const ColoredBox(color: Colors.white)),
                if (bump > 12)
                  Positioned(
                      left: bump * 2,
                      top: 0,
                      width: w - bump,
                      height: h,
                      child: const ColoredBox(color: Colors.white)),
              ]),
            ),
          ),
        ),
      );
}

/// 홈 캐릭터: 둠칫둠칫 (가만히 → 위로 늘어남 → 아래로 눌림)
class GuideDancer extends StatelessWidget {
  const GuideDancer({super.key, this.size = 120});
  final double size;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        FrameTicker(
          frames: 3,
          period: const Duration(milliseconds: 600),
          builder: (context, f) {
            final (dy, sx, sy) = switch (f) {
              1 => (-10.0, 0.94, 1.06),
              2 => (0.0, 1.06, 0.94),
              _ => (0.0, 1.0, 1.0),
            };
            return Transform.translate(
              offset: Offset(0, dy),
              child: Transform(
                alignment: Alignment.bottomCenter,
                transform: Matrix4.diagonal3Values(sx, sy, 1),
                child: PixelSprite(Sprites.guide, size: size, label: '안내 캐릭터가 둠칫둠칫 춤추는 모습'),
              ),
            );
          },
        ),
        Transform.translate(
          offset: const Offset(0, -4),
          child: Container(width: size * 0.66, height: 8, color: const Color(0x2E000000)),
        ),
      ]);
}

// ───────── 상담실 ─────────

/// 상담실 장면에서 상담사가 하는 동작
enum CounselorMood { idle, working, answered }

/// 도트 상담실: 벽·창문·책장·화분·"상담실" 간판, 책상 너머 상담사, 앞쪽 내 뒷모습.
/// [nodKey] 가 바뀔 때마다 상담사가 3번 끄덕인다 (내가 말했을 때).
class CounselRoom extends StatelessWidget {
  const CounselRoom({super.key, required this.mood, required this.nodKey});
  final CounselorMood mood;
  final int nodKey;

  static const designW = 390.0, designH = 392.0;

  @override
  Widget build(BuildContext context) {
    final working = mood == CounselorMood.working;
    return Semantics(
      label: working ? '상담사가 메모를 정리하는 모습' : '책상 너머에서 이야기를 듣는 상담사',
      child: ExcludeSemantics(
        child: _DesignCanvas(
          width: designW,
          height: designH,
          alignment: const Alignment(0, 0.2),
          children: [
            // 벽(세로 줄무늬), 걸레받이, 바닥(가로 판자)
            Positioned(
                left: 0,
                top: 0,
                width: designW,
                height: 270,
                child: CustomPaint(painter: _WallPainter())),
            _box(0, 262, designW, 8, const Color(0xFF5C7A5A)),
            Positioned(
                left: 0,
                top: 270,
                width: designW,
                height: 122,
                child: CustomPaint(painter: _FloorPainter())),
            // 창문
            Positioned(
              left: 34,
              top: 84,
              width: 84,
              height: 64,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFB9D2EE),
                  border: Border.all(color: Px.ink, width: 5),
                ),
                child: Container(
                    margin: const EdgeInsets.all(0),
                    decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3))),
              ),
            ),
            _box(73, 84, 5, 74, Px.ink),
            // 책장
            _box(286, 92, 64, 120, const Color(0xFF8A6A4A), border: 3),
            _box(292, 104, 52, 6, Px.ink),
            _box(294, 112, 10, 22, const Color(0xFFC95B4A)),
            _box(306, 114, 10, 20, Px.blue),
            _box(318, 110, 12, 24, const Color(0xFFF2C14E)),
            _box(292, 140, 52, 6, Px.ink),
            _box(296, 148, 14, 24, const Color(0xFF5C7A5A)),
            _box(312, 150, 10, 22, const Color(0xFFC95B4A)),
            // 간판
            _box(152, 76, 86, 26, const Color(0xFF5C7A5A),
                border: 3,
                child: const Text('상담실',
                    style: TextStyle(
                        fontFamily: Px.title, fontSize: 16, color: Colors.white, height: 1))),
            // 화분
            _box(30, 214, 26, 40, const Color(0xFF5C7A5A), border: 3),
            _box(34, 252, 18, 18, const Color(0xFFB07A4F), border: 3),
            // 상담사
            Positioned(
              left: 0,
              right: 0,
              top: 128,
              child: Center(child: _Counselor(nodKey: nodKey)),
            ),
            // 말풍선: 확인 중 "···" / 답변 뒤 "정리됐어요"
            if (working)
              Positioned(
                left: 236,
                top: 110,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  decoration: pxBox(shadow: 0),
                  child: const PixelDots(),
                ),
              ),
            if (mood == CounselorMood.answered)
              Positioned(
                left: 238,
                top: 112,
                child: PixelPopIn(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: pxBox(shadow: 0),
                    child: const Text('정리됐어요',
                        style: TextStyle(fontFamily: Px.title, fontSize: 18, color: Px.ink)),
                  ),
                ),
              ),
            // 책상
            Positioned(
              left: 20,
              right: 20,
              top: 236,
              height: 48,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFA8754C),
                  border: Border.all(color: Px.ink, width: 3),
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Container(height: 6, color: const Color(0xFFC08A5D)),
                ),
              ),
            ),
            _box(40, 284, 10, 60, Px.ink),
            _box(340, 284, 10, 60, Px.ink),
            // 메모지 + 펜 (확인 중이면 펜이 움직임)
            _box(120, 222, 60, 18, Colors.white, border: 2),
            Positioned(
              left: 168,
              top: 210,
              child: FrameTicker(
                frames: 2,
                period: const Duration(milliseconds: 500),
                enabled: working,
                builder: (context, f) => Transform.translate(
                  offset: f == 1 ? const Offset(4, -2) : Offset.zero,
                  child: Transform.rotate(
                    angle: 0.35,
                    child: Container(width: 4, height: 20, color: Px.ink),
                  ),
                ),
              ),
            ),
            // 컵 + 김
            _box(236, 222, 18, 16, Colors.white, border: 2),
            Positioned(
              left: 242,
              top: 208,
              child: FrameTicker(
                frames: 4,
                period: const Duration(seconds: 2),
                builder: (context, f) => Opacity(
                  opacity: 0.8 * (1 - f / 4),
                  child: Transform.translate(
                    offset: Offset(0, -14 * f / 4),
                    child: Container(width: 4, height: 8, color: Colors.white),
                  ),
                ),
              ),
            ),
            // 내 캐릭터 뒷모습
            const Positioned(
              left: 143,
              top: 300,
              child: PixelSprite(Sprites.meBack, size: 104),
            ),
          ],
        ),
      ),
    );
  }
}

/// 상담실 장면 바깥(배너 양옆)을 같은 벽·바닥 색으로 채운다
class CounselRoomFill extends StatelessWidget {
  const CounselRoomFill({super.key, required this.floorTop});
  final double floorTop;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned(left: 0, right: 0, top: 0, height: floorTop, child: CustomPaint(painter: _WallPainter())),
        Positioned(left: 0, right: 0, top: floorTop, bottom: 0, child: CustomPaint(painter: _FloorPainter())),
      ]);
}

class _WallPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final a = Paint()..color = const Color(0xFFE6E1D6);
    final b = Paint()..color = const Color(0xFFDDD7CA);
    for (double x = 0; x < size.width; x += 48) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 24, size.height), a);
      canvas.drawRect(Rect.fromLTWH(x + 24, 0, 24, size.height), b);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _FloorPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFB9A88F));
    final line = Paint()..color = const Color(0xFFAD9C83);
    for (double y = 20; y < size.height; y += 22) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 2), line);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 상담사: 평소엔 숨쉬듯 3px 들썩(1.4초), 내가 말하면 0.35초씩 3번 끄덕
class _Counselor extends StatefulWidget {
  const _Counselor({required this.nodKey});
  final int nodKey;

  @override
  State<_Counselor> createState() => _CounselorState();
}

class _CounselorState extends State<_Counselor> with TickerProviderStateMixin {
  late final AnimationController _idle =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  late final AnimationController _nod =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1050));

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still) {
      _idle.stop();
    } else if (!_idle.isAnimating) {
      _idle.repeat();
    }
  }

  @override
  void didUpdateWidget(_Counselor old) {
    super.didUpdateWidget(old);
    if (old.nodKey != widget.nodKey && !_still) _nod.forward(from: 0);
  }

  @override
  void dispose() {
    _idle.dispose();
    _nod.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_idle, _nod]),
        builder: (context, child) {
          final nodding = _nod.isAnimating;
          if (nodding) {
            final down = (_nod.value * 6).floor() % 2 == 1;
            return Transform.translate(
              offset: Offset(0, down ? 6 : 0),
              child: Transform(
                alignment: Alignment.bottomCenter,
                transform: down ? Matrix4.diagonal3Values(1.04, 0.94, 1) : Matrix4.identity(),
                child: child,
              ),
            );
          }
          final up = _idle.isAnimating && _idle.value >= 0.5;
          return Transform.translate(offset: Offset(0, up ? -3 : 0), child: child);
        },
        child: const PixelSprite(Sprites.counselor, size: 128),
      );
}
