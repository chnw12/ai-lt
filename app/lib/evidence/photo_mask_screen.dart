// 사진 가리기 화면 (12/11). 모서리 둥근 상자를 끌어 옮기고, 오른쪽 아래 손잡이로 키우고 줄여서
// 이름·계좌번호·얼굴 같은 곳을 직접 가린다. 완료하면 "가린 사진"(PNG)을 돌려준다. 가린 곳은 완전히 까맣게 칠해진다.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/app_buttons.dart';

/// 상자 위치·크기. 사진 전체를 1.0 으로 본 비율이라 화면 크기와 상관없다.
class MaskBox {
  MaskBox(this.left, this.top, this.width, this.height);
  double left, top, width, height;
  static const minSize = 0.05;

  void move(double dx, double dy) {
    left = (left + dx).clamp(0.0, 1.0 - width);
    top = (top + dy).clamp(0.0, 1.0 - height);
  }

  MaskBox copy() => MaskBox(left, top, width, height);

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
  const PhotoMaskScreen({super.key, required this.bytes, this.keepBoxes});
  final Uint8List bytes;

  /// 주면 이 목록의 상자로 시작하고, 완료할 때 지금 상자를 여기에 되돌려 적는다 ("다시 가리기"에서 상자를 잃지 않게)
  final List<MaskBox>? keepBoxes;

  @override
  State<PhotoMaskScreen> createState() => _PhotoMaskScreenState();
}

class _PhotoMaskScreenState extends State<PhotoMaskScreen> {
  ui.Image? _img;
  String? _error;
  bool _busy = false;
  bool _preview = false;
  bool _showHelp = true;
  Uint8List? _previewBytes;
  List<MaskBox> _boxes = [];
  final List<List<MaskBox>> _history = []; // 되돌리기용

  @override
  void initState() {
    super.initState();
    _boxes = [for (final b in widget.keepBoxes ?? const <MaskBox>[]) b.copy()];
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

  /// 바꾸기 직전 모습을 저장 (되돌리기)
  void _snap() {
    _history.add([for (final b in _boxes) b.copy()]);
    if (_history.length > 30) _history.removeAt(0);
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() => _boxes = _history.removeLast());
  }

  void _addBox() => setState(() {
        _snap();
        _boxes.add(MaskBox(0.1, 0.1 + 0.05 * (_boxes.length % 5), 0.4, 0.1));
      });

  Future<void> _togglePreview() async {
    if (_preview) return setState(() => _preview = false);
    setState(() => _busy = true);
    try {
      final out = await renderMasked(_img!, _boxes);
      if (mounted) setState(() { _previewBytes = out; _preview = true; });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('미리보기를 만들지 못했어요.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      final out = await renderMasked(_img!, _boxes);
      widget.keepBoxes
        ?..clear()
        ..addAll(_boxes);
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
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('사진에서 가릴 곳 정하기'),
        actions: [
          IconButton(
              tooltip: '안내 ${_showHelp ? '접기' : '펼치기'}',
              onPressed: () => setState(() => _showHelp = !_showHelp),
              icon: const Icon(Icons.help_outline_rounded)),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (_showHelp)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              color: AppColors.progress,
              child: const Text(
                  '이름·계좌번호·얼굴처럼 남에게 보이면 안 되는 곳을 상자로 덮어 주세요. 상자를 끌면 옮기고, 오른쪽 아래 ■ 를 끌면 크기가 바뀌어요. '
                  '가린 사진은 글자 읽기에만 쓰고, 보관하는 건 원본이에요(폰 안 암호화).',
                  style: TextStyle(fontSize: 13, height: 1.5)),
            ),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!))
                : img == null
                    ? const Center(child: PixelDots())
                    : Padding(
                        padding: const EdgeInsets.all(8),
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: img.width / img.height,
                            child: LayoutBuilder(builder: (context, c) {
                              final W = c.maxWidth, H = c.maxHeight;
                              if (_preview && _previewBytes != null) {
                                return Image.memory(_previewBytes!, fit: BoxFit.fill);
                              }
                              return Stack(children: [
                                Positioned.fill(child: Image.memory(widget.bytes, fit: BoxFit.fill)),
                                for (final b in _boxes) _boxWidget(b, W, H),
                              ]);
                            }),
                          ),
                        ),
                      ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                IconButton(
                    tooltip: '되돌리기',
                    onPressed: (_history.isEmpty || _preview) ? null : _undo,
                    icon: const Icon(Icons.undo_rounded)),
                Expanded(
                  child: SecondaryButton(
                      label: '상자 더하기',
                      icon: Icons.add_box_outlined,
                      onPressed: (img == null || _preview) ? null : _addBox),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SecondaryButton(
                      label: _preview ? '다시 고치기' : '가린 모습 보기',
                      icon: _preview ? Icons.edit_outlined : Icons.visibility_outlined,
                      onPressed: (img == null || _busy) ? null : _togglePreview),
                ),
              ]),
              const SizedBox(height: 8),
              PrimaryButton(
                  label: _boxes.isEmpty ? '가릴 곳 없어요' : '가리고 완료',
                  onPressed: (img == null || _busy) ? null : _done),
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
          onPanStart: (_) => _snap(),
          onPanUpdate: (d) => setState(() => b.move(d.delta.dx / W, d.delta.dy / H)),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.8),
                  border: Border.all(color: AppColors.emergency, width: 2),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            Positioned(
              right: -8,
              bottom: -8,
              child: GestureDetector(
                onPanStart: (_) => _snap(),
                onPanUpdate: (d) => setState(() => b.resize(d.delta.dx / W, d.delta.dy / H)),
                child: Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    color: Colors.transparent,
                    child: Container(width: 18, height: 18, color: AppColors.emergency)),
              ),
            ),
            Positioned(
              left: -8,
              top: -8,
              child: GestureDetector(
                onTap: () => setState(() {
                  _snap();
                  _boxes.remove(b);
                }),
                child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    color: Colors.transparent,
                    child: Container(
                        width: 24,
                        height: 24,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: const Icon(Icons.close, size: 16))),
              ),
            ),
          ]),
        ),
      );
}
