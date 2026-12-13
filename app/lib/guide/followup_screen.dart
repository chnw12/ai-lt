// 결과별 후속 안내 (5주차). 통지서·판결 결과를 고르면 다음에 할 일·기한·근거를 보여준다.
// 서버 /followup 은 AI 를 쓰지 않아 빠르고, 사건 내용을 보내지 않는다(결과 이름만 보냄).
// 이 파일을 빼려면: 이 파일과 상담 화면의 _openFollowup 만 지우고 "통지서를 받았어요" 버튼을 되돌리면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../data/models.dart';
import '../docs/doc_templates.dart';
import '../screens/doc_draft_screen.dart';
import '../ui/pixel.dart';
import 'case_progress.dart';
import 'guide_api.dart';
import 'help_agencies.dart';
import 'status_read_screen.dart';

/// 상담 화면으로 돌려주는 값: 다음 단계로 이어서 상담할지
class FollowupResult {
  FollowupResult(this.outcome, this.nextStage, {this.progress});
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
  const FollowupScreen({super.key, required this.stage, this.api, this.facts, this.initial});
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
        backgroundColor: Px.paper,
        appBar: AppBar(title: Text(_picked == null ? '받은 결과 고르기' : _picked!.label)),
        // 아래 버튼이 폰 내비게이션 바에 가리지 않게 (12/3 폰 테스트)
        body: SafeArea(
          top: false,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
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

  List<Widget> _pick() => [
        const Text('통지서나 판결에서 받은 결과를 골라 주세요.\n이름을 몰라도 아래 설명이 맞는 것을 고르면 돼요.',
            style: TextStyle(fontSize: 15, height: 1.6)),
        const SizedBox(height: 12),
        for (final o in outcomesFor(widget.stage))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: PixelButton(
              onTap: () => _load(o),
              minHeight: 56,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(o.label, style: const TextStyle(fontFamily: Px.title, fontSize: 19)),
                Text(o.plain, style: const TextStyle(fontSize: 12, color: Px.sub)),
              ]),
            ),
          ),
        const SizedBox(height: 4),
        PixelButton(
          onTap: _readScreen,
          color: Px.sand,
          minHeight: 56,
          child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('내 사건 조회 열기', style: TextStyle(fontFamily: Px.title, fontSize: 19)),
            Text('조회 사이트에서 사건번호로 조회하면 앱이 결과를 찾아 줘요',
                style: TextStyle(fontSize: 12, color: Px.sub)),
          ]),
        ),
        const SizedBox(height: 10),
        const Text('잘 모르겠으면 상담으로 돌아가 통지서 문구를 그대로 적어 주세요.',
            style: TextStyle(fontSize: 12, color: Px.sub)),
      ];

  List<Widget> _result() {
    if (_loading) {
      return const [
        SizedBox(height: 40),
        Center(child: PixelDots(size: 22)),
        SizedBox(height: 10),
        Center(child: Text('법제처에서 관련 조문을 찾는 중이에요', style: TextStyle(color: Px.sub))),
      ];
    }
    if (_error != null) {
      return [
        Text(_error!, style: const TextStyle(color: Px.red, fontSize: 14, height: 1.5)),
        const SizedBox(height: 12),
        PixelButton(
          onTap: () => _load(_picked!),
          color: Px.blue,
          alignment: Alignment.center,
          child: const Text('다시 시도',
              style: TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
        ),
        TextButton(onPressed: () => setState(() => _picked = null), child: const Text('다른 결과 고르기')),
      ];
    }
    final a = _ans;
    if (a == null) return const [];
    final next = a.nextStage == null ? null : CaseStage.fromName(a.nextStage!);
    return [
      Row(children: [
        const Text('받은 결과', style: TextStyle(fontSize: 12, color: Px.sub)),
        const SizedBox(width: 8),
        Flexible(child: PixelTag(a.label, size: 18)),
      ]),
      const SizedBox(height: 10),
      _box('무슨 뜻인가요?', [Text(a.means, style: const TextStyle(fontSize: 15, height: 1.6))]),
      const SizedBox(height: 10),
      _box('지금 할 일', [
        for (var i = 0; i < a.todo.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child:
                Text('${i + 1}. ${a.todo[i]}', style: const TextStyle(fontSize: 14, height: 1.5)),
          ),
      ]),
      const SizedBox(height: 10),
      for (final d in a.deadlines)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration:
              BoxDecoration(color: Colors.white, border: Border.all(color: Px.red, width: 2)),
          child: Row(children: [
            Expanded(
                child: Text('${d.name} 기한',
                    style:
                        const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Px.red))),
            Text(d.value, style: const TextStyle(fontSize: 13, color: Px.red)),
          ]),
        ),
      if (a.deadlines.isNotEmpty)
        const Text('기한은 통지서를 받은 날부터 세는 경우가 많아요. 받은 날짜를 꼭 적어 두세요.',
            style: TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
      if (a.deadlines.isEmpty)
        Text(
            a.lookupFailed
                ? '법령 조회에 실패해 기한을 표시하지 않았어요. 통지서에 적힌 기한을 먼저 확인해 주세요.'
                : (a.note.isNotEmpty ? a.note : '법령에서 확인된 기한이 없어 표시하지 않아요. 통지서에 적힌 기한을 확인해 주세요.'),
            style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
      if (a.citations.isNotEmpty) ...[
        const SizedBox(height: 8),
        const Text('근거 (법제처에서 조회한 조문)',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Px.sub)),
        for (final c in a.citations)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('· ${c.title}: "${c.quote}"',
                style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
          ),
      ],
      const SizedBox(height: 12),
      if (a.docs.isNotEmpty && widget.facts != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: PixelButton(
            onTap: () => pxPush(
                context,
                (_) => DocDraftScreen(
                    facts: widget.facts!.withStage(_picked!.stage),
                    notice: _picked == Outcome.policeNoReferral,
                    initial: DocKind.values.byName(a.docs.first))),
            color: Px.blue,
            minHeight: 52,
            child: Text('${DocKind.values.byName(a.docs.first).label} 초안 만들기 ›',
                style: const TextStyle(fontFamily: Px.title, fontSize: 18, color: Colors.white)),
          ),
        ),
      PixelButton(
        onTap: () => Navigator.of(context).pop(FollowupResult(_picked!, next)),
        minHeight: 48,
        alignment: Alignment.center,
        child: Text(next == null ? '상담으로 돌아가기' : '"${next.label}" 단계로 상담 이어가기',
            style: const TextStyle(fontFamily: Px.title, fontSize: 18)),
      ),
      const SizedBox(height: 12),
      HelpAgencies(stage: next ?? widget.stage),
      const SizedBox(height: 10),
      Container(
        color: Px.sand,
        padding: const EdgeInsets.all(10),
        child: Text(a.disclaimer, style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5)),
      ),
      TextButton(onPressed: () => setState(() => _picked = null), child: const Text('다른 결과 고르기')),
    ];
  }

  Widget _box(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontFamily: Px.title, fontSize: 18)),
          const SizedBox(height: 4),
          ...children,
        ]),
      );
}
