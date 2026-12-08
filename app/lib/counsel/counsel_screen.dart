import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../guide/case_progress.dart';
import '../guide/followup_screen.dart';
import '../guide/fraud_type_picker.dart';
import '../guide/guide_api.dart';
import '../guide/help_agencies.dart';
import '../guide/status_read_screen.dart';
import '../screens/case_input_screen.dart';
import '../screens/case_record_screen.dart';
import '../screens/doc_draft_screen.dart';
import '../summary/summary_screen.dart';
import '../ui/dot_scenes.dart';
import '../ui/open_link.dart';
import '../ui/pixel.dart';
import 'counsel_api.dart';
import 'meaningless.dart';
import 'redactor.dart';
import 'review_box.dart';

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
  bool _barFolded = false; // 답변을 볼 때 아래 입력 영역을 접어 둠
  _Step _step = _Step.start;
  CaseStage _stage = CaseStage.beforeReport;
  bool _notice = false;
  final List<_Msg> _log = [];
  // 내가 보낸 말(_log 번호) → 그 말에 대해 받은 상담 답변. 말풍선을 누르면 그 답변을 다시 보여준다.
  final Map<int, CounselAnswer> _answerFor = {};
  int _answeredUpTo = 0;
  bool _nudge = false; // 뜻 없는 입력이라 상담사가 되물음
  String _pending = ''; // 확인 맡길 원문 (기기 안에만)
  RedactResult? _preview;
  CounselAnswer? _answer;
  String? _error;
  int _done = 0; // 확인 중 화면에서 끝난 AI 수 (보여주기용)
  Timer? _timer;
  bool _showHow = false;
  int _nod = 0; // 내가 말할 때마다 +1 → 상담사가 끄덕임
  final List<String> _typed = []; // 내가 직접 적은 말 (서류 초안 재료, 기기 안에만)
  bool _answeredNotice = false; // 마지막 답변이 통지서 기준이었는지
  String? _fraudType; // 사용자가 고른 사기 유형 (null/'' 이면 서버 AI가 고름)
  final _answerKey = GlobalKey(); // 답변이 오면 답변 맨 위가 보이게 스크롤
  String? _resumeTitle; // 이어하기로 연 사건 이름 (있으면 첫 인사 대신 이어서 묻기)
  // 지금 상담에 붙어 있는 저장 사건. "처음부터"를 누르면 null 로 떼어서 새 이야기에 이전 사건 기록(금액·타임라인)이 섞이지 않게 한다.
  late int? _caseId = widget.caseId;

  @override
  void initState() {
    super.initState();
    _loadResumed();
  }

  /// 이어하기: 저장한 사건의 단계에서 바로 이어간다 (12/3 폰 테스트: 첫 인사부터 다시 나옴)
  Future<void> _loadResumed() async {
    if (widget.repo == null || _caseId == null) return;
    final b = await widget.repo!.load(_caseId!);
    if (b == null || !mounted || _caseId == null || _step != _Step.start) return;
    setState(() {
      _resumeTitle = b.record.title;
      _stage = b.record.stage;
      _step = _Step.story;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 처음 이야기를 청하는 말. 고른 단계에 맞춘다 ("많이 놀라셨죠"는 방금 알게 된 경우에만)
  String get _firstStoryLine => switch (_stage) {
        CaseStage.beforeReport => '많이 놀라셨죠. 천천히 해도 괜찮아요.\n어떤 일이 있었는지 편하게 적어 주세요.',
        CaseStage.police => '경찰 수사 중이시군요.\n어떤 사건이고, 지금까지 무엇을 하셨는지 적어 주세요.',
        CaseStage.prosecution => '검찰 처분 단계까지 오셨군요.\n어떤 사건이고, 어떤 처분이나 연락을 받으셨는지 적어 주세요.',
        CaseStage.trial => '재판까지 오느라 애쓰셨어요.\n어떤 사건이고, 지금까지 무엇을 하셨는지 적어 주세요.',
        CaseStage.afterVerdict => '어떤 판결 결과가 나왔나요?\n받으신 내용을 적어 주세요.',
      };

  String get _counselorLine => switch (_step) {
        _Step.start => '안녕하세요. 오늘 상담을 맡은 상담사예요.\n'
            '법률 자문이 아니라, 지금 할 수 있는 절차를 같이 정리해 드려요.\n지금 어떤 상황이세요?',
        _Step.pickStage => '중간부터 오셔도 괜찮아요. 거기서부터 이어서 도와드릴게요.\n지금 어디까지 와 있나요?',
        _Step.story => _nudge
            ? askMoreLine
            : _notice
            ? '통지서가 왔군요. 적힌 문구를 그대로 적어 주세요.'
            : (_answer != null
                // 답변에서 상담사가 물은 말이 있으면 그 질문을 그대로 보여준다 (이미 대화 기록에 남겼으면 일반 문구)
                ? (_answer!.questions.isNotEmpty && !identical(_keptQuestionsOf, _answer)
                    ? _answer!.questions.join('\n')
                    : '더 궁금한 게 있으면 적어 주세요.')
                : _resumeTitle != null
                    ? '"$_resumeTitle" 사건을 이어서 볼게요. 지금 위치는 "${_stage.label}"이에요.\n'
                        '그 뒤로 생긴 일이나 궁금한 것을 적어 주세요. 저장한 사건 기록도 같이 볼게요.'
                    : _firstStoryLine),
        _Step.confirm => '제가 이렇게 이해했어요. 맞는지 봐 주세요.\n맞으면 뒤에서 함께 일하는 팀에 확인을 맡길게요.',
        _Step.working => '잠깐만요. 팀에 확인을 맡겼어요.\n정리되면 바로 말씀드릴게요.',
        _Step.answer => '정리됐어요. 지금 할 일부터 말씀드릴게요.',
      };

  CounselAnswer? _keptQuestionsOf; // 질문을 대화 기록에 남긴 답변

  void _say(String text) {
    setState(() {
      // 바로 앞 답변에서 상담사가 물은 말은 사용자가 다음 말을 할 때 대화 기록에 상담사 말로 남긴다
      final a = _answer;
      if (a != null && !identical(_keptQuestionsOf, a)) {
        _keptQuestionsOf = a;
        for (final q in a.questions) {
          _log.add(_Msg(false, q));
        }
      }
      _log.add(_Msg(true, text));
      _nod++;
    });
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
    if (isMeaningless(t)) {
      // 사건과 상관없는 말은 AI 에 보내지 않고 상담사가 되묻는다
      _say(t);
      setState(() => _nudge = true);
      _scrollToEnd();
      return;
    }
    _nudge = false;
    _say(t);
    _typed.add(t);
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
    if (widget.repo != null && _caseId != null) {
      final b = await widget.repo!.load(_caseId!);
      if (b != null) {
        summary = _redactor.redact(b.record.summary).text;
        timeline = [
          for (final t in b.timeline)
            TimelineEvent(
                date: t.date, content: _redactor.redact(t.content).text, planned: t.planned)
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
      fraudType: _fraudType,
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
        for (var i = _answeredUpTo; i < _log.length; i++) {
          if (_log[i].fromMe) _answerFor[i] = ans;
        }
        _answeredUpTo = _log.length;
        _answer = ans;
        _barFolded = false; // 새 답변은 펼친 채로
        _answeredNotice = _notice;
        _done = _agents.length;
        _step = _Step.answer;
        _pending = '';
        _notice = false;
      });
      // 상담실 그림 아래 대화창이 작으니, 맨 아래가 아니라 답변 맨 위("지금 위치")부터 보이게
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _answerKey.currentContext;
        if (c != null && c.mounted) {
          Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250));
        }
      });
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
        _resumeTitle = null;
        _caseId = null;
        _step = _Step.start;
        _barFolded = false;
        _log.clear();
        _answerFor.clear();
        _answeredUpTo = 0;
        _typed.clear();
        _pending = '';
        _answer = null;
        _notice = false;
        _error = null;
        _fraudType = null;
      });

  // 폰 뒤로가기·위쪽 '◀ 뒤로': 상담 안에서 한 단계씩 뒤로. 맨 처음 화면에서만 나간다.
  void _goBack() {
    switch (_step) {
      case _Step.start:
        Navigator.of(context).maybePop();
      case _Step.working:
        break; // 확인 맡기는 중에는 그대로
      case _Step.confirm:
        setState(() {
          _input.text = _pending;
          _pending = '';
          _step = _Step.story;
        });
      case _Step.answer:
        setState(() => _step = _Step.story);
      case _Step.story:
        if (_notice) {
          setState(() => _notice = false);
        } else {
          _restart();
        }
      case _Step.pickStage:
        setState(() => _step = _Step.start);
    }
  }

  Future<void> _pickType() async {
    final k = await showFraudTypePicker(context, current: _fraudType);
    if (k == null || !mounted) return;
    setState(() => _fraudType = k); // '' = 상담사가 분류
  }

  // ───────── 화면 ─────────

  static const _example = '중고거래로 35만원 보냈는데 연락이 끊겼어요';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == _Step.start,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
      backgroundColor: _textOnly ? Px.paper : Px.ink,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
          // 도트 상담실 높이: 목업 비율(390:392) 그대로, 단 화면의 42%(키보드 열리면 24%)까지만
          final sceneH = math.min(c.maxWidth * CounselRoom.designH / CounselRoom.designW,
              c.maxHeight * (keyboard ? 0.24 : 0.42));
          return Stack(children: [
            if (!_textOnly)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: sceneH,
                child: CounselRoom(
                  nodKey: _nod,
                  mood: switch (_step) {
                    _Step.working => CounselorMood.working,
                    _Step.answer => CounselorMood.answered,
                    _ => CounselorMood.idle,
                  },
                ),
              ),
            Positioned(left: 10, right: 10, top: 10, child: _topBar()),
            Positioned(
              left: 10,
              right: 10,
              top: _textOnly ? 76 : math.max(sceneH - 12, 72),
              bottom: 12,
              child: _panel(),
            ),
          ]);
        }),
      ),
      ),
    );
  }

  Widget _topBar() => Container(
        padding: const EdgeInsets.only(left: 4, right: 4),
        decoration: pxBox(shadow: 3),
        child: Row(children: [
          TextButton(
            onPressed: _goBack,
            style: TextButton.styleFrom(foregroundColor: Px.ink, minimumSize: const Size(44, 44)),
            child: const Text('◀ 뒤로', style: TextStyle(fontFamily: Px.title, fontSize: 18)),
          ),
          const Spacer(),
          TextButton(
            onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            style: TextButton.styleFrom(
              backgroundColor: Px.ink,
              foregroundColor: Colors.white,
              shape: const RoundedRectangleBorder(),
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            child: const Text('홈', style: TextStyle(fontFamily: Px.title, fontSize: 16)),
          ),
          const Spacer(),
          Semantics(
            toggled: _textOnly,
            child: TextButton(
              onPressed: () => setState(() => _textOnly = !_textOnly),
              style: TextButton.styleFrom(foregroundColor: Px.sub, minimumSize: const Size(44, 44)),
              child: Text(_textOnly ? '도트로 보기' : '글로만 보기',
                  style: const TextStyle(fontFamily: Px.title, fontSize: 16)),
            ),
          ),
        ]),
      );

  Widget _panel() => Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: Container(
            decoration: pxBox(),
            child: Column(children: [
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 22, 16, 10),
                  children: [
                    for (var i = 0; i < _log.length; i++)
                      if (_log[i].fromMe &&
                          _answerFor[i] != null &&
                          // 지금 카드로 보이는 답변만 뺀다 (입력칸을 눌러 카드가 사라지면 다시 볼 수 있게)
                          !(_step == _Step.answer && identical(_answerFor[i], _answer)))
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _showPastAnswer(_answerFor[i]!),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            _Said(_log[i].text, fromMe: true),
                            const Text('눌러서 이 말의 답변 다시 보기',
                                style: TextStyle(fontSize: 11, color: Px.sub)),
                          ]),
                        )
                      else
                        _Said(_log[i].text, fromMe: _log[i].fromMe),
                    PixelPopIn(
                      key: ValueKey('line-$_step-$_notice-${_answer != null}-$_nudge'),
                      child: _Said(_counselorLine, fromMe: false),
                    ),
                    if (_step == _Step.confirm) PixelPopIn(child: _memoCard()),
                    if (_step == _Step.working) PixelPopIn(child: _workingCard()),
                    if (_step == _Step.answer && _answer != null)
                      PixelPopIn(key: _answerKey, child: _answerCard(_answer!)),
                    // 상담사가 묻는 말은 카드 안에 묻히지 않게 대화창에 상담사 말로 따로 보인다
                    if (_step == _Step.answer && _answer != null)
                      for (final q in _answer!.questions) PixelPopIn(child: _Said(q, fromMe: false)),
                  ],
                ),
              ),
              if (_canFold) _foldHandle(),
              if (!(_canFold && _barFolded)) _bottomBar(),
            ]),
          ),
        ),
        const Positioned(left: 12, top: -16, child: PixelTag('상담사')),
      ]);

  // 답변이 나온 뒤에만 아래 영역을 접을 수 있다 (손잡이를 누르거나 아래로 끌기, 위로 끌면 펼침)
  bool get _canFold => _answer != null && (_step == _Step.answer || _step == _Step.story);

  Widget _foldHandle() => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _barFolded = !_barFolded),
        onVerticalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v > 100) setState(() => _barFolded = true);
          if (v < -100) setState(() => _barFolded = false);
        },
        child: Container(
          height: 34,
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Px.ink, width: 3))),
          alignment: Alignment.center,
          child: Text(_barFolded ? '▲ 입력 펼치기' : '▼ 아래로 접기',
              style: const TextStyle(fontFamily: Px.title, fontSize: 14, color: Px.sub)),
        ),
      );

  Widget _bottomBar() {
    final choices = <Widget>[];
    switch (_step) {
      case _Step.start:
        choices.addAll([
          _choice('방금 피해를 알았어요', onTap: () {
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
      case _Step.story:
        // 재판 중·판결 이후면 내 사건 조회 버튼을 맨 앞에 둔다 (조회해 오면 진행 상황이 사건에 저장된다)
        if (_answer == null &&
            !_notice &&
            (_stage == CaseStage.trial || _stage == CaseStage.afterVerdict)) {
          choices.add(_choice('내 사건 조회로 지금 상황 가져오기', primary: true, onTap: _openStatusRead));
        }
        if (_resumeTitle != null && _answer == null && !_notice) {
          choices.add(_choice('단계가 바뀌었어요', small: true, onTap: () {
            _say('단계가 바뀌었어요');
            setState(() => _step = _Step.pickStage);
          }));
        }
        // 처음 이야기할 때 사기 유형을 직접 고를 수 있다 (선택. 안 고르면 상담사가 분류)
        if (_answer == null && !_notice) {
          choices.add(_choice(
              _fraudType == null
                  ? '사기 유형 고르기 (선택)'
                  : '유형: ${_fraudType!.isEmpty ? '상담사가 분류' : fraudTypeLabel(_fraudType)} (바꾸기)',
              small: true,
              onTap: _pickType));
        }
        // 시연용 가상 사건 예시 (입력칸에 넣기만, 보내기는 직접)
        if (_answer == null &&
            !_notice &&
            _pending.isEmpty &&
            _input.text.isEmpty &&
            _stage == CaseStage.beforeReport) {
          choices.add(_choice('예시: $_example (가상)', small: true, onTap: () {
            setState(() => _input.text = '$_example (가상 사건)');
          }));
        }
      case _Step.confirm:
        choices.addAll([
          _choice(_error == null ? '맞아요, 확인 맡기기' : '다시 맡기기', primary: true, onTap: _sendForCheck),
          _choice('고칠게요',
              onTap: () => setState(() {
                    _input.text = _pending;
                    _pending = '';
                    _step = _Step.story;
                  })),
        ]);
      case _Step.answer:
        if (_stage == CaseStage.trial || _stage == CaseStage.afterVerdict) {
          choices.add(_choice('상대가 돈을 안 줄 때 (강제집행 안내)', onTap: _openEnforcement));
        }
        choices.addAll([
          _choice('결과나 통지서를 받았어요', primary: true, onTap: _openFollowup),
          _choice('통지서 문구 그대로 적기', onTap: () {
            _say('통지서를 받았어요');
            setState(() {
              _notice = true;
              _step = _Step.story;
            });
          }),
        ]);
      case _Step.working:
        break;
    }
    final showInput = _step == _Step.story || _step == _Step.answer;
    final grid = choices.length > 2;
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Px.ink, width: 3))),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (choices.isNotEmpty)
              LayoutBuilder(builder: (context, c) {
                final w = grid ? (c.maxWidth - 8) / 2 : c.maxWidth;
                return Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final ch in choices) SizedBox(width: w, child: ch),
                ]);
              }),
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
                    onChanged: (_) {
                      if (_step == _Step.story) setState(() {}); // 예시 버튼 숨기기
                    },
                    style: const TextStyle(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '편하게 적어 주세요',
                      semanticCounterText: '상담사에게 말하기',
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
                    onPressed: _submitText,
                    style: TextButton.styleFrom(
                      backgroundColor: Px.ink,
                      foregroundColor: Colors.white,
                      shape: const RoundedRectangleBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: const Text('말하기', style: TextStyle(fontFamily: Px.title, fontSize: 18)),
                  ),
                ),
              ]),
            ],
          ]),
    );
  }

  Widget _choice(String label,
          {required VoidCallback onTap, bool primary = false, bool small = false}) =>
      PixelButton(
        onTap: onTap,
        color: primary ? Px.blue : Colors.white,
        minHeight: 46,
        child: Text(label,
            style: TextStyle(
                fontFamily: small ? null : Px.title,
                fontSize: small ? 13 : 18,
                color: primary ? Colors.white : Px.ink)),
      );

  Widget _memoCard() {
    final p = _preview!;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Px.memo, border: Border.all(color: Px.ink, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('상담 메모 (확인 맡기기 전)', style: TextStyle(fontFamily: Px.title, fontSize: 18)),
        const SizedBox(height: 6),
        _row('지금 위치', _stage.label + (_notice ? ' · 통지서 받음' : '')),
        _row('말씀하신 내용', p.text),
        if (_fraudType != null) _row('사기 유형', _fraudType!.isEmpty ? '상담사가 분류' : (fraudTypeLabel(_fraudType) ?? '')),
        if (_caseId != null) _row('같이 보낼 것', '내 사건 기록 (가린 상태)'),
        const SizedBox(height: 6),
        Text(
          p.count > 0
              ? '이름·연락처·계좌 등 ${p.count}곳을 ■■■ 로 가린 채로 넘겨요. 원본은 이 기기에만 남아요.'
              : '이름·연락처·계좌는 ■■■ 로 가린 채로 넘겨요. 원본은 이 기기에만 남아요.',
          style: const TextStyle(fontSize: 12, color: Px.sub),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: Px.red, fontSize: 13)),
        ],
      ]),
    );
  }

  Widget _workingCard() => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: DashedBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('상담사 뒤에서 확인하는 중', style: TextStyle(fontSize: 12, color: Px.sub)),
            const SizedBox(height: 6),
            for (var i = 0; i < _agents.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(
                    child: Text(_agents[i],
                        style: TextStyle(fontSize: 13, color: i <= _done ? Px.ink : Px.faint)),
                  ),
                  if (i == _done) ...[
                    const PixelDots(size: 14),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    i < _done ? '완료' : (i == _done ? '확인 중' : '대기'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: i < _done ? Px.green : (i == _done ? Px.blue : Px.faint),
                    ),
                  ),
                ]),
              ),
          ]),
        ),
      );

  DocFacts _factsFromCounsel() => DocFacts(stage: _stage, saidInCounsel: List.of(_typed));

  Future<DocFacts> _facts() async {
    if (widget.repo != null && _caseId != null) {
      final b = await widget.repo!.load(_caseId!);
      if (b != null) {
        return DocFacts(
          stage: _stage,
          amount: b.record.damageAmount,
          timeline: b.timeline,
          evidence: b.evidence,
          summary: b.record.summary,
          saidInCounsel: List.of(_typed),
        );
      }
    }
    return _factsFromCounsel();
  }

  Future<void> _openDocDraft() async {
    final facts = await _facts();
    if (!mounted) return;
    await pxPush(context, (_) => DocDraftScreen(facts: facts, notice: _answeredNotice));
  }

  /// 5주차: 결과별 후속 안내. 돌아오면 다음 단계로 상담을 이어간다.
  Future<void> _openFollowup() async {
    final facts = await _facts();
    if (!mounted) return;
    final r = await pxPush<FollowupResult>(
        context, (_) => FollowupScreen(stage: _stage, facts: facts));
    await _handleFollowupResult(r);
  }

  /// 판결·배상명령 뒤에도 돈을 안 줄 때: 강제집행 절차 안내(조문 근거)를 바로 연다.
  Future<void> _openEnforcement() async {
    final facts = await _facts();
    if (!mounted) return;
    await pxPush<FollowupResult>(
        context, (_) => FollowupScreen(stage: _stage, facts: facts, initial: Outcome.enforcement));
  }

  /// 내 사건 조회를 바로 연다. 읽은 진행 상황은 상담에 이어 사건에 저장된다.
  Future<void> _openStatusRead() async {
    final facts = await _facts();
    if (!mounted) return;
    final r = await pxPush<FollowupResult>(
        context, (_) => StatusReadScreen(stage: _stage, facts: facts));
    await _handleFollowupResult(r);
  }

  Future<void> _handleFollowupResult(FollowupResult? r) async {
    if (r == null || !mounted) return;
    final pg = r.progress;
    _say(pg != null ? '조회해 보니 ${pg.headline}. ${pg.detail.replaceAll('\n', ' ')}' : '${r.outcome.label}을(를) 받았어요');
    if (pg != null) await _applyProgress(r, pg);
    setState(() {
      if (r.nextStage != null) _stage = r.nextStage!;
      _notice = false;
      _step = _Step.story;
    });
  }

  /// 내 사건 조회에서 읽은 재판 진행 상황을 저장된 사건의 단계·타임라인에 반영한다 (저장된 사건이 있을 때만)
  Future<void> _applyProgress(FollowupResult r, CaseProgress pg) async {
    final repo = widget.repo;
    if (repo == null) return;
    final id = _caseId;
    if (id == null) {
      // 저장된 사건 없이 들어온 상담이면 읽은 진행 상황으로 새 사건을 만든다
      final newId = await repo.save(CaseBundle(
        record: CaseRecord(title: '조회한 재판 사건', stage: r.nextStage ?? CaseStage.trial, summary: pg.headline),
        timeline: [for (final e in pg.events) TimelineEvent(date: e.date, content: e.text, planned: e.planned)],
      ));
      if (mounted) setState(() => _caseId = newId);
      return;
    }
    final b = await repo.load(id);
    if (b == null) return;
    final have = {for (final t in b.timeline) '${t.date?.toIso8601String()} ${t.content}'};
    final extra = [
      for (final e in pg.events)
        if (!have.contains('${e.date?.toIso8601String()} ${e.text}'))
          TimelineEvent(date: e.date, content: e.text, planned: e.planned),
    ];
    await repo.save(CaseBundle(
      record: b.record.copyWith(stage: r.nextStage ?? b.record.stage),
      timeline: [...b.timeline, ...extra],
      evidence: b.evidence,
    ));
  }

  /// 5주차: 한 장 요약 + PDF
  Future<void> _openSummary(CounselAnswer a) async {
    final facts = await _facts();
    if (!mounted) return;
    await pxPush(context, (_) => SummaryScreen(answer: a, facts: facts));
  }

  void _openRecord(CounselAnswer a) {
    if (widget.repo == null) return;
    if (_caseId != null) {
      pxPush(
          context,
          (_) => CaseRecordScreen(
                repo: widget.repo!,
                caseId: _caseId!,
                todo: a.todo,
                saidInCounsel: List.of(_typed),
                notice: _answeredNotice,
              ));
    } else {
      pxPush(context, (_) => CaseInputScreen(repo: widget.repo!));
    }
  }

  /// 지난 말풍선을 눌렀을 때: 그 말에 받았던 상담 답변을 아래 창으로 다시 보여준다
  void _showPastAnswer(CounselAnswer a) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Px.paper,
      shape: const RoundedRectangleBorder(),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('이전 답변', style: TextStyle(fontFamily: Px.title, fontSize: 20)),
              // 창은 화면의 setState 로는 다시 그려지지 않아서, 펼치기 토글용 갱신을 따로 넘긴다
              StatefulBuilder(builder: (_, refresh) => _answerCard(a, onToggle: () => refresh(() {}))),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _answerCard(CounselAnswer a, {VoidCallback? onToggle}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Text('지금 위치', style: TextStyle(fontSize: 12, color: Px.sub)),
            const SizedBox(width: 8),
            Flexible(child: PixelTag(a.stageLabel, size: 18)),
          ]),
          if (a.fraudLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('사기 유형: ${a.fraudLabel}',
                  style: const TextStyle(fontSize: 12, color: Px.sub)),
            ),
          const SizedBox(height: 10),
          Text(a.reply, style: const TextStyle(fontSize: 15, height: 1.6)),
          if (a.typeTips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(color: Px.warn, border: Border.all(color: Px.ink, width: 2)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('먼저 챙길 것', style: TextStyle(fontFamily: Px.title, fontSize: 17)),
                if (a.tipsByAi)
                  const Text('AI가 정리한 안내예요. 법령·기관으로 확인한 내용이 아니니 참고만 해 주세요.',
                      style: TextStyle(fontSize: 11, color: Px.red, height: 1.4)),
                for (final t in a.typeTips)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('· $t', style: const TextStyle(fontSize: 13, height: 1.5)),
                  ),
              ]),
            ),
          ],
          if (a.typeHelp.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('이 유형에서 도움받을 곳', style: TextStyle(fontFamily: Px.title, fontSize: 17)),
                for (final h in a.typeHelp)
                  InkWell(
                    onTap: () => openContact(context, h.$1, h.$2),
                    onLongPress: () => copyContact(context, h.$1, h.$2),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: h.$1, style: const TextStyle(fontWeight: FontWeight.bold)),
                              TextSpan(text: '\n${h.$3}', style: const TextStyle(color: Px.sub, fontSize: 12)),
                            ]),
                            style: const TextStyle(fontSize: 13, height: 1.4),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(h.$2, style: const TextStyle(fontSize: 13, color: Px.blue)),
                      ]),
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('누르면 전화나 사이트로 이동하고, 길게 누르면 복사돼요.', style: TextStyle(fontSize: 11, color: Px.faint)),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(border: Border.all(color: Px.ink, width: 2)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('지금 할 일', style: TextStyle(fontFamily: Px.title, fontSize: 18)),
              for (var i = 0; i < a.todo.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: '${i + 1}. ', style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: a.todo[i]),
                    ]),
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 10),
          for (final d in a.deadlines)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(border: Border.all(color: Px.red, width: 2)),
              child: Row(children: [
                Expanded(
                  child: Text(d.name,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.bold, color: Px.red)),
                ),
                const SizedBox(width: 8),
                Text(d.value, style: const TextStyle(fontSize: 13, color: Px.red)),
              ]),
            ),
          if (a.deadlines.isEmpty)
            const Text('기한: 법령에서 확인된 기한이 없어 표시하지 않아요. 통지서에 적힌 기한을 먼저 확인해 주세요.',
                style: TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
          if (a.citations.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Text('근거 (법제처에서 조회한 조문)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Px.sub)),
            for (final c in a.citations)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('· ${c.title}: "${c.quote}"',
                    style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
              ),
          ],
          if (a.review != null) ...[
            const SizedBox(height: 8),
            ReviewBox(a.review!),
          ],
          const SizedBox(height: 10),
          Semantics(
            button: true,
            expanded: _showHow,
            child: InkWell(
              onTap: () {
                setState(() => _showHow = !_showHow);
                onToggle?.call();
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration:
                    BoxDecoration(color: Px.paper, border: Border.all(color: Px.ink, width: 2)),
                child: Text('이 답은 어떻게 나왔나요? ${_showHow ? '▲' : '▼'}',
                    style: const TextStyle(fontSize: 13)),
              ),
            ),
          ),
          if (_showHow)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final s in a.howMade)
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: s.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: ' · ${s.did}${s.status == 'failed' ? ' (실패)' : ''}'),
                    ]),
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
              ]),
            ),
          const SizedBox(height: 10),
          if (a.docHint != null)
            PixelButton(
              onTap: _openDocDraft,
              color: Px.blue,
              minHeight: 52,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('서류 초안 만들기 ›',
                    style: TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
                Text('상담 내용으로 ${a.docHint} 초안을 써 드려요',
                    style: const TextStyle(fontSize: 12, color: Colors.white)),
              ]),
            ),
          if (widget.repo != null) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => _openRecord(a),
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(border: Border.all(color: Px.ink, width: 2)),
                child: Row(children: [
                  Expanded(
                    child: Text(
                        _caseId != null ? '내 사건 기록 (증거 목록·타임라인)' : '내 사건 기록 적기 (증거 목록·타임라인)',
                        style: const TextStyle(fontSize: 13)),
                  ),
                  const Text('›'),
                ]),
              ),
            ),
          ],
          const SizedBox(height: 10),
          PixelButton(
            onTap: () => _openSummary(a),
            minHeight: 44,
            shadow: 0,
            alignment: Alignment.center,
            child: const Text('한 장 요약 보기 (PDF 저장)',
                style: TextStyle(fontFamily: Px.title, fontSize: 17, color: Px.ink)),
          ),
          const SizedBox(height: 10),
          HelpAgencies(stage: _stage, generalOnly: a.typeHelp.isNotEmpty),
          const SizedBox(height: 10),
          Container(
            color: Px.paper,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Text(a.disclaimer,
                style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
          ),
        ]),
      );

  Widget _row(String k, String v) => Container(
        padding: const EdgeInsets.only(bottom: 4, top: 4),
        decoration:
            const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFC9C3B5)))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 90, child: Text(k, style: const TextStyle(fontSize: 13, color: Px.sub))),
          Expanded(
              child: Text(v, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
        ]),
      );
}

/// 대화 한 줄. 상담사 말은 그냥 글, 내 말은 오른쪽 연파랑 칸 (목업 V1-Counsel)
class _Said extends StatelessWidget {
  const _Said(this.text, {required this.fromMe});
  final String text;
  final bool fromMe;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Align(
          alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: fromMe ? null : 1,
            child: Container(
              constraints: fromMe ? const BoxConstraints(maxWidth: 300) : null,
              padding: fromMe
                  ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
                  : EdgeInsets.zero,
              decoration: fromMe
                  ? BoxDecoration(color: Px.blueSoft, border: Border.all(color: Px.ink, width: 2))
                  : null,
              child: Text(text,
                  style: TextStyle(fontSize: fromMe ? 14 : 15, height: 1.6, color: Px.ink)),
            ),
          ),
        ),
      );
}
