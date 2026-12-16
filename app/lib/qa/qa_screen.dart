// 궁금한 것 물어보기 (5주차 일반 법률 질문 채팅). 서버 /ask.
// 내 사건 상담이 아니라 "배상명령이 뭐예요?" 같은 일반 절차·용어 질문용.
// 챗봇 UX 원칙: 처음에 할 수 있는 것/없는 것을 알려 주고, 예시 질문 버튼을 주고,
// 실패하면 무엇을 하면 되는지 함께 말한다. 보내기 전에 이름·번호는 가린다.
// 이 파일을 빼려면: 이 파일과 홈의 "궁금한 것만 물어보기" 버튼만 지우면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../counsel/review_box.dart';
import '../counsel/verification_box.dart';
import '../counsel/redactor.dart';
import '../widgets/send_preview.dart';
import '../data/models.dart';
import '../guide/guide_api.dart';
import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/info_widgets.dart';
import '../widgets/pixel_office_banner.dart';

class QaScreen extends StatefulWidget {
  const QaScreen({super.key, this.api, this.stage, this.seedAnswer, this.initialQuestion, this.showBanner = true, this.onStageChange});
  final bool showBanner; // 글로만 보기에서는 배너를 숨긴다
  final GuideApi? api;
  final void Function(CaseStage)? onStageChange; // 대화에서 단계가 바뀐 걸 알았을 때 (사건 기록에 저장)
  final CaseStage? stage; // 내 사건 단계를 알면 그 단계에 맞춰 답한다
  final String? initialQuestion; // 상담 답변 아래 입력창에서 넘어온 첫 질문(바로 보냄)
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
  late CaseStage? _stage = widget.stage;

  @override
  void initState() {
    super.initState();
    final seed = widget.seedAnswer;
    if (seed != null && seed.trim().isNotEmpty) {
      _turns.add(_Turn.bot(QaAnswer(_redactor.redact(seed).text, [], ['다음에 뭘 해야 해요?', '기한이 언제까지예요?'], 'my_case', '')));
    }
    final first = widget.initialQuestion;
    if (first != null && first.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _send(first, typed: true));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// [typed]: 직접 적은 글이면 보내기 전에 미리보기로 확인한다 (앱이 준 추천 질문은 바로 보냄)
  Future<void> _send(String raw, {bool typed = false}) async {
    var q = raw.trim();
    if (q.isEmpty || _busy) return;
    if (typed) {
      final ok = await confirmSend(context, _redactor.redact(q).text);
      if (ok == null || !mounted || _busy) return;
      q = ok;
    }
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
      final a = await _api.ask(masked.text, history, stage: _stage?.name);
      if (mounted) {
        setState(() => _turns.add(_Turn.bot(a)));
        final next = a.suggestedStage == null ? null : CaseStage.fromName(a.suggestedStage!);
        if (_stage != null && next != null && next.index > _stage!.index) _askStageMove(next);
      }
    } on CounselApiException catch (e) {
      if (mounted) setState(() => _turns.add(_Turn.err(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
      _toEnd();
    }
  }

  /// 말한 내용으로 보아 단계가 넘어간 것 같으면 한 번 물어보고, 맞다면 이후 답을 새 단계로 이어 간다
  Future<void> _askStageMove(CaseStage next) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('"${next.label}" 단계로 넘어갈까요?'),
        content: Text('말씀하신 내용으로 보면 지금은 "${next.label}" 단계 같아요. 넘어가면 이어지는 답과 추천 질문이 이 단계에 맞춰지고, 사건 기록에도 저장돼요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('아니요')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('네, 넘어가요')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _stage = next);
    widget.onStageChange?.call(next);
  }

  /// 못 받은 법령만 다시 조회한다 (AI 재호출 없음). 답 글은 그대로, 상태만 바뀐다.
  Future<void> _retryLaw(_Turn turn) async {
    final a = turn.ans!;
    setState(() => _busy = true);
    try {
      final (articles, v) = await _api.recheckLaws(a.verification);
      final i = _turns.indexOf(turn);
      if (mounted && i >= 0) setState(() => _turns[i] = _Turn.bot(a.rechecked(articles, v)));
    } on CounselApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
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
      appBar: AppBar(
          title: Text(_stage == null ? '궁금한 것 물어보기' : '이어서 물어보기 · ${_stage!.label}')),
      body: Column(children: [
        Expanded(
          child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              children: [
                if (widget.showBanner)
                  const Padding(padding: EdgeInsets.only(bottom: 14), child: PixelOfficeBanner(height: 70)),
                if (_stage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(children: [
                      StatusBadge(_stage!.label),
                      const SizedBox(width: 8),
                      const Flexible(
                          child: Text('앞선 상담 내용을 이어서 답해요',
                              style: TextStyle(fontSize: 14, color: AppColors.textSecondary))),
                    ]),
                  ),
                _intro(),
                for (final t in _turns) _bubble(t),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Row(children: [
                      PixelDots(size: 16),
                      SizedBox(width: 8),
                      Text('조문을 찾아보고 답을 쓰는 중이에요',
                          style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
                    ]),
                  ),
              ]),
        ),
        _bottom(chips, last),
      ]),
    );
  }

  Widget _intro() => Container(
        padding: const EdgeInsets.all(16),
        decoration: pxBox(),
        child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('사기 피해 절차에 대해 물어보세요',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          SizedBox(height: 6),
          Text(
              '· 할 수 있어요: 절차·용어 설명, 어디에 무엇을 내는지\n'
              '· 못 해요: 내 사건이 어떻게 될지 판단 (그건 "새로운 사건 상담하기"로)\n'
              '· 전화번호·계좌는 ■■■ 로 가려요. 이름은 적지 말아 주세요',
              style: TextStyle(fontSize: 14, height: 1.7, color: AppColors.textSecondary)),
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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
                color: AppColors.primary, borderRadius: BorderRadius.circular(16)),
            child: Text(t.text, style: const TextStyle(fontSize: 16, height: 1.5, color: Colors.white)),
          ),
        ),
      );
    }
    final a = t.ans;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: t.error ? AppColors.errorLight : AppColors.surface,
          border: Border.all(color: t.error ? const Color(0xFFF2B8B5) : AppColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(t.text,
            style: TextStyle(fontSize: 16, height: 1.6, color: t.error ? AppColors.error : AppColors.textBody)),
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
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
          for (final c in a.citations)
            Text('· ${c.title}: "${c.quote}"',
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.5)),
        ],
        if (a != null && a.verification.overall != 'none')
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: VerificationBox(a.verification, onRetry: _busy ? null : () => _retryLaw(t))),
        // 고칠 문장이 있을 때만 검토 글을 편다 ("문제 없음" 문구는 위 상태 칸이 대신한다)
        if (a?.review?.status == 'flagged' || a?.review?.status == 'skipped')
          Padding(padding: const EdgeInsets.only(top: 6), child: ReviewBox(a!.review!)),
        if (a != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(a.disclaimer,
                style: const TextStyle(fontSize: 12, color: AppColors.textDisabled)),
          ),
      ]),
      ),
    );
  }

  Widget _bottom(List<String> chips, _Turn? last) => SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
              color: AppColors.background, border: Border(top: BorderSide(color: AppColors.divider))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (chips.isNotEmpty) ...[
                  if (last != null)
                    const Text('이어서 물어보기', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final c in chips)
                      ActionChip(
                        label: Text(c, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                        onPressed: () => _send(c),
                        shape: RoundedRectangleBorder(
                            side: const BorderSide(color: AppColors.border),
                            borderRadius: BorderRadius.circular(24)),
                        backgroundColor: AppColors.surface,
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
                      onSubmitted: (v) => _send(v, typed: true),
                      decoration: const InputDecoration(
                        hintText: '예: 항고는 어디에 내요?',
                        counterText: '',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: _busy ? null : () => _send(_input.text, typed: true),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 50),
                          padding: const EdgeInsets.symmetric(horizontal: 14)),
                      child: const Text('묻기', style: TextStyle(fontSize: 16)),
                    ),
                  ),
                ]),
              ]),
        ),
      );
}
