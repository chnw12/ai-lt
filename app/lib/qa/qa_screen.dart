// 궁금한 것 물어보기 (5주차 일반 법률 질문 채팅). 서버 /ask.
// 내 사건 상담이 아니라 "배상명령이 뭐예요?" 같은 일반 절차·용어 질문용.
// 챗봇 UX 원칙: 처음에 할 수 있는 것/없는 것을 알려 주고, 예시 질문 버튼을 주고,
// 실패하면 무엇을 하면 되는지 함께 말한다. 보내기 전에 이름·번호는 가린다.
// 이 파일을 빼려면: 이 파일과 홈의 "궁금한 것만 물어보기" 버튼만 지우면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../counsel/review_box.dart';
import '../counsel/redactor.dart';
import '../data/models.dart';
import '../guide/guide_api.dart';
import '../ui/pixel.dart';

class QaScreen extends StatefulWidget {
  const QaScreen({super.key, this.api, this.stage, this.seedAnswer});
  final GuideApi? api;
  final CaseStage? stage; // 내 사건 단계를 알면 그 단계에 맞춰 답한다
  final String? seedAnswer; // 상담 답변에서 이어 올 때: 앞 답변을 첫 말풍선으로 두고 기억한다

  @override
  State<QaScreen> createState() => _QaScreenState();
}

class _Turn {
  _Turn.me(this.text)
      : fromMe = true,
        ans = null,
        error = false;
  _Turn.bot(QaAnswer a)
      : fromMe = false,
        text = a.answer,
        ans = a,
        error = false;
  _Turn.err(this.text)
      : fromMe = false,
        ans = null,
        error = true;
  final bool fromMe;
  final String text;
  final QaAnswer? ans;
  final bool error;
}

const starterQuestions = [
  '고소는 어디에 해요?',
  '돈을 보낸 직후엔 뭘 해야 해요?',
  '불송치가 무슨 뜻이에요?',
  '배상명령이 뭐예요?',
];

class _QaScreenState extends State<QaScreen> {
  late final GuideApi _api = widget.api ?? GuideApi();
  final _redactor = Redactor();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  bool _busy = false;
  String? _lastQuestion;

  @override
  void initState() {
    super.initState();
    final seed = widget.seedAnswer;
    if (seed != null && seed.trim().isNotEmpty) {
      _turns.add(_Turn.bot(QaAnswer(_redactor.redact(seed).text, [], ['다음에 뭘 해야 해요?', '기한이 언제까지예요?'], 'my_case', '')));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String raw) async {
    final q = raw.trim();
    if (q.isEmpty || _busy) return;
    _input.clear();
    final masked = _redactor.redact(q);
    final history = <(String, String)>[
      for (final t in _turns.where((t) => !t.error).toList().reversed.take(8).toList().reversed)
        (t.fromMe ? 'user' : 'assistant', t.text),
    ];
    setState(() {
      _turns.add(_Turn.me(masked.text));
      _busy = true;
      _lastQuestion = masked.text;
    });
    _toEnd();
    try {
      final a = await _api.ask(masked.text, history, stage: widget.stage?.name);
      if (mounted) setState(() => _turns.add(_Turn.bot(a)));
    } on CounselApiException catch (e) {
      if (mounted) setState(() => _turns.add(_Turn.err(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
      _toEnd();
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  @override
  Widget build(BuildContext context) {
    final last = _turns.isEmpty ? null : _turns.last;
    final chips = _busy
        ? const <String>[]
        : (last == null
            ? starterQuestions
            : (last.ans?.suggestions ?? (last.error ? const <String>[] : const <String>[])));
    return Scaffold(
      backgroundColor: Px.paper,
      appBar: AppBar(
          title: Text(widget.stage == null ? '궁금한 것 물어보기' : '이어서 물어보기 · ${widget.stage!.label}')),
      body: Column(children: [
        Expanded(
          child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              children: [
                _intro(),
                for (final t in _turns) _bubble(t),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Row(children: [
                      PixelDots(size: 16),
                      SizedBox(width: 8),
                      Text('조문을 찾아보고 답을 쓰는 중이에요', style: TextStyle(fontSize: 13, color: Px.sub)),
                    ]),
                  ),
              ]),
        ),
        _bottom(chips, last),
      ]),
    );
  }

  Widget _intro() => Container(
        padding: const EdgeInsets.all(12),
        decoration: pxBox(shadow: 3),
        child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('사기 피해 절차에 대해 물어보세요', style: TextStyle(fontFamily: Px.title, fontSize: 20)),
          SizedBox(height: 6),
          Text(
              '· 할 수 있어요: 절차·용어 설명, 어디에 무엇을 내는지\n'
              '· 못 해요: 내 사건이 어떻게 될지 판단 (그건 "상담 시작하기"로)\n'
              '· 이름·전화번호·계좌는 ■■■ 로 가린 뒤 보내요',
              style: TextStyle(fontSize: 13, height: 1.7, color: Px.sub)),
        ]),
      );

  Widget _bubble(_Turn t) {
    if (t.fromMe) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 300),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration:
                BoxDecoration(color: Px.blueSoft, border: Border.all(color: Px.ink, width: 2)),
            child: Text(t.text, style: const TextStyle(fontSize: 14, height: 1.5)),
          ),
        ),
      );
    }
    final a = t.ans;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(t.text, style: TextStyle(fontSize: 15, height: 1.6, color: t.error ? Px.red : Px.ink)),
        if (t.error && _lastQuestion != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: () {
                  final q = _lastQuestion!;
                  setState(() {
                    _turns.removeLast();
                    _turns.removeLast();
                  });
                  _send(q);
                },
                child: const Text('같은 질문 다시 보내기')),
          ),
        if (a != null && a.citations.isNotEmpty) ...[
          const SizedBox(height: 4),
          const Text('근거 (법제처에서 조회한 조문)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Px.sub)),
          for (final c in a.citations)
            Text('· ${c.title}: "${c.quote}"',
                style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
        ],
        if (a?.review != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: ReviewBox(a!.review!)),
        if (a != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(a.disclaimer, style: const TextStyle(fontSize: 11, color: Px.faint)),
          ),
      ]),
    );
  }

  Widget _bottom(List<String> chips, _Turn? last) => SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
              color: Colors.white, border: Border(top: BorderSide(color: Px.ink, width: 3))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (chips.isNotEmpty) ...[
                  if (last != null)
                    const Text('이어서 물어보기', style: TextStyle(fontSize: 11, color: Px.sub)),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final c in chips)
                      ActionChip(
                        label: Text(c, style: const TextStyle(fontSize: 13)),
                        onPressed: () => _send(c),
                        shape:
                            const RoundedRectangleBorder(side: BorderSide(color: Px.ink, width: 2)),
                        backgroundColor: Colors.white,
                      ),
                  ]),
                  const SizedBox(height: 8),
                ],
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 1000,
                      enabled: !_busy,
                      onSubmitted: _send,
                      decoration: const InputDecoration(
                        hintText: '예: 항고는 어디에 내요?',
                        counterText: '',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.zero,
                            borderSide: BorderSide(color: Px.ink, width: 3)),
                        focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.zero,
                            borderSide: BorderSide(color: Px.blue, width: 3)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 46,
                    child: TextButton(
                      onPressed: _busy ? null : () => _send(_input.text),
                      style: TextButton.styleFrom(
                          backgroundColor: Px.ink,
                          foregroundColor: Colors.white,
                          shape: const RoundedRectangleBorder(),
                          padding: const EdgeInsets.symmetric(horizontal: 14)),
                      child: const Text('묻기', style: TextStyle(fontFamily: Px.title, fontSize: 18)),
                    ),
                  ),
                ]),
              ]),
        ),
      );
}
