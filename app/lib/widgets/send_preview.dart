import 'package:flutter/material.dart';

import '../counsel/redactor.dart';

/// 외부 AI 로 보내기 직전에 "실제로 보낼 글"을 보여 주고 고치게 한다.
/// 보내기를 누르면 한 번 더 가린 글을, 그만두면 null 을 돌려준다.
/// [notice] 는 글을 줄이거나 뺀 것이 있을 때 보내기 전에 알리는 말.
Future<String?> confirmSend(BuildContext context, String masked, {String? notice}) =>
    showDialog<String>(context: context, builder: (_) => _SendPreview(masked, notice));

class _SendPreview extends StatefulWidget {
  const _SendPreview(this.text, this.notice);
  final String text;
  final String? notice;

  @override
  State<_SendPreview> createState() => _SendPreviewState();
}

class _SendPreviewState extends State<_SendPreview> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('AI에 이렇게 보낼게요'),
        scrollable: true,
        content: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('자동 가림은 다 잡지 못해요. 남은 이름·주소는 지우거나 고쳐 주세요.',
              style: TextStyle(fontSize: 13, height: 1.5)),
          if (widget.notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(widget.notice!,
                  key: const Key('send-notice'),
                  style: const TextStyle(fontSize: 13, height: 1.5, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 8),
          TextField(
              key: const Key('send-preview'),
              controller: _text,
              minLines: 2,
              maxLines: 8,
              style: const TextStyle(fontSize: 14, height: 1.5)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('그만두기')),
          TextButton(
              onPressed: () {
                final t = Redactor().redact(_text.text.trim()).text;
                Navigator.pop(context, t.isEmpty ? null : t);
              },
              child: const Text('보내기')),
        ],
      );
}
