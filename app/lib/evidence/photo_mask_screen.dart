// 사진 가리기 화면 (12/11). 모서리 둥근 상자를 끌어 옮기고, 오른쪽 아래 손잡이로 키우고 줄여서
// 이름·계좌번호·얼굴 같은 곳을 직접 가린다. 완료하면 "가린 사진"(PNG)을 돌려준다. 가린 곳은 완전히 까맣게 칠해진다.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../ui/pixel.dart';

/// 상자 위치·크기. 사진 전체를 1.0 으로 본 비율이라 화면 크기와 상관없다.
class MaskBox {
  MaskBox(this.left, this.top, this.width, this.height);
  double left, top, width, height;
  static const minSize = 0.05;

  void move(double dx, double dy) {
    left = (left + dx).clamp(0.0, 1.0 - width);
    top = (top + dy).clamp(0.0, 1.0 - height);
  }

  void resize(double dw, double dh) {
    width = (width + dw).clamp(minSize, 1.0 - left);
    height = (height + dh).clamp(minSize, 1.0 - top);
  }
}

/// 사진 위에 상자를 까맣게 칠해 새 PNG 로 만든다.
Future<Uint8List> renderMasked(ui.Image src, List<MaskBox> boxes) async {
  final w = src.width.toDouble(), h = src.height.toDouble();
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawImage(src, Offset.zero, Paint());
  final paint = Paint()..color = const Color(0xFF000000);
  final radius = Radius.circular(w * 0.012);
  for (final b in boxes) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(b.left * w, b.top * h, b.width * w, b.height * h), radius),
        paint);
  }
  final img = await rec.endRecording().toImage(src.width, src.height);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class PhotoMaskScreen extends StatefulWidget {
  const PhotoMaskScreen({super.key, required this.bytes});
  final Uint8List bytes;

  @override
  State<PhotoMaskScreen> createState() => _PhotoMaskScreenState();
}

class _PhotoMaskScreenState extends State<PhotoMaskScreen> {
  ui.Image? _img;
  String? _error;
  bool _busy = false;
  final List<MaskBox> _boxes = [];

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final f = await codec.getNextFrame();
      if (mounted) setState(() => _img = f.image);
    } catch (_) {
      if (mounted) setState(() => _error = '이 사진을 열 수 없어요. 다른 사진을 골라 주세요.');
    }
  }

  void _addBox() => setState(() => _boxes.add(MaskBox(0.1, 0.1 + 0.05 * (_boxes.length % 5), 0.4, 0.1)));

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      final out = await renderMasked(_img!, _boxes);
      if (mounted) Navigator.of(context).pop(out);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('사진을 처리하지 못했어요. 다시 해 주세요.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = _img;
    return Scaffold(
      backgroundColor: Px.paper,
      appBar: AppBar(title: const Text('사진에서 가릴 곳 정하기')),
      body: SafeArea(
        child: Column(children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: Px.sand,
            child: const Text(
                '이름·계좌번호·얼굴처럼 남에게 보이면 안 되는 곳을 상자로 덮어 주세요.\n'
                '상자를 끌면 옮기고, 오른쪽 아래 ■ 를 끌면 크기가 바뀌어요. 덮은 곳은 까맣게 지워져요.',
                style: TextStyle(fontSize: 13, height: 1.5)),
          ),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!))
                : img == null
                    ? const Center(child: PixelDots())
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: AspectRatio(
                            aspectRatio: img.width / img.height,
                            child: LayoutBuilder(builder: (context, c) {
                              final W = c.maxWidth, H = c.maxHeight;
                              return Stack(children: [
                                Positioned.fill(
                                    child: Image.memory(widget.bytes, fit: BoxFit.fill)),
                                for (final b in _boxes) _boxWidget(b, W, H),
                              ]);
                            }),
                          ),
                        ),
                      ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(children: [
              Expanded(
                child: PixelButton(
                  onTap: img == null ? null : _addBox,
                  minHeight: 48,
                  shadow: 0,
                  alignment: Alignment.center,
                  child: const Text('상자 더하기',
                      style: TextStyle(fontFamily: Px.title, fontSize: 17, color: Px.ink)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PixelButton(
                  onTap: (img == null || _busy) ? null : _done,
                  color: Px.blue,
                  minHeight: 48,
                  shadow: 0,
                  alignment: Alignment.center,
                  child: Text(_boxes.isEmpty ? '가릴 곳 없어요' : '가리고 완료',
                      style: const TextStyle(
                          fontFamily: Px.title, fontSize: 17, color: Colors.white)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _boxWidget(MaskBox b, double W, double H) => Positioned(
        key: ObjectKey(b),
        left: b.left * W,
        top: b.top * H,
        width: b.width * W,
        height: b.height * H,
        child: GestureDetector(
          onPanUpdate: (d) => setState(() => b.move(d.delta.dx / W, d.delta.dy / H)),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.8),
                  border: Border.all(color: Px.red, width: 2),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            Positioned(
              right: -6,
              bottom: -6,
              child: GestureDetector(
                onPanUpdate: (d) => setState(() => b.resize(d.delta.dx / W, d.delta.dy / H)),
                child: Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    color: Colors.transparent,
                    child: Container(width: 18, height: 18, color: Px.red)),
              ),
            ),
            Positioned(
              left: -6,
              top: -6,
              child: GestureDetector(
                onTap: () => setState(() => _boxes.remove(b)),
                child: Container(
                    width: 24,
                    height: 24,
                    decoration:
                        const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: const Icon(Icons.close, size: 16)),
              ),
            ),
          ]),
        ),
      );
}
