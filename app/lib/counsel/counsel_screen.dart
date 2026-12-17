import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/case_repository.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../guide/case_progress.dart';
import '../guide/followup_screen.dart';
import '../guide/fraud_type_picker.dart';
import '../guide/guide_api.dart';
import '../guide/help_agencies.dart';
import '../evidence/evidence_screen.dart';
import '../guide/status_read_screen.dart';
import '../qa/qa_screen.dart';
import '../screens/case_input_screen.dart';
import '../screens/case_record_screen.dart';
import '../screens/doc_draft_screen.dart';
import '../summary/summary_screen.dart';
import '../theme/app_colors.dart';
import '../ui/dot_scenes.dart';
import '../ui/pixel.dart';
import '../case_feature_entry.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/app_buttons.dart';
import '../widgets/fold_card.dart';
import '../widgets/info_widgets.dart';
import '../widgets/pixel_office_banner.dart';
import 'counsel_api.dart';
import 'redactor.dart';
import 'review_box.dart';
import 'verification_box.dart';
import 'waiting_guide.dart';

/// 실패 뒤 '다시 시도'를 누를 수 있을 때까지의 초. 연달아 눌러 AI 한도를 더 쓰지 않게.
/// 과부하(503)는 조금 더, 사용량 한도(429)는 더 길게 기다린다.
int retryWaitSeconds(int? statusCode) => switch (statusCode) { 429 => 60, 503 => 30, _ => 10 };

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
    this.guideApi, // 질문 채팅으로 이어갈 때 쓰는 API (테스트용으로 바꿀 수 있게)
    this.justScammed = false,
  });

  /// 긴급 대응에서 넘어온 경우: 상황을 다시 묻지 않고 바로 이야기 적기부터
  final bool justScammed;

  final CounselApi? api;
  final CaseRepository? repo; // 있으면 "내 사건 기록"을 같이 보냄
  final int? caseId;
  final bool startTextOnly;
  final GuideApi? guideApi;

  @override
  State<CounselScreen> createState() => _CounselScreenState();
}

enum _Step { start, pickStage, story, confirm, working, answer }

class _Msg {
  _Msg(this.fromMe, this.text);
  final bool fromMe;
  final String text;
}

class _CounselScreenState extends State<CounselScreen> {
  late final CounselApi _api = widget.api ?? CounselApi();
  final List<String> _hidden = []; // 사용자가 더 가려 달라고 한 말 (기기 안에만)
  Redactor _redactor = Redactor();
  CounselRequest? _extra; // 이번 글과 같이 보내는 것 (미리보기용)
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
  int _nod = 0; // 내가 말할 때마다 +1 → 상담사가 끄덕임
  CounselAnswer? _ready; // 기본 안내를 읽는 중에 도착한 답. '답변 보기'를 누를 때 보여 준다
  bool _guideTouched = false;
  final _waited = Stopwatch();
  int _retryIn = 0; // 다시 시도까지 남은 초
  Timer? _retryTimer;

  void _startRetryWait(int seconds) {
    _retryTimer?.cancel();
    _retryIn = seconds;
    _retryTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _retryIn <= 1) t.cancel();
      if (mounted) setState(() => _retryIn = _retryIn > 0 ? _retryIn - 1 : 0);
    });
  }
  final List<String> _typed = []; // 내가 직접 적은 말 (서류 초안 재료, 기기 안에만)
  bool _answeredNotice = false; // 마지막 답변이 통지서 기준이었는지
  String _sentText = ''; // 마지막으로 확인을 맡긴 (가린) 글. 유형 바꿔 다시 확인할 때 쓴다
  double _answerOffset = 0; // 답변을 떠날 때의 스크롤 위치
  String? _fraudType; // 사용자가 고른 사기 유형 (null/'' 이면 서버 AI가 고름)
  final _answerKey = GlobalKey(); // 답변이 오면 답변 맨 위가 보이게 스크롤
  String? _resumeTitle; // 이어하기로 연 사건 이름 (있으면 첫 인사 대신 이어서 묻기)
  // 지금 상담에 붙어 있는 저장 사건. "처음부터"를 누르면 null 로 떼어서 새 이야기에 이전 사건 기록(금액·타임라인)이 섞이지 않게 한다.
  late int? _caseId = widget.caseId;

  @override
  void initState() {
    super.initState();
    if (widget.justScammed) {
      _step = _Step.story;
      _log.add(_Msg(true, '방금 피해를 알았어요'));
    }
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
    _retryTimer?.cancel();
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
        _Step.story => _notice
            ? '통지서가 왔군요. 적힌 문구를 그대로 적어 주세요.'
            : (_answer != null
                ? '더 궁금한 게 있으면 적어 주세요.'
                : _resumeTitle != null
                    ? '"$_resumeTitle" 사건을 이어서 볼게요. 지금 위치는 "${_stage.label}"이에요.\n'
                        '그 뒤로 생긴 일이나 궁금한 것을 적어 주세요. 저장한 사건 기록도 같이 볼게요.'
                    : _firstStoryLine),
        _Step.confirm => '제가 이렇게 이해했어요. 맞는지 봐 주세요.\n맞으면 뒤에서 함께 일하는 팀에 확인을 맡길게요.',
        _Step.working => '잠깐만요. 팀에 확인을 맡겼어요.\n정리되면 바로 말씀드릴게요.',
        _Step.answer => '정리됐어요. 지금 할 일부터 말씀드릴게요.',
      };

  void _say(String text) {
    setState(() {
      _log.add(_Msg(true, text));
      _nod++;
    });
    _scrollToEnd();
  }

  /// 새 카드(상담 메모, 확인 중, 답변)가 생기면 화면 아래로 내려서 버튼이 보이게 한다.
  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll
            .animateTo(_scroll.position.maxScrollExtent,
                duration: const Duration(milliseconds: 250), curve: Curves.easeOut)
            .then((_) {
          // 긴 목록은 끝 위치가 어림값이라 지나칠 수 있다 (빈 화면이 되지 않게 끝으로 맞춘다)
          if (mounted && _scroll.hasClients && _scroll.offset > _scroll.position.maxScrollExtent) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    });
  }

  void _submitText() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    _input.clear();
    _say(t);
    _typed.add(t);
    _pending = _pending.isEmpty ? t : '$_pending\n$t';
    setState(() {
      _preview = _redactor.redact(_pending);
      _extra = null;
      _step = _Step.confirm;
    });
    _loadExtra();
    _scrollToEnd();
  }

  Future<void> _loadExtra() async {
    final r = await _buildRequest(_preview!.text);
    if (mounted && _step == _Step.confirm) setState(() => _extra = r);
  }

  /// 자동 가림이 놓친 이름 등을 직접 적으면 이번 상담에서 보내는 모든 글에서 가린다
  Future<void> _hideMore() async {
    final word = await showDialog<String>(context: context, builder: (_) => const _HideWordDialog());
    if (word == null || word.trim().length < 2 || !mounted) return;
    setState(() {
      _hidden.add(word.trim());
      _redactor = Redactor(knownNames: _hidden);
      _preview = _redactor.redact(_pending);
    });
    await _loadExtra();
  }

  String _extraText(CounselRequest r) => [
        if (r.history.isNotEmpty) '앞선 대화: ${r.history.map((h) => h.$2).join(' / ')}',
        if (r.caseSummary.isNotEmpty) '사건 요약: ${r.caseSummary}',
        if (r.timeline.isNotEmpty) '타임라인: ${r.timeline.map((t) => t.content).join(' / ')}',
        if (r.evidence.isNotEmpty) '증거 목록: ${r.evidence.map((e) => e.label).join(', ')}',
      ].join('\n');

  Future<CounselRequest> _buildRequest(String message, {bool? notice, String? fraudType}) async {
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
      notice: notice ?? _notice,
      caseSummary: summary,
      timeline: timeline,
      evidence: evidence,
      history: history,
      fraudType: fraudType ?? _fraudType,
    );
  }

  Future<void> _sendForCheck() async {
    final masked = _preview!.text;
    setState(() {
      _step = _Step.working;
      _error = null;
      _ready = null;
      _guideTouched = false;
    });
    _waited
      ..reset()
      ..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    try {
      final ans = await _api.ask(await _buildRequest(masked));
      if (!mounted) return;
      _sentText = masked;
      // 기본 안내를 만졌거나 한동안 떠 있었으면 읽는 중일 수 있다. 화면을 바꾸지 않고 버튼만 띄운다
      if (_guideTouched || _waited.elapsed > const Duration(seconds: 4)) {
        setState(() => _ready = ans);
      } else {
        _showAnswer(ans);
      }
    } on CounselApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _step = _Step.confirm;
        _startRetryWait(retryWaitSeconds(e.statusCode));
      });
    }
  }

  void _showAnswer(CounselAnswer ans) {
    setState(() {
      _ready = null;
      _answer = ans;
      _answeredNotice = _notice;
      _answerOffset = 0;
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
  }

  void _restart() => setState(() {
        _resumeTitle = null;
        _hidden.clear();
        _redactor = Redactor();
        _caseId = null;
        _step = _Step.start;
        _log.clear();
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
        final r = _ready; // 확인 맡기는 중에는 그대로. 답이 와 있으면 그 답으로
        if (r != null) _showAnswer(r);
      case _Step.confirm:
        setState(() {
          _input.text = _pending;
          _pending = '';
          _step = _Step.story;
        });
      case _Step.answer:
        _confirmLeaveAnswer();
      case _Step.story:
        if (_answer != null) {
          _backToAnswer(); // 받은 답변이 있으면 언제나 그 답변으로
        } else if (widget.justScammed) {
          Navigator.of(context).pop(); // 긴급 대응 화면으로
        } else if (_notice) {
          setState(() => _notice = false);
        } else {
          _restart();
        }
      case _Step.pickStage:
        setState(() => _step = _Step.start);
    }
  }

  /// 답변 화면에서 다른 입력으로 넘어가기 전에 스크롤 위치를 기억한다
  void _leaveAnswer() {
    if (_step == _Step.answer && _scroll.hasClients) _answerOffset = _scroll.offset;
  }

  void _backToAnswer() {
    setState(() {
      // 보내지 않고 그만둔 "통지서를 받았어요" 말풍선은 지운다
      if (_notice && _log.isNotEmpty && _log.last.text == '통지서를 받았어요') _log.removeLast();
      _notice = false;
      _pending = '';
      _error = null;
      _input.clear();
      _step = _Step.answer;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_answerOffset.clamp(0, _scroll.position.maxScrollExtent).toDouble());
      }
    });
  }

  Future<void> _confirmLeaveAnswer() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('처음으로 돌아갈까요?'),
        content: const Text('지금 보는 상담 답변은 다시 볼 수 없어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('답변 계속 보기')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('처음으로')),
        ],
      ),
    );
    if (leave == true && mounted) _restart();
  }

  bool _reanalyzing = false; // 유형을 바꿔 다시 분석하는 중 (중복 호출 막기)

  /// 답변을 받은 뒤 사기 유형을 바꿔 같은 이야기를 다시 확인한다.
  /// 다시 맡기기 전에 한 번 더 묻고, 실패하면 지금 답을 그대로 둔다.
  Future<void> _changeTypeAndRetry() async {
    if (_reanalyzing || _sentText.isEmpty || _answer == null) return;
    final k = await showFraudTypePicker(context, current: _fraudType);
    if (k == null || !mounted || k == (_fraudType ?? '')) return;
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('유형을 바꿔 다시 확인할까요?'),
            content: const Text(
                '같은 이야기를 다시 AI에 맡겨서 답이 달라질 수 있어요. 가린 글만 다시 보내요.\n'
                '다시 확인하지 못하면 지금 답은 그대로 남아요.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('그만두기')),
              TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('다시 확인')),
            ],
          ),
        ) ??
        false;
    if (!ok || !mounted || _reanalyzing) return;
    setState(() => _reanalyzing = true);
    try {
      final ans = await _api.ask(
          await _buildRequest(_sentText, notice: _answeredNotice, fraudType: k));
      if (!mounted) return;
      setState(() {
        _answer = ans;
        _fraudType = k;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('유형을 바꿔 다시 확인했어요.')));
    } on CounselApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('다시 확인하지 못했어요. 지금 답은 그대로예요. (${e.message})')));
      }
    } finally {
      if (mounted) setState(() => _reanalyzing = false);
    }
  }

  /// 결과·통지서 관련 입구를 한곳에
  Future<void> _openNoticeMenu(bool trialLike) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.background,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _gap(SelectionCard(
                icon: Icons.checklist_rounded,
                title: '받은 결과 고르기',
                onTap: () => Navigator.pop(c, 'pick'))),
            _gap(SelectionCard(
                icon: Icons.content_paste_rounded,
                title: '통지서 문구 그대로 적기',
                onTap: () => Navigator.pop(c, 'text'))),
            if (trialLike)
              _gap(SelectionCard(
                  icon: Icons.search_rounded,
                  title: '내 사건 조회로 지금 상황 가져오기',
                  onTap: () => Navigator.pop(c, 'status'))),
          ]),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    _leaveAnswer();
    switch (pick) {
      case 'pick':
        await _openFollowup();
      case 'status':
        await _openStatusRead();
      case 'text':
        _say('통지서를 받았어요');
        setState(() {
          _notice = true;
          _step = _Step.story;
        });
    }
  }

  /// 연결 실패로 못 받은 법령만 다시 조회한다. 답과 AI 검토는 그대로 둔다 (AI 재호출 없음).
  Future<void> _retryLaw() async {
    final answer = _answer;
    if (_reanalyzing || answer == null) return;
    setState(() => _reanalyzing = true);
    try {
      final (articles, v) = await (widget.guideApi ?? GuideApi()).recheckLaws(answer.verification);
      if (mounted && identical(_answer, answer)) setState(() => _answer = answer.rechecked(articles, v));
    } on CounselApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('다시 확인하지 못했어요. 지금 답은 그대로예요. (${e.message})')));
      }
    } finally {
      if (mounted) setState(() => _reanalyzing = false);
    }
  }

  Future<void> _pickType() async {
    final k = await showFraudTypePicker(context, current: _fraudType);
    if (k == null || !mounted) return;
    setState(() => _fraudType = k); // '' = 상담사가 분류
  }

  // ───────── 화면 (V2 리디자인) ─────────

  /// 유형을 안 골랐거나 상담사에게 맡기면 중고거래 예시
  String get _example => fraudExamples[_fraudType] ?? fraudExamples['secondhand']!;

  bool get _dot => !_textOnly;

  String get _title => switch (_step) {
        _Step.start || _Step.pickStage => '상담',
        _Step.story => '이야기 적기',
        _Step.confirm => _error != null ? '확인하지 못했어요' : '제가 이렇게 이해했어요',
        _Step.working => '확인 중',
        _Step.answer => '상담 답변',
      };

  bool get _showInput => _step == _Step.story || _step == _Step.answer;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == _Step.start,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        body: SafeArea(
          // 작은 폰에 키보드가 올라오면 위쪽 막대를 접어 입력 칸과 글이 보이게 한다 (뒤로가기는 폰 버튼)
          child: LayoutBuilder(builder: (context, c) => Column(children: [
                if (c.maxHeight >= 420)
                  MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: _topBar()),
                Expanded(
                    child: _step == _Step.working
                        ? Listener(onPointerDown: (_) => _guideTouched = true, child: _body())
                        : _body()),
                if (_step == _Step.working && _ready != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: PrimaryButton(
                        label: 'AI 답변이 준비됐어요 · 답변 보기', arrow: true, onPressed: () => _showAnswer(_ready!)),
                  ),
                if (_showInput) _inputBar(),
                if (_step == _Step.start && c.maxHeight >= 420)
                  AppBottomNav(current: AppTab.counsel, onTap: (t) => goTab(context, AppTab.counsel, t)),
              ])),
        ),
      ),
    );
  }

  Widget _topBar() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Row(children: [
          IconButton(
            tooltip: '뒤로',
            onPressed: _goBack,
            style: IconButton.styleFrom(
                minimumSize: const Size(48, 48),
                side: const BorderSide(color: AppColors.border),
                backgroundColor: AppColors.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            icon: const Icon(Icons.chevron_left_rounded, size: 28, color: AppColors.textPrimary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                    letterSpacing: -0.3,
                    color: AppColors.textPrimary)),
          ),
          Semantics(
            toggled: _textOnly,
            child: TextButton(
              onPressed: () => setState(() => _textOnly = !_textOnly),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.primary,
                minimumSize: const Size(48, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: AppColors.primary)),
              ),
              child: Text(_textOnly ? '도트로 보기' : '글로만 보기',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ),
          // 아래에 하단 메뉴가 있는 화면에서는 위쪽 홈을 뺀다
          if (_step != _Step.start)
          TextButton(
            onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: const Text('홈', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ]),
      );

  /// 단계마다 배너 높이가 다르다 (글로만 보기면 배너 없음)
  Widget _banner(double h) => _dot
      ? Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: PixelOfficeBanner(
            height: h,
            nodKey: _nod,
            mood: switch (_step) {
              _Step.working => CounselorMood.working,
              _Step.answer => CounselorMood.answered,
              _ => CounselorMood.idle,
            },
          ),
        )
      : const SizedBox.shrink();

  Widget _body() => ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        children: switch (_step) {
          _Step.start => _startView(),
          _Step.pickStage => _pickStageView(),
          _Step.story => _storyView(),
          _Step.confirm => _error != null ? _errorView() : _confirmView(),
          _Step.working => _workingView(),
          _Step.answer => _answerView(_answer!),
        },
      );

  // 05: 상담 시작 — 고르기 전에는 단계 칩이 안 보인다
  List<Widget> _startView() {
    final lines = _counselorLine.split('\n');
    return [
      _banner(90),
      _aiBubble(lines.take(lines.length - 1).join('\n')),
      const SizedBox(height: 16),
      Text(lines.last,
          style: const TextStyle(
              fontSize: 23, fontWeight: FontWeight.w700, height: 1.35, color: AppColors.textPrimary)),
      const SizedBox(height: 14),
      _gap(SelectionCard(
        icon: Icons.warning_amber_rounded,
        title: '방금 피해를 알았어요',
        onTap: () {
          _say('방금 피해를 알았어요');
          setState(() {
            _stage = CaseStage.beforeReport;
            _step = _Step.story;
          });
        },
      )),
      _gap(SelectionCard(
        icon: Icons.folder_open_rounded,
        title: '이미 신고·재판이 진행 중이에요',
        onTap: () {
          _say('이미 신고·재판이 진행 중이에요');
          setState(() => _step = _Step.pickStage);
        },
      )),
      SelectionCard(
        icon: Icons.sell_outlined,
        title: _fraudType == null
            ? '사기 유형 고르기 (선택)'
            : '유형: ${_fraudType!.isEmpty ? '상담사가 분류' : fraudTypeLabel(_fraudType)} (바꾸기)',
        onTap: _pickType,
      ),
    ];
  }

  // 06: 진행 단계 선택
  List<Widget> _pickStageView() {
    final lines = _counselorLine.split('\n');
    return [
      _banner(90),
      _aiBubble(lines.take(lines.length - 1).join('\n')),
      const SizedBox(height: 16),
      Text(lines.last,
          style: const TextStyle(
              fontSize: 23, fontWeight: FontWeight.w700, height: 1.35, color: AppColors.textPrimary)),
      const SizedBox(height: 14),
      for (final s in CaseStage.values.skip(1))
        _gap(SelectionCard(
          icon: switch (s) {
            CaseStage.police => Icons.local_police_outlined,
            CaseStage.prosecution => Icons.account_balance_outlined,
            CaseStage.trial => Icons.gavel_rounded,
            _ => Icons.verified_outlined,
          },
          title: s.label,
          onTap: () {
            _say(s.label);
            setState(() {
              _stage = s;
              _step = _Step.story;
            });
          },
        )),
    ];
  }

  // 08: 이야기 적기 — AI 말은 왼쪽 흰 말풍선, 내 말은 오른쪽 청록 말풍선
  List<Widget> _storyView() => [
        _banner(80),
        for (final m in _log) _gap(m.fromMe ? _myBubble(m.text) : _aiBubble(m.text)),
        _gap(_aiBubble(_counselorLine, key: ValueKey('line-$_step-$_notice-${_answer != null}'))),
        // 재판 중·판결 이후면 내 사건 조회 버튼을 맨 앞에 둔다 (조회해 오면 진행 상황이 사건에 저장된다)
        if (_answer == null &&
            !_notice &&
            (_stage == CaseStage.trial || _stage == CaseStage.afterVerdict))
          _gap(SelectionCard(
              icon: Icons.search_rounded,
              title: '내 사건 조회로 지금 상황 가져오기',
              onTap: _openStatusRead)),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (_resumeTitle != null && _answer == null && !_notice)
            _chip('단계가 바뀌었어요', () {
              _say('단계가 바뀌었어요');
              setState(() => _step = _Step.pickStage);
            }),
          // 처음 이야기할 때 사기 유형을 직접 고를 수 있다 (선택. 안 고르면 상담사가 분류)
          if (_answer == null && !_notice)
            _chip(
                _fraudType == null
                    ? '사기 유형 고르기 (선택)'
                    : '유형 바꾸기',
                _pickType),
          // 시연용 가상 사건 예시 (입력칸에 넣기만, 보내기는 직접)
          if (_answer == null &&
              !_notice &&
              _pending.isEmpty &&
              _input.text.isEmpty &&
              _stage == CaseStage.beforeReport)
            _chip('예시: $_example (가상)', () {
              setState(() => _input.text = '$_example (가상 사건)');
            }),
        ]),
      ];

  // 09: 상담 정리 확인 — 메모 카드와 개인정보 카드를 나눈다
  List<Widget> _confirmView() {
    final p = _preview!;
    return [
      _gap(InformationCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('상담 메모 (확인 맡기기 전)',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          const SizedBox(height: 8),
          _row('지금 위치', _stage.label + (_notice ? ' · 통지서 받음' : '')),
          if (_fraudType != null)
            _row('사기 유형', _fraudType!.isEmpty ? '상담사가 분류' : (fraudTypeLabel(_fraudType) ?? '')),
          _row('말씀하신 내용', p.text),
          if (_extra != null && _extraText(_extra!).isNotEmpty) _row('같이 보낼 것', _extraText(_extra!)),
        ]),
      )),
      _gap(InformationCard(
        color: AppColors.primarySoft,
        borderColor: const Color(0xFFBFE0DA),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.shield_outlined, color: AppColors.primary, size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text('개인정보 가림',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            p.count > 0
                ? '연락처·계좌 등 ${p.count}곳을 ■■■ 로 가린 채로 넘겨요. 이름은 자동으로 다 못 가리니 위 글에서 확인해 주세요.'
                : '연락처·계좌번호는 ■■■ 로 가려요. 이름은 자동으로 다 못 가리니 위 글에서 확인해 주세요.',
            style: const TextStyle(fontSize: 15, height: 1.55),
          ),
          const SizedBox(height: 6),
          const Text('"확인 맡기기"를 누르면 가려진 글만 외부 AI 서비스로 보내요. 누르기 전에는 보내지 않아요.',
              style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textSecondary)),
          TextButton(onPressed: _hideMore, child: const Text('이름 등 더 가리기')),
        ]),
      )),
      const SizedBox(height: 8),
      _gap(PrimaryButton(label: '맞아요, 확인 맡기기', arrow: true, onPressed: _sendForCheck)),
      SecondaryButton(
          label: '고칠게요',
          onPressed: () => setState(() {
                _input.text = _pending;
                _pending = '';
                _step = _Step.story;
              })),
    ];
  }

  // 11: AI 분석 오류 — 적은 내용(_pending)은 그대로 남아 있다
  List<Widget> _errorView() => [
        _banner(80),
        _gap(InformationCard(
          color: AppColors.errorLight,
          borderColor: const Color(0xFFF2B8B5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('연결이 불안정해요',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.error)),
            const SizedBox(height: 6),
            Text(_error!, style: const TextStyle(fontSize: 15, height: 1.55, color: AppColors.error)),
            const SizedBox(height: 6),
            const Text('적은 내용은 그대로 남아 있어요.',
                style: TextStyle(fontSize: 14, color: AppColors.textBody)),
          ]),
        )),
        _gap(PrimaryButton(
            label: _retryIn > 0 ? '다시 시도 ($_retryIn초 뒤)' : '다시 시도',
            onPressed: _retryIn > 0 ? null : _sendForCheck)),
        _gap(SecondaryButton(
            label: '이전 화면으로',
            onPressed: () => setState(() {
                  _input.text = _pending;
                  _pending = '';
                  _error = null;
                  _step = _Step.story;
                }))),
        BasicGuide(stage: _stage, fraudType: _fraudType),
      ];

  // 10: AI 분석 중 — 앱은 서버의 실제 진행 단계를 알 수 없어서 단계별 완료 표시 없이 로딩만 보여준다
  List<Widget> _workingView() => [
        _banner(110),
        Text(_ready == null ? '잠깐만요, 확인을 맡겼어요' : 'AI 답변이 준비됐어요',
            style: const TextStyle(
                fontSize: 23, fontWeight: FontWeight.w700, height: 1.35, color: AppColors.textPrimary)),
        const SizedBox(height: 14),
        InformationCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Center(
                child: SizedBox(
                    width: 34,
                    height: 34,
                    child: CircularProgressIndicator(strokeWidth: 4, color: AppColors.primary))),
            const SizedBox(height: 14),
            const Text('접수 내용을 정리하고, 법령·판례를 조회해 대응안을 쓰고, 인용이 맞는지 확인하고 있어요.',
                style: TextStyle(fontSize: 15, height: 1.6)),
            const SizedBox(height: 6),
            Text(_counselorLine,
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.5)),
          ]),
        ),
        const SizedBox(height: 12),
        BasicGuide(stage: _stage, fraudType: _fraudType),
      ];

  /// 추천 가능 → 초안 만들기, 추천 보류 → 진행 절차 확인하기, 추천 불가 → 사유 안내
  List<Widget> _docAction(CounselAnswer a) {
    final d = a.doc;
    Widget note(String text) => _gap(InformationCard(
        color: AppColors.surfaceWarm, child: Text(text, style: const TextStyle(fontSize: 15, height: 1.55))));
    switch (d?.state) {
      case 'hold':
        return [
          _gap(PrimaryButton(
            label: '진행 절차 확인하기 ›',
            subtitle: d!.note,
            icon: Icons.help_outline_rounded,
            onPressed: _openDocDraft,
          ))
        ];
      case 'unavailable':
        return [if (d!.note.isNotEmpty) note(d.note)];
      default:
        return [
          if (a.docHint != null)
            _gap(PrimaryButton(
              label: '서류 초안 만들기 ›',
              subtitle: '상담 내용으로 ${a.docHint} 초안을 써 드려요',
              icon: Icons.edit_note_rounded,
              onPressed: _openDocDraft,
            )),
          if (a.docHint != null && d != null && d.note.isNotEmpty) note(d.note),
        ];
    }
  }

  // 12: 상담 답변 — 단계 → 지금 할 일 → 기한 → 준비할 증거 → 추천 행동 → 추가 기능 → 근거·AI 설명
  List<Widget> _answerView(CounselAnswer a) {
    final trialLike = _stage == CaseStage.trial || _stage == CaseStage.afterVerdict;
    return [
      _banner(80),
      // 1. 현재 사건 단계
      _gap(InformationCard(
        key: _answerKey,
        color: AppColors.primarySoft,
        borderColor: const Color(0xFFBFE0DA),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('지금 위치', style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
            StatusBadge(a.stageLabel),
          ]),
          if (a.fraudLabel != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('사기 유형: ${a.fraudLabel}',
                  style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
            ),
          const SizedBox(height: 10),
          Text(a.reply, style: const TextStyle(fontSize: 16, height: 1.6)),
        ]),
      )),
      // 2. 지금 가장 먼저 해야 할 일
      _gap(InformationCard(
        borderColor: AppColors.primary,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Icon(Icons.flag_outlined, color: AppColors.primary),
            SizedBox(width: 8),
            Expanded(
              child: Text('지금 가장 먼저 할 일',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primary)),
            ),
          ]),
          for (var i = 0; i < a.todo.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${i + 1}. ${a.todo[i]}', style: const TextStyle(fontSize: 16, height: 1.55)),
            ),
        ]),
      )),
      // 3. 확인된 기한 (법령 조회로 확인된 값만. 없으면 안내)
      if (a.deadlines.isNotEmpty)
        for (final d in a.deadlines)
          _gap(InformationCard(
            color: AppColors.warning,
            borderColor: const Color(0xFFEAD28F),
            child: Row(children: [
              const Icon(Icons.alarm_rounded, color: AppColors.warningText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(d.name,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.warningText)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(d.value,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 16, color: AppColors.warningText)),
              ),
            ]),
          ))
      else
        _gap(const InformationCard(
          color: AppColors.warning,
          borderColor: Color(0xFFEAD28F),
          child: Text('기한: 법령에서 확인된 기한이 없어 표시하지 않아요. 통지서에 적힌 기한을 먼저 확인해 주세요.',
              style: TextStyle(fontSize: 14, height: 1.55, color: AppColors.warningText)),
        )),
      // 4. 준비해야 할 증거·먼저 챙길 것
      if (a.typeTips.isNotEmpty)
        _gap(InformationCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('먼저 챙길 것',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
            if (a.tipsByAi)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('AI가 정리한 안내예요. 법령·기관으로 확인한 내용이 아니니 참고만 해 주세요.',
                    style: TextStyle(fontSize: 13, color: AppColors.error, height: 1.4)),
              ),
            for (final t in a.typeTips)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('· $t', style: const TextStyle(fontSize: 15, height: 1.5)),
              ),
          ]),
        )),
      for (final q in a.questions)
        _gap(InformationCard(
            color: AppColors.surfaceWarm,
            child: Text('상담사 질문: $q', style: const TextStyle(fontSize: 15, height: 1.5)))),
      // 5. 추천 다음 행동
      ..._docAction(a),
      // 6. 추가 기능 (큰 청록 버튼이 아니라 아이콘 목록)
      const Padding(
        padding: EdgeInsets.only(top: 6, bottom: 8),
        child: Text('다른 기능',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
      ),
      _gap(SelectionCard(
          icon: Icons.swap_horiz_rounded,
          title: _reanalyzing ? '다시 확인하는 중…' : '사기 유형 바꿔서 다시 확인',
          subtitle: '지금: ${(_fraudType != null && _fraudType!.isNotEmpty) ? (fraudTypeLabel(_fraudType) ?? '') : (_answer?.fraudLabel ?? '상담사가 분류')}',
          onTap: _changeTypeAndRetry)),
      _gap(SelectionCard(
          icon: Icons.mail_outline_rounded,
          title: '결과나 통지서를 받았어요',
          onTap: () => _openNoticeMenu(trialLike))),
      if (trialLike)
        _gap(SelectionCard(
            icon: Icons.payments_outlined,
            title: '상대가 돈을 안 줄 때 (강제집행 안내)',
            onTap: _openEnforcement)),
      if (widget.repo != null && _caseId != null)
        _gap(SelectionCard(
            icon: Icons.image_outlined,
            title: '증거 수집 (사진·파일 넣기)',
            onTap: () => pxPush(context,
                (_) => EvidenceScreen(store: widget.repo!.evidence, caseId: _caseId!)))),
      _gap(SelectionCard(
          icon: Icons.description_outlined,
          title: '한 장 요약 보기 (PDF 저장)',
          onTap: () => _openSummary(a))),
      if (widget.repo != null)
        _gap(SelectionCard(
            icon: Icons.folder_outlined,
            title: _caseId != null ? '내 사건 기록 (증거 목록·타임라인)' : '내 사건 기록 적기 (증거 목록·타임라인)',
            onTap: () => _openRecord(a))),
      const SizedBox(height: 8),
      // 7. 도움받을 곳 · 법률 근거 · AI 처리 설명 (접고 펼치기)
      _gap(FoldCard(
        title: '도움받을 곳',
        initiallyOpen: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final h in a.typeHelp)
            InkWell(
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: h.$2));
                if (!mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('${h.$1} ${h.$2} 를 복사했어요')));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(text: h.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                        TextSpan(
                            text: '\n${h.$3}',
                            style: const TextStyle(color: AppColors.textSecondary, fontSize: 14)),
                      ]),
                      style: const TextStyle(fontSize: 15, height: 1.45),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(h.$2,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 14, color: AppColors.primary)),
                  ),
                ]),
              ),
            ),
          HelpAgencies(
              stage: _stage,
              generalOnly: a.typeHelp.isNotEmpty,
              flat: true,
              skip: {for (final h in a.typeHelp) h.$2}),
        ]),
      )),
      if (a.citations.isNotEmpty)
        _gap(FoldCard(
          title: '법률 근거 (법제처에서 조회한 조문)',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final c in a.citations)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('· ${c.title}: "${c.quote}"',
                    style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.5)),
              ),
          ]),
        )),
      _gap(VerificationBox(a.verification, onRetry: _reanalyzing ? null : _retryLaw)),
      _gap(FoldCard(
        title: '답변 검토 내역',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ExpansionTile(
            title: const Text('상세 검토 과정 보기', style: TextStyle(fontSize: 14)),
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            expandedAlignment: Alignment.centerLeft,
            children: [
              for (final s in a.howMade)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      TextSpan(text: ' · ${s.did}${s.status == 'failed' ? ' (실패)' : ''}'),
                    ]),
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
            ],
          ),
        ]),
      )),
      // 고칠 문장이 있을 때만 접지 않고 보여준다
      if (a.review != null && a.review!.status == 'flagged') _gap(ReviewBox(a.review!)),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(a.disclaimer,
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.5)),
      ),
    ];
  }

  // 하단 입력창: 이야기 적기 단계에서는 상담사에게 보내기, 답변 단계에서는 "이 답에 대해 더 물어보기"(질문 채팅으로 이어짐)
  Widget _inputBar() {
    final answering = _step == _Step.answer;
    return DecoratedBox(
      decoration: const BoxDecoration(
          color: AppColors.background, border: Border(top: BorderSide(color: AppColors.divider))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 4,
              onChanged: (_) {
                if (_step == _Step.story) setState(() {}); // 예시 칩 숨기기
              },
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(
                hintText: answering ? '이 답에 대해 더 물어보기' : '편하게 적어 주세요',
                semanticCounterText: answering ? '이 답에 대해 더 물어보기' : '상담사에게 말하기',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 50,
            child: FilledButton(
              key: answering ? const Key('ask-more') : null,
              onPressed: answering ? _askMore : _submitText,
              style: FilledButton.styleFrom(
                  minimumSize: const Size(64, 50), padding: const EdgeInsets.symmetric(horizontal: 14)),
              child: Text(answering ? '묻기' : '말하기', style: const TextStyle(fontSize: 16)),
            ),
          ),
        ]),
      ),
    );
  }

  /// 답변 아래 입력창 → 질문 채팅으로 이어서 (앞 답변을 첫 말풍선으로 기억)
  void _askMore() {
    final t = _input.text.trim();
    final a = _answer;
    if (a == null) return;
    _input.clear();
    pxPush(context,
        (_) => QaScreen(
            showBanner: _dot,
            api: widget.guideApi,
            stage: _stage,
            onStageChange: _moveStage,
            seedAnswer: a.reply,
            initialQuestion: t.isEmpty ? null : t));
  }

  /// 이어서 묻기에서 단계가 넘어갔을 때: 화면 단계와 사건 기록에 반영
  Future<void> _moveStage(CaseStage next) async {
    if (mounted) setState(() => _stage = next);
    final repo = widget.repo, id = _caseId;
    if (repo == null || id == null) return;
    final b = await repo.load(id);
    if (b == null) return;
    await repo.save(CaseBundle(
        record: b.record.copyWith(stage: next), timeline: b.timeline, evidence: b.evidence));
  }

  Widget _gap(Widget w) => Padding(padding: const EdgeInsets.only(bottom: 12), child: w);

  Widget _chip(String label, VoidCallback onTap) => ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        onPressed: onTap,
        backgroundColor: AppColors.surface,
        side: const BorderSide(color: AppColors.border),
        labelPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      );

  Widget _aiBubble(String text, {Key? key}) => PixelPopIn(
        key: key,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('AI 상담사',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 4),
              Text(text, style: const TextStyle(fontSize: 16, height: 1.55, color: AppColors.textBody)),
            ]),
          ),
        ),
      );

  Widget _myBubble(String text) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 300),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: AppColors.primary, borderRadius: BorderRadius.circular(16)),
          child: Text(text, style: const TextStyle(fontSize: 16, height: 1.5, color: Colors.white)),
        ),
      );

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 92,
              child: Text(k, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 15, height: 1.45))),
        ]),
      );

  /// 서류 추천에 쓸 사기 유형 키: 사용자가 고른 것, 없으면 서버가 정리한 것 ('기타'면 null)
  String? get _typeKey {
    final k = (_fraudType != null && _fraudType!.isNotEmpty) ? _fraudType : _answer?.fraudType;
    return (k == null || k == 'other') ? null : k;
  }

  Map<DocKind, String> get _blockedDocs => {
        for (final e in (_answer?.doc?.blocked ?? const <String, String>{}).entries)
          if (DocKind.values.any((k) => k.name == e.key)) DocKind.values.byName(e.key): e.value
      };

  DocFacts _factsFromCounsel() => DocFacts(
      stage: _stage,
      fraudType: _typeKey,
      procedure: _answer?.doc?.procedure,
      blocked: _blockedDocs,
      saidInCounsel: List.of(_typed));

  Future<DocFacts> _facts() async {
    if (widget.repo != null && _caseId != null) {
      final b = await widget.repo!.load(_caseId!);
      if (b != null) {
        return DocFacts(
          stage: _stage,
          fraudType: _typeKey,
          procedure: _answer?.doc?.procedure,
          blocked: _blockedDocs,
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
    await pxPush(context, (_) => DocDraftScreen(
        facts: facts, notice: _answeredNotice, store: widget.repo?.drafts, caseId: _caseId));
  }

  /// 5주차: 결과별 후속 안내. 돌아오면 다음 단계로 상담을 이어간다.
  Future<void> _openFollowup() async {
    final facts = await _facts();
    if (!mounted) return;
    final r = await pxPush<FollowupResult>(
        context, (_) => FollowupScreen(stage: _stage, facts: facts, showBanner: _dot));
    await _handleFollowupResult(r);
  }

  /// 판결·배상명령 뒤에도 돈을 안 줄 때: 강제집행 절차 안내(조문 근거)를 바로 연다.
  Future<void> _openEnforcement() async {
    final facts = await _facts();
    if (!mounted) return;
    await pxPush<FollowupResult>(
        context, (_) => FollowupScreen(
            stage: _stage, facts: facts, initial: Outcome.enforcement, showBanner: _dot));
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
    if (r.describe) {
      // 결과 이름을 몰라서 상황을 직접 설명하기로 함
      _say('받은 결과를 잘 모르겠어요');
      setState(() {
        _notice = false;
        _step = _Step.story;
      });
      return;
    }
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
                fraudType: _typeKey,
              ));
    } else {
      pxPush(context, (_) => CaseInputScreen(repo: widget.repo!));
    }
  }
}

class _HideWordDialog extends StatefulWidget {
  const _HideWordDialog();

  @override
  State<_HideWordDialog> createState() => _HideWordDialogState();
}

class _HideWordDialogState extends State<_HideWordDialog> {
  final _word = TextEditingController();

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('더 가릴 말'),
        content: TextField(
            controller: _word, autofocus: true, decoration: const InputDecoration(hintText: '이름이나 주소 (2글자 이상)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('그만두기')),
          TextButton(onPressed: () => Navigator.pop(context, _word.text), child: const Text('가리기')),
        ],
      );
}
