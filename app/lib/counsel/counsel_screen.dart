import 'dart:async';

import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import '../screens/case_input_screen.dart';
import 'counsel_api.dart';
import 'redactor.dart';

/// 1:1 상담 화면 (목업 V1-Counsel).
/// 보는 방식만 두 가지: 도트 상담실 / 글로만 보기. 바꿔도 입력한 내용은 그대로.
/// 흐름: 시작 선택 → 이야기 → 상담 메모(가린 내용 미리보기) → 확인 중 → 답변 카드
class CounselScreen extends StatefulWidget {
  const CounselScreen({
    super.key,
    this.api,
    this.repo,
    this.caseId,
    this.startTextOnly = false,
  });

  final CounselApi? api;
  final CaseRepository? repo; // 있으면 "내 사건 기록"을 같이 보냄
  final int? caseId;
  final bool startTextOnly;

  @override
  State<CounselScreen> createState() => _CounselScreenState();
}

enum _Step { start, pickStage, story, confirm, working, answer }

class _Msg {
  _Msg(this.fromMe, this.text);
  final bool fromMe;
  final String text;
}

const _agents = ['접수 정리', '증거·타임라인', '법령·판례 조회', '대응안 작성', '인용 확인'];

class _CounselScreenState extends State<CounselScreen> {
  late final CounselApi _api = widget.api ?? CounselApi();
  final _redactor = Redactor();
  final _input = TextEditingController();
  final _scroll = ScrollController();

  late bool _textOnly = widget.startTextOnly;
  _Step _step = _Step.start;
  CaseStage _stage = CaseStage.beforeReport;
  bool _notice = false;
  final List<_Msg> _log = [];
  String _pending = ''; // 확인 맡길 원문 (기기 안에만)
  RedactResult? _preview;
  CounselAnswer? _answer;
  String? _error;
  int _done = 0; // 확인 중 화면에서 끝난 AI 수 (보여주기용)
  Timer? _timer;
  bool _showHow = false;

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _counselorLine => switch (_step) {
        _Step.start => '안녕하세요. 오늘 상담을 맡은 상담사예요.\n'
            '법률 자문이 아니라, 지금 할 수 있는 절차를 같이 정리해 드려요.\n지금 어떤 상황이세요?',
        _Step.pickStage => '중간부터 오셔도 괜찮아요. 거기서부터 이어서 도와드릴게요.\n지금 어디까지 와 있나요?',
        _Step.story => _notice
            ? '통지서가 왔군요. 적힌 문구를 그대로 적어 주세요.'
            : (_answer == null
                ? '많이 놀라셨죠. 천천히 해도 괜찮아요.\n어떤 일이 있었는지 편하게 적어 주세요.'
                : '더 궁금한 게 있으면 적어 주세요.'),
        _Step.confirm => '제가 이렇게 이해했어요. 맞는지 봐 주세요.\n맞으면 뒤에서 함께 일하는 팀에 확인을 맡길게요.',
        _Step.working => '잠깐만요. 팀에 확인을 맡겼어요.\n정리되면 바로 말씀드릴게요.',
        _Step.answer => '정리됐어요. 지금 할 일부터 말씀드릴게요.',
      };

  void _say(String text) {
    setState(() => _log.add(_Msg(true, text)));
    _scrollToEnd();
  }

  /// 새 카드(상담 메모, 확인 중, 답변)가 생기면 화면 아래로 내려서 버튼이 보이게 한다.
  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  void _submitText() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    _input.clear();
    _say(t);
    _pending = _pending.isEmpty ? t : '$_pending\n$t';
    setState(() {
      _preview = _redactor.redact(_pending);
      _step = _Step.confirm;
    });
    _scrollToEnd();
  }

  Future<CounselRequest> _buildRequest(String message) async {
    String summary = '';
    List<TimelineEvent> timeline = const [];
    List<EvidenceItem> evidence = const [];
    if (widget.repo != null && widget.caseId != null) {
      final b = await widget.repo!.load(widget.caseId!);
      if (b != null) {
        summary = _redactor.redact(b.record.summary).text;
        timeline = [
          for (final t in b.timeline)
            TimelineEvent(
                date: t.date,
                content: _redactor.redact(t.content).text,
                planned: t.planned)
        ];
        evidence = [
          for (final e in b.evidence)
            EvidenceItem(label: _redactor.redact(e.label).text, have: e.have)
        ];
      }
    }
    final history = <(String, String)>[
      for (final m in _log.skip(_log.length > 6 ? _log.length - 6 : 0))
        (m.fromMe ? 'user' : 'counselor', _redactor.redact(m.text).text),
    ];
    return CounselRequest(
      stage: _stage,
      message: message,
      notice: _notice,
      caseSummary: summary,
      timeline: timeline,
      evidence: evidence,
      history: history,
    );
  }

  Future<void> _sendForCheck() async {
    final masked = _preview!.text;
    setState(() {
      _step = _Step.working;
      _done = 0;
      _error = null;
      _showHow = false;
    });
    _scrollToEnd();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (t) {
      if (_done < _agents.length - 1) setState(() => _done++);
    });
    try {
      final ans = await _api.ask(await _buildRequest(masked));
      if (!mounted) return;
      setState(() {
        _answer = ans;
        _done = _agents.length;
        _step = _Step.answer;
        _pending = '';
        _notice = false;
      });
      _scrollToEnd();
    } on CounselApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _step = _Step.confirm;
      });
    } finally {
      _timer?.cancel();
    }
  }

  void _restart() => setState(() {
        _step = _Step.start;
        _log.clear();
        _pending = '';
        _answer = null;
        _notice = false;
        _error = null;
      });

  // ───────── 화면 ─────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F1E8),
      appBar: AppBar(
        title: const Text('1:1 상담'),
        actions: [
          TextButton(
            onPressed: () => setState(() => _textOnly = !_textOnly),
            child: Text(_textOnly ? '도트로 보기' : '글로만 보기'),
          ),
          IconButton(
              tooltip: '처음부터', onPressed: _restart, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(children: [
        if (!_textOnly) _DotRoom(working: _step == _Step.working),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(12),
            children: [
              ..._log.map((m) => _Bubble(m.text, fromMe: m.fromMe)),
              _DialogBox(name: '상담사', text: _counselorLine),
              if (_step == _Step.confirm) _memoCard(),
              if (_step == _Step.working) _workingCard(),
              if (_step == _Step.answer && _answer != null) _answerCard(_answer!),
            ],
          ),
        ),
        _bottomBar(),
      ]),
    );
  }

  Widget _bottomBar() {
    final choices = <Widget>[];
    switch (_step) {
      case _Step.start:
        choices.addAll([
          _choice('방금 피해를 알았어요', primary: true, onTap: () {
            _say('방금 피해를 알았어요');
            setState(() {
              _stage = CaseStage.beforeReport;
              _step = _Step.story;
            });
          }),
          _choice('이미 신고·재판이 진행 중이에요', onTap: () {
            _say('이미 신고·재판이 진행 중이에요');
            setState(() => _step = _Step.pickStage);
          }),
        ]);
      case _Step.pickStage:
        for (final s in CaseStage.values.skip(1)) {
          choices.add(_choice(s.label, onTap: () {
            _say(s.label);
            setState(() {
              _stage = s;
              _step = _Step.story;
            });
          }));
        }
      case _Step.answer:
        choices.add(_choice('통지서를 받았어요', onTap: () {
          _say('통지서를 받았어요');
          setState(() {
            _notice = true;
            _step = _Step.story;
          });
        }));
      default:
        break;
    }
    final showInput = _step == _Step.story || _step == _Step.answer;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Colors.black87, width: 2)),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (choices.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: choices),
          if (showInput) ...[
            if (choices.isNotEmpty) const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  onTap: () {
                    if (_step == _Step.answer) setState(() => _step = _Step.story);
                  },
                  decoration: const InputDecoration(
                    hintText: '상담사에게 말하기',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _submitText, child: const Text('말하기')),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _choice(String label, {required VoidCallback onTap, bool primary = false}) =>
      primary
          ? FilledButton(onPressed: onTap, child: Text(label))
          : OutlinedButton(onPressed: onTap, child: Text(label));

  Widget _memoCard() {
    final p = _preview!;
    return _Panel(
      title: '상담 메모 (확인 맡기기 전)',
      children: [
        _row('지금 위치', _stage.label + (_notice ? ' · 통지서 받음' : '')),
        _row('말씀하신 내용', p.text),
        const SizedBox(height: 8),
        Text(
          p.count > 0
              ? '이름·연락처·계좌 등 ${p.count}곳을 ■■■ 로 가린 채로 넘겨요. 원본은 이 기기에만 남아요.'
              : '이름·연락처·계좌는 ■■■ 로 가린 채로 넘겨요. 원본은 이 기기에만 남아요.',
          style: const TextStyle(fontSize: 13, color: Colors.black54),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: Colors.red)),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _sendForCheck,
              child: Text(_error == null ? '맞아요, 확인 맡기기' : '다시 맡기기'),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: () => setState(() {
              _input.text = _pending;
              _pending = '';
              _step = _Step.story;
            }),
            child: const Text('고칠게요'),
          ),
        ]),
      ],
    );
  }

  Widget _workingCard() => _Panel(
        title: '상담사 뒤에서 확인하는 중',
        children: [
          for (var i = 0; i < _agents.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(child: Text(_agents[i])),
                Text(
                  i < _done ? '완료' : (i == _done ? '확인 중' : '대기'),
                  style: TextStyle(
                    color: i < _done
                        ? Colors.green[700]
                        : (i == _done ? Colors.blue[700] : Colors.black45),
                  ),
                ),
              ]),
            ),
        ],
      );

  Widget _answerCard(CounselAnswer a) => _Panel(
        title: null,
        children: [
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 4, children: [
            const Text('지금 위치 ', style: TextStyle(color: Colors.black54)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                  color: const Color(0xFF1F2233),
                  borderRadius: BorderRadius.circular(4)),
              child: Text(a.stageLabel, style: const TextStyle(color: Colors.white)),
            ),
          ]),
          const SizedBox(height: 10),
          Text(a.reply),
          const SizedBox(height: 12),
          const Text('지금 할 일', style: TextStyle(fontWeight: FontWeight.bold)),
          for (var i = 0; i < a.todo.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${i + 1}. ${a.todo[i]}'),
            ),
          const SizedBox(height: 12),
          for (final d in a.deadlines)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(border: Border.all(color: Colors.red, width: 2)),
              child: Text('${d.name}: ${d.value}',
                  style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            ),
          if (a.deadlines.isEmpty)
            const Text('기한: 법령에서 확인된 기한이 없어 표시하지 않아요. 통지서에 적힌 기한을 먼저 확인해 주세요.',
                style: TextStyle(fontSize: 13, color: Colors.black54)),
          if (a.citations.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('근거 (법제처에서 조회한 조문)',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final c in a.citations)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('· ${c.title}: "${c.quote}"',
                    style: const TextStyle(fontSize: 13)),
              ),
          ],
          if (a.questions.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final q in a.questions) Text('상담사 질문: $q'),
          ],
          const SizedBox(height: 8),
          InkWell(
            onTap: () => setState(() => _showHow = !_showHow),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('이 답은 어떻게 나왔나요? ${_showHow ? '▲' : '▼'}',
                  style: const TextStyle(color: Color(0xFF2F4F9E))),
            ),
          ),
          if (_showHow)
            for (final s in a.howMade)
              Text('· ${s.name}: ${s.did}${s.status == 'failed' ? ' (실패)' : ''}',
                  style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          if (a.docHint != null)
            OutlinedButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('서류 초안 만들기는 다음 단계에서 붙여요.'))),
              child: Text('서류 초안 만들기 · ${a.docHint}'),
            ),
          if (widget.repo != null)
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      CaseInputScreen(repo: widget.repo!, caseId: widget.caseId))),
              child: const Text('내 사건 기록 (증거 목록·타임라인) ›'),
            ),
          const Divider(),
          Text(a.disclaimer, style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ],
      );

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 90, child: Text(k, style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(v)),
        ]),
      );
}

/// 도트 상담실 자리. 캐릭터 그림이 나오면 이 위젯 안만 바꾸면 된다.
class _DotRoom extends StatelessWidget {
  const _DotRoom({required this.working});
  final bool working;

  @override
  Widget build(BuildContext context) => Container(
        height: 180,
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Color(0xFFBFD9F2),
          border: Border(bottom: BorderSide(color: Colors.black87, width: 2)),
        ),
        child: Stack(alignment: Alignment.center, children: [
          Positioned(
            bottom: 0,
            left: 40,
            right: 40,
            child: Container(height: 40, color: const Color(0xFF8B5E3C)), // 책상
          ),
          Positioned(
            bottom: 36,
            child: Column(children: [
              if (working)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  color: Colors.white,
                  child: const Text('…'),
                ),
              const Icon(Icons.person, size: 72), // TODO: 상담사 도트 캐릭터
            ]),
          ),
        ]),
      );
}

class _DialogBox extends StatelessWidget {
  const _DialogBox({required this.name, required this.text});
  final String name;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black87, width: 2),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(text),
        ]),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.text, {required this.fromMe});
  final String text;
  final bool fromMe;

  @override
  Widget build(BuildContext context) => Align(
        alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(top: 6, left: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: fromMe ? const Color(0xFF3E6FD8) : Colors.white,
            border: Border.all(color: Colors.black87),
          ),
          child: Text(text, style: TextStyle(color: fromMe ? Colors.white : null)),
        ),
      );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.children});
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black87, width: 2),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (title != null) ...[
            Text(title!, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
          ],
          ...children,
        ]),
      );
}
