// 결과별 후속 안내 (5주차). 통지서·판결 결과를 고르면 다음에 할 일·기한·근거를 보여준다.
// 서버 /followup 은 AI 를 쓰지 않아 빠르고, 사건 내용을 보내지 않는다(결과 이름만 보냄).
// 이 파일을 빼려면: 이 파일과 상담 화면의 _openFollowup 만 지우고 "통지서를 받았어요" 버튼을 되돌리면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../screens/doc_draft_screen.dart';
import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/app_buttons.dart';
import '../widgets/fold_card.dart';
import '../widgets/info_widgets.dart';
import '../widgets/pixel_office_banner.dart';
import 'case_progress.dart';
import 'guide_api.dart';
import 'help_agencies.dart';
import 'status_read_screen.dart';

/// 상담 화면으로 돌려주는 값: 다음 단계로 이어서 상담할지
class FollowupResult {
  FollowupResult(this.outcome, this.nextStage, {this.progress}) : describe = false;
  /// "잘 모르겠어요 → 상황을 직접 설명하기": 상담의 이야기 적기로 돌아간다
  FollowupResult.describe()
      : outcome = Outcome.values.first,
        nextStage = null,
        progress = null,
        describe = true;
  final bool describe;
  final Outcome outcome;
  final CaseStage? nextStage;
  final CaseProgress? progress; // 내 사건 조회에서 읽은 재판 진행 상황 (있으면 상담에 이어 저장)
}

/// 단계에 맞는 결과를 먼저 보여준다
List<Outcome> outcomesFor(CaseStage stage) {
  final first = switch (stage) {
    CaseStage.beforeReport || CaseStage.police => [
        Outcome.policeNoReferral,
        Outcome.policeSuspended,
        Outcome.policeReferred
      ],
    CaseStage.prosecution => [Outcome.prosecutionNoIndict, Outcome.indicted],
    CaseStage.trial || CaseStage.afterVerdict => [Outcome.verdict, Outcome.enforcement],
  };
  return [...first, ...Outcome.values.where((o) => !first.contains(o))];
}

class FollowupScreen extends StatefulWidget {
  const FollowupScreen(
      {super.key, required this.stage, this.api, this.facts, this.initial, this.showBanner = true});
  final bool showBanner; // 글로만 보기에서는 배너를 숨긴다
  final CaseStage stage;
  final GuideApi? api;
  final DocFacts? facts; // 서류 초안으로 넘길 재료
  final Outcome? initial;

  @override
  State<FollowupScreen> createState() => _FollowupScreenState();
}

class _FollowupScreenState extends State<FollowupScreen> {
  late final GuideApi _api = widget.api ?? GuideApi();
  Outcome? _picked;
  FollowupAnswer? _ans;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) _load(widget.initial!);
  }

  Future<void> _load(Outcome o) async {
    setState(() {
      _picked = o;
      _loading = true;
      _error = null;
      _ans = null;
    });
    try {
      final a = await _api.followup(o);
      if (mounted) setState(() => _ans = a);
    } on CounselApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_picked == null ? '받은 결과 고르기' : _picked!.label)),
        // 아래 버튼이 폰 내비게이션 바에 가리지 않게 (12/3 폰 테스트)
        body: SafeArea(
          top: false,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
            if (_picked == null) ..._pick() else ..._result(),
          ]),
        ),
      );

  /// 조회 화면 글을 읽어 결과를 찾으면 그 후속 안내까지 보고, 상담으로 이어갈 값을 위로 돌려준다
  Future<void> _readScreen() async {
    final r = await pxPush<FollowupResult>(
        context, (_) => StatusReadScreen(stage: widget.stage, facts: widget.facts, api: widget.api));
    if (r != null && mounted) Navigator.of(context).pop(r);
  }

  Future<void> _whereToLook() => showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.surface,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SectionTitle('통지서에서 볼 곳'),
              const Text(
                '통지서 맨 위의 제목이나 "결정" · "처분 결과" 칸을 보세요. '
                '"불송치", "송치", "불기소", "기소", "판결" 같은 말이 적혀 있으면 위 목록에서 같은 이름을 고르면 돼요. '
                '보낸 기관(경찰서·검찰청·법원)과 받은 날짜도 같이 적어 두세요.',
                style: TextStyle(fontSize: 16, height: 1.6),
              ),
              const SizedBox(height: 16),
              SecondaryButton(label: '닫기', onPressed: () => Navigator.pop(ctx)),
            ]),
          ),
        ),
      );

  Widget _gap(Widget w, [double h = 12]) => Padding(padding: EdgeInsets.only(bottom: h), child: w);

  List<Widget> _pick() => [
        if (widget.showBanner) _gap(const PixelOfficeBanner(height: 70), 16),
        _gap(const Text('통지서나 판결에서 받은 결과를 골라 주세요.\n이름을 몰라도 아래 설명이 맞는 것을 고르면 돼요.',
            style: TextStyle(fontSize: 16, height: 1.6))),
        for (final o in outcomesFor(widget.stage))
          _gap(SelectionCard(
            icon: switch (o) {
              Outcome.policeNoReferral || Outcome.prosecutionNoIndict => Icons.mail_outline_rounded,
              Outcome.policeReferred || Outcome.indicted => Icons.outbox_rounded,
              Outcome.verdict => Icons.gavel_rounded,
              Outcome.enforcement => Icons.payments_outlined,
              _ => Icons.description_outlined,
            },
            title: o.label,
            subtitle: o.plain,
            onTap: () => _load(o),
          )),
        _gap(SecondaryButton(
            label: '내 사건 조회 열기', icon: Icons.search_rounded, onPressed: _readScreen)),
        const SizedBox(height: 8),
        const SectionTitle('잘 모르겠어요'),
        _gap(SelectionCard(
          icon: Icons.content_paste_rounded,
          title: '통지서 내용 붙여넣기',
          subtitle: '적힌 글을 붙이면 앱이 결과를 찾아 줘요',
          onTap: _readScreen,
        )),
        _gap(SelectionCard(
          icon: Icons.manage_search_rounded,
          title: '통지서에서 볼 곳 알아보기',
          subtitle: '제목·결정 칸이 어디인지 알려 드려요',
          onTap: _whereToLook,
        )),
        SelectionCard(
          icon: Icons.chat_bubble_outline_rounded,
          title: '상황을 직접 설명하기',
          subtitle: '상담사에게 있었던 일을 말해요',
          onTap: () => Navigator.of(context).pop(FollowupResult.describe()),
        ),
      ];

  String? get _restitutionBlocked => widget.facts?.blocked[DocKind.restitution];

  /// 상담에서 배상명령을 신청할 수 없다고 정해졌으면 후속 안내에서도 권하지 않는다
  List<String> _todoFor(FollowupAnswer a) => _restitutionBlocked == null
      ? a.todo
      : [...a.todo.where((t) => !t.contains('배상명령')), _restitutionBlocked!];

  List<DocKind> _docsFor(FollowupAnswer a) => [
        for (final n in a.docs)
          if (!(widget.facts?.blocked.containsKey(DocKind.values.byName(n)) ?? false)) DocKind.values.byName(n)
      ];

  List<Widget> _result() {
    if (_loading) {
      return const [
        SizedBox(height: 40),
        Center(child: CircularProgressIndicator(color: AppColors.primary)),
        SizedBox(height: 12),
        Center(
            child: Text('법제처에서 관련 조문을 찾는 중이에요',
                style: TextStyle(color: AppColors.textSecondary))),
      ];
    }
    if (_error != null) {
      return [
        _gap(InformationCard(
          color: AppColors.errorLight,
          borderColor: const Color(0xFFF2B8B5),
          child: Text(_error!,
              style: const TextStyle(color: AppColors.error, fontSize: 15, height: 1.5)),
        )),
        _gap(PrimaryButton(label: '다시 시도', onPressed: () => _load(_picked!))),
        SecondaryButton(label: '다른 결과 고르기', onPressed: () => setState(() => _picked = null)),
      ];
    }
    final a = _ans;
    if (a == null) return const [];
    final next = a.nextStage == null ? null : CaseStage.fromName(a.nextStage!);
    return [
      if (widget.showBanner) _gap(const PixelOfficeBanner(height: 80), 16),
      _gap(Row(children: [
        const Text('받은 결과', style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        Flexible(child: StatusBadge.draft(a.label)),
      ])),
      _gap(_box('무슨 뜻인가요?', [Text(a.means, style: const TextStyle(fontSize: 16, height: 1.6))],
          color: AppColors.primarySoft)),
      _gap(_box('지금 할 일', [
        for (final (i, t) in _todoFor(a).indexed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${i + 1}. $t', style: const TextStyle(fontSize: 16, height: 1.55)),
          ),
      ])),
      // 기한은 서버가 법제처 조문에서 읽어 온 값만 보여준다 (앱에 숫자를 적어 두지 않음)
      for (final d in a.deadlines.where((d) => !(_restitutionBlocked != null && d.name.contains('배상'))))
        _gap(InformationCard(
          color: AppColors.warning,
          borderColor: const Color(0xFFEAD28F),
          child: Row(children: [
            const Icon(Icons.alarm_rounded, color: AppColors.warningText),
            const SizedBox(width: 8),
            Expanded(
                child: Text('${d.name} 기한',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.warningText))),
            Flexible(
              child: Text(d.value,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 16, color: AppColors.warningText)),
            ),
          ]),
        ), 8),
      if (a.deadlines.isNotEmpty)
        _gap(const Text('기한은 통지서를 받은 날부터 세는 경우가 많아요. 받은 날짜를 꼭 적어 두세요.',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.5))),
      if (a.deadlines.isEmpty)
        _gap(InformationCard(
          color: AppColors.warning,
          borderColor: const Color(0xFFEAD28F),
          child: Text(
              a.lookupFailed
                  ? '법령 조회에 실패해 기한을 표시하지 않았어요. 통지서에 적힌 기한을 먼저 확인해 주세요.'
                  : (a.note.isNotEmpty ? a.note : '법령에서 확인된 기한이 없어 표시하지 않아요. 통지서에 적힌 기한을 확인해 주세요.'),
              style: const TextStyle(fontSize: 14, color: AppColors.warningText, height: 1.5)),
        )),
      if (a.citations.isNotEmpty)
        _gap(FoldCard(
          title: '관련 법률 근거 (법제처에서 조회한 조문)',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final c in a.citations)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('· ${c.title}: "${c.quote}"',
                    style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.5)),
              ),
          ]),
        )),
      if (a.docs.isNotEmpty && widget.facts != null && _docsFor(a).isEmpty && _restitutionBlocked != null)
        _gap(InformationCard(
            color: AppColors.surfaceWarm,
            child: Text(_restitutionBlocked!, style: const TextStyle(fontSize: 15, height: 1.55)))),
      if (_docsFor(a).isNotEmpty && widget.facts != null)
        _gap(PrimaryButton(
          label: '${_docsFor(a).first.label} 초안 만들기 ›',
          icon: Icons.edit_note_rounded,
          onPressed: () => pxPush(
              context,
              (_) => DocDraftScreen(
                  facts: widget.facts!.withStage(_picked!.stage),
                  notice: _picked == Outcome.policeNoReferral,
                  initial: _docsFor(a).first)),
        )),
      _gap(SecondaryButton(
        label: next == null ? '상담으로 돌아가기' : '"${next.label}" 단계로 상담 이어가기',
        onPressed: () => Navigator.of(context).pop(FollowupResult(_picked!, next)),
      )),
      _gap(HelpAgencies(stage: next ?? widget.stage)),
      _gap(Text(a.disclaimer,
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.5))),
      TextButton(onPressed: () => setState(() => _picked = null), child: const Text('다른 결과 고르기')),
    ];
  }

  Widget _box(String title, List<Widget> children, {Color color = AppColors.surface}) => InformationCard(
        color: color,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          const SizedBox(height: 4),
          ...children,
        ]),
      );
}
