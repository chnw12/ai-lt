import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../counsel/counsel_api.dart';
import '../counsel/redactor.dart';
import '../docs/doc_templates.dart';
import '../docs/draft_store.dart';
import '../widgets/send_preview.dart';
import '../guide/guide_api.dart';
import '../summary/pdf_export.dart';
import '../theme/app_colors.dart';
import '../ui/pixel.dart';
import '../widgets/app_buttons.dart';
import '../widgets/info_widgets.dart';
import '../widgets/step_indicator.dart';

/// 서류 초안 만들기 (목업 7번, Doc-Draft.dc.html)
/// ① 서류 고르기 → ② 상담에서 가져온 내용 확인 + 못 들은 것만 질문 → ③ 초안 → 완료
/// 처음엔 기기 안에서 양식 틀만 채운다. 5주차: 사용자가 원하면 "AI로 문장 다듬기"(서버 /draft)와 PDF 저장.
class DocDraftScreen extends StatefulWidget {
  const DocDraftScreen(
      {super.key,
      required this.facts,
      this.notice = false,
      this.initial,
      this.api,
      this.share,
      this.store,
      this.caseId,
      this.resume});
  final DocFacts facts;
  final GuideApi? api; // 5주차: AI 문장 다듬기
  final Future<void> Function(List<int> bytes, String name)? share; // 테스트용
  final bool notice; // 불송치 등 통지서를 받은 상태
  final DocKind? initial;
  final DraftStore? store; // 서류함 (없으면 저장 버튼이 안 보인다)
  final int? caseId;
  final SavedDraft? resume; // 서류함에서 다시 연 서류

  @override
  State<DocDraftScreen> createState() => _DocDraftScreenState();
}

enum _S { pick, fill, draft, done }

class _DocDraftScreenState extends State<DocDraftScreen> {
  _S _step = _S.pick;
  DocKind _doc = DocKind.statement;
  late String? _procedure = widget.facts.procedure; // 민사/형사 (유형상 헷갈릴 때 사용자가 고른다)
  String? _civilSuit; // 배상명령: 같은 피해 민사소송 확인 답 ('no' | 'yes' | 'unsure')

  /// 배상명령 신청서를 만들기 전에 막아야 하는 사유. null 이면 진행해도 된다.
  String? get _restitutionStop {
    final known = widget.facts.blocked[DocKind.restitution];
    if (known != null) return known;
    return switch (_civilSuit) {
      'yes' => '같은 피해로 민사 손해배상 소송이 법원에 진행 중이면 배상명령은 신청할 수 없어요. '
          '진행 중인 민사소송에서 배상을 구하시고, 자세한 것은 법원 민원실이나 대한법률구조공단(132)에 확인하세요.',
      'unsure' => '같은 피해로 진행 중인 민사소송이 있는지 먼저 확인해 주세요. 진행 중이면 배상명령은 신청할 수 없어요. '
          '법원 민원실이나 대한법률구조공단(132)에 물어볼 수 있어요.',
      _ => null,
    };
  }

  bool get _restitutionGate =>
      _step == _S.fill && _doc == DocKind.restitution && (_civilSuit != 'no' || _restitutionStop != null);
  final Map<String, List<String>> _ans = {};
  bool _editing = false;
  bool _edited = false;
  bool _checked = false;
  bool _showWhy = false;
  bool _copied = false;
  final _text = TextEditingController();
  bool _aiBusy = false;
  bool _aiUsed = false;
  String? _aiNote;
  String? _beforePolish; // 다듬기 직전 글 (되돌리기용)
  int? _savedId; // 서류함에 저장된 id
  bool _dirty = false; // 저장 뒤 고친 곳이 있음

  @override
  void initState() {
    super.initState();
    final r = widget.resume;
    if (r != null) {
      _doc = r.kind;
      _step = _S.draft;
      _text.text = r.body;
      _edited = true;
      _aiUsed = r.aiUsed;
      _savedId = r.id;
    } else if (widget.initial != null) {
      _doc = widget.initial!;
      _step = _S.fill;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  List<DocPara> get _paras => buildDraft(_doc, widget.facts, _ans);

  void _make() => setState(() {
        _aiUsed = false;
        _aiNote = null;
        _beforePolish = null;
        _step = _S.draft;
        _editing = false;
        _edited = false;
        _checked = false;
        _text.text = draftPlainText(_doc, _paras);
      });

  /// 서류함(폰 안 암호화 DB)에 저장. 이미 저장한 서류면 덮어쓴다.
  Future<void> _save() async {
    final store = widget.store;
    if (store == null) return;
    try {
      final id = await store.save(SavedDraft(
          id: _savedId, caseId: widget.caseId, kind: _doc, body: _text.text, aiUsed: _aiUsed));
      if (!mounted) return;
      setState(() {
        _savedId = id;
        _dirty = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('서류함에 저장했어요. 폰 안에 암호화되어 보관돼요.')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('저장하지 못했어요. 다시 해 주세요.')));
      }
    }
  }

  void _back() => setState(() {
        _savedId = null;
        _dirty = false;
        _step = _S.pick;
        _ans.clear();
        _editing = false;
        _edited = false;
        _checked = false;
      });

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text.text));
    if (!mounted) return;
    // 복사해도 이 화면에 남는다 (12/3 폰 테스트: 복사하면 완료 화면으로 넘어가 PDF 를 못 받음)
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('글을 복사했어요. 메모장이나 한글 문서에 붙여 넣으면 돼요. PDF도 이어서 받을 수 있어요.')));
  }

  /// 5주차: 지금 글(고친 글 포함)을 PDF 로. 노란 칸 [ ] 은 그대로 남는다.
  Future<void> _pdf() async {
    final lines = _text.text.split('\n');
    final body = lines.skip(1).join('\n').trim().split(RegExp(r'\n\s*\n'));
    try {
      final bytes = await buildPdf(
        font: await loadPdfFont(),
        title: _doc.title,
        document: true,
        sections: [PdfSection('', body)],
      );
      final name = pdfFileName(_doc.label.split(' ').first);
      if (widget.share != null) {
        await widget.share!(bytes, name);
      } else {
        await sharePdf(bytes, name);
      }
      if (mounted) setState(() => _step = _S.done);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('PDF를 만들지 못했어요. "글 복사"로 옮겨 써 주세요. ($e)')));
    }
  }

  /// 5주차: AI 에 보낼 재료 (기기에서 먼저 가림). 이름·사건번호는 보내지 않는다.
  List<String> _aiFacts() {
    final r = Redactor();
    final f = widget.facts;
    String d(DateTime t) => '${t.year}-${t.month}-${t.day}';
    return [
      for (final t in f.timeline.where((t) => !t.planned))
        r.redact('${t.date == null ? '' : '${d(t.date!)} '}${t.content}').text,
      if (f.timeline.isEmpty && f.summary.trim().isNotEmpty) r.redact(f.summary).text,
      for (final x in f.saidInCounsel) r.redact(x).text,
      for (final e in _ans.entries)
        for (final v in e.value) '질문 답: $v',
      if (f.evidence.isNotEmpty)
        '증거: ${f.evidence.map((e) => r.redact(e.label).text + (e.have ? '' : '(아직 없음)')).join(', ')}',
    ].where((x) => x.trim().isNotEmpty).take(40).toList();
  }

  Future<void> _polish() async {
    final facts = _aiFacts();
    if (facts.isEmpty) {
      setState(() => _aiNote = '보낼 내용이 없어요. 상담에서 이야기하거나 사건 기록을 먼저 적어 주세요.');
      return;
    }
    final shown = await confirmSend(context, facts.map((f) => f.replaceAll('\n', ' ')).join('\n'));
    if (shown == null || !mounted) return;
    final sending = shown.split('\n').where((x) => x.trim().isNotEmpty).take(40).toList();
    setState(() {
      _aiBusy = true;
      _aiNote = null;
    });
    try {
      final res = await (widget.api ?? GuideApi())
          .draft(_doc.name, sending, amount: widget.facts.amount);
      final paras = _paras;
      final headN = _doc == DocKind.statement ? 2 : 3;
      final head = paras.take(headN).map((p) => p.plain);
      final end = paras.skip(paras.length - 2).map((p) => p.plain);
      final extra = _doc == DocKind.plea ? ['존경하는 재판장님께'] : const <String>[];
      if (!mounted) return;
      if (res.paragraphs.every((x) => x.trim().isEmpty)) {
        setState(() => _aiNote = 'AI가 빈 답을 보냈어요. 쓰던 글은 그대로 뒀어요.');
        return;
      }
      setState(() {
        _beforePolish = _text.text;
        _text.text = '${_doc.title}\n\n${[...head, ...extra, ...res.paragraphs, ...end].join('\n\n')}';
        _edited = true;
        _dirty = true;
        _aiUsed = true;
        _checked = false;
        _aiNote = [
          'AI가 문장을 다듬었어요. 상담·기록에 없던 내용이 들어갔는지 꼭 읽어 보세요.',
          ...res.notes,
        ].join('\n');
      });
    } on CounselApiException catch (e) {
      if (mounted) setState(() => _aiNote = '${e.message}\n쓰던 글은 그대로 뒀어요.');
    } catch (_) {
      if (mounted) setState(() => _aiNote = 'AI 다듬기에 실패했어요. 쓰던 글은 그대로 뒀어요.');
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// 고친 글이 저장되지 않은 채 나가려 하면 한 번 물어본다
  bool get _unsaved => _step == _S.draft && _edited && (_savedId == null || _dirty);

  Future<void> _confirmLeave() async {
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('나가면 고친 내용이 사라져요'),
        content: Text(widget.store == null ? '이 서류는 아직 저장되지 않았어요.' : '서류함에 저장해 두면 나중에 다시 열 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'stay'), child: const Text('계속 쓰기')),
          if (widget.store != null)
            TextButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('저장하고 나가기')),
          TextButton(onPressed: () => Navigator.pop(c, 'leave'), child: const Text('그냥 나가기')),
        ],
      ),
    );
    if (!mounted) return;
    if (r == 'save') await _save();
    if (!mounted) return;
    if (r == 'leave' || (r == 'save' && !_dirty)) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_unsaved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(_step == _S.pick ? '서류 초안 만들기' : _doc.label),
      ),
      body: Column(children: [
        if (_step != _S.done)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
            child: StepIndicator(current: switch (_step) { _S.pick => 0, _S.fill => 1, _ => 2 }),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            children: [
              PixelPopIn(
                key: ValueKey(_step),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: switch (_step) {
                    _S.pick => _pick(),
                    _S.fill => _restitutionGate ? _restitutionCheck() : _fill(),
                    _S.draft => _draft(),
                    _S.done => _done(),
                  },
                ),
              ),
            ],
          ),
        ),
        _bottom(),
      ]),
    ));
  }

  /// 받침이 있으면 '이라', 없으면 '라' (재판 중 → 이라, 통지서를 받은 상태 → 라)
  static String _iRa(String s) {
    final c = s.runes.isEmpty ? 0 : s.runes.last;
    final hasBatchim = c >= 0xAC00 && c <= 0xD7A3 && (c - 0xAC00) % 28 != 0;
    return hasBatchim ? '이라' : '라';
  }

  // ① 고르기
  List<Widget> _pick() {
    final reco = recommendDocs(widget.facts.stage,
        notice: widget.notice, fraudType: widget.facts.fraudType, procedure: _procedure);
    final rec = reco.docs.difference(widget.facts.blocked.keys.toSet());
    if (reco.ask) return _askProcedure();
    if (_procedure == 'civil' && rec.isEmpty) return _civilNote();
    final order = [
      ...DocKind.values.where(rec.contains),
      ...DocKind.values.where((k) => !rec.contains(k))
    ];
    return [
      Text.rich(
        TextSpan(children: [
          const TextSpan(text: '상담에서 말씀하신 내용으로 서류 초안을 만들어 드려요.\n지금은 '),
          TextSpan(
              text: widget.notice ? '통지서를 받은 상태' : widget.facts.stage.label,
              style: const TextStyle(fontWeight: FontWeight.bold)),
          TextSpan(text: '${_iRa(widget.notice ? '통지서를 받은 상태' : widget.facts.stage.label)} 맨 위 서류를 먼저 추천해요.'),
        ]),
        style: const TextStyle(fontSize: 15, height: 1.6),
      ),
      const SizedBox(height: 12),
      for (final k in order)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: PixelButton(
            onTap: () => setState(() {
              _doc = k;
              _civilSuit = null;
              _ans.clear();
              _step = _S.fill;
            }),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text(k.label,
                        style: const TextStyle(fontFamily: Px.title, fontSize: 20, color: Px.ink))),
                if (rec.contains(k)) const StatusBadge('지금 단계 추천'),
              ]),
              const SizedBox(height: 4),
              Text(k.when, style: const TextStyle(fontSize: 13, color: Px.sub, height: 1.5)),
            ]),
          ),
        ),
      _note('고소장처럼 법적 판단이 많이 들어가는 서류는 만들지 않아요. 고소는 경찰서 민원실 안내를 따르거나 '
          '대한법률구조공단(132)에 물어보세요.'),
    ];
  }

  List<Widget> _restitutionCheck() {
    final stop = _restitutionStop;
    if (stop != null) {
      return [
        const Text('배상명령 신청서는 지금 만들지 않아요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text(stop, style: const TextStyle(fontSize: 15, height: 1.6)),
        const SizedBox(height: 14),
        SecondaryButton(label: '다른 서류 보기', onPressed: () => setState(() {
              _civilSuit = null;
              _back();
            })),
      ];
    }
    return [
      const Text('만들기 전에 하나만 확인할게요.\n같은 피해(같은 돈)를 돌려 달라는 민사소송이나 지급명령이 법원에 진행 중인가요?',
          style: TextStyle(fontSize: 15, height: 1.6)),
      const SizedBox(height: 12),
      for (final (v, t) in const [
        ('no', '아니요 (없거나, 준비만 하고 있거나, 다른 피해예요)'),
        ('yes', '네, 같은 피해로 진행 중이에요'),
        ('unsure', '잘 모르겠어요'),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: PixelButton(
            onTap: () => setState(() => _civilSuit = v),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Text(t, style: const TextStyle(fontSize: 15, height: 1.5)),
          ),
        ),
    ];
  }

  /// 민사인지 형사인지 모를 때: 서류를 정하기 전에 먼저 묻는다 (유형만으로 단정하지 않는다)
  List<Widget> _askProcedure() => [
        const Text('어떤 절차로 진행 중인가요?\n민사와 형사는 필요한 서류가 달라서 먼저 여쭤봐요.',
            style: TextStyle(fontSize: 15, height: 1.6)),
        const SizedBox(height: 12),
        for (final (v, t, d) in const [
          ('civil', '민사 (돈 돌려받는 소송·지급명령)', '상대에게 빌려준 돈·보증금을 돌려 달라고 법원에 신청하는 절차'),
          ('criminal', '형사 (경찰 고소·형사재판)', '사기 혐의로 고소했거나 형사재판 중인 절차'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: PixelButton(
              onTap: () => setState(() => _procedure = v),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: const TextStyle(fontFamily: Px.title, fontSize: 18, color: Px.ink)),
                const SizedBox(height: 4),
                Text(d, style: const TextStyle(fontSize: 13, color: Px.sub, height: 1.5)),
              ]),
            ),
          ),
        _note('잘 모르겠다면 지금은 서류를 정하지 않아도 돼요. 상담에서 지급명령·소송 같은 절차를 먼저 확인해 보세요.'),
      ];

  List<Widget> _civilNote() => [
        const Text('민사 절차에는 이 앱이 만드는 서류 초안이 없어요.\n탄원서·배상명령 신청서는 형사재판에서만 쓰는 서류예요.',
            style: TextStyle(fontSize: 15, height: 1.6)),
        const SizedBox(height: 12),
        _note('지급명령·소액 소송·강제집행은 상담 답변의 안내를 따르고, 신청서는 법원 전자소송(ecfs.scourt.go.kr)에서 작성해요. '
            '대한법률구조공단(132)에서 무료 상담도 받을 수 있어요.'),
        TextButton(
            onPressed: () => setState(() => _procedure = 'criminal'),
            child: const Text('형사 고소·재판도 함께 하고 있어요')),
      ];

  // ② 확인 + 질문
  List<Widget> _fill() {
    final qs = questionsFor(_doc, amount: widget.facts.amount);
    return [
      _section('상담에서 가져온 내용', [
        for (final (k, v) in widget.facts.overview)
          Container(
            padding: const EdgeInsets.only(bottom: 4, top: 4),
            decoration:
                const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFC9C3B5)))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Flexible(
                  flex: 2,
                  child: Text('✓ $k', style: const TextStyle(fontSize: 13, color: Px.sub))),
              const SizedBox(width: 10),
              Expanded(
                  flex: 3,
                  child: Text(v,
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
            ]),
          ),
        const SizedBox(height: 6),
        const Text('이름·사건번호·연락처는 넣지 않고, 초안에 노란 빈칸으로 남겨 둬요. 직접 채워 주세요.',
            style: TextStyle(fontSize: 12, color: Px.sub)),
      ]),
      const SizedBox(height: 12),
      for (final q in qs) ...[
        _question(q),
        const SizedBox(height: 12),
      ],
      const Text('모르는 건 비워 둬도 돼요. 초안에 노란 빈칸으로 남겨 둘게요.',
          style: TextStyle(fontSize: 12, color: Px.sub)),
    ];
  }

  Widget _question(DocQuestion q) {
    final picked = _ans[q.id] ?? const <String>[];
    final answered = picked.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: Colors.white, border: Border.all(color: answered ? Px.ink : Px.red, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(answered ? '✓ 답했어요' : '상담에서 아직 못 들은 내용',
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.bold, color: answered ? Px.green : Px.red)),
        const SizedBox(height: 8),
        Text(q.q, style: const TextStyle(fontSize: 15, height: 1.5)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final o in q.options)
            _toggleChip(
                o,
                picked.contains(o),
                () => setState(() {
                      final list = [...picked];
                      if (list.contains(o)) {
                        list.remove(o);
                      } else {
                        if (!q.multi) list.clear();
                        list.add(o);
                      }
                      _ans[q.id] = list;
                    })),
        ]),
      ]),
    );
  }

  Widget _toggleChip(String label, bool on, VoidCallback onTap) => Semantics(
        selected: on,
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: on ? Px.ink : Colors.white, border: Border.all(color: Px.ink, width: 2)),
            child: Text(label, style: TextStyle(fontSize: 13, color: on ? Colors.white : Px.ink)),
          ),
        ),
      );

  // ③ 초안
  List<Widget> _draft() => [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
              color: AppColors.warning,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(12)),
          child: const Text.rich(
            TextSpan(children: [
              TextSpan(text: '상담 내용으로 만든 '),
              TextSpan(text: '초안', style: TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(text: '이에요. 내 서류이니 꼭 읽고 내 말로 고친 뒤 '),
              TextSpan(text: '직접', style: TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(text: ' 내 주세요. 결과를 보장하지 않아요.'),
            ]),
            style: TextStyle(fontSize: 12, height: 1.6),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 12, runSpacing: 4, children: [
          _legend('파란 줄', Px.chatLine, Px.blue, '상담·기록에서 가져온 말'),
          _legend('노란 칸', Px.fillIn, null, '직접 채울 곳'),
        ]),
        const SizedBox(height: 10),
        if (!_editing)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
            decoration: pxBox(border: 2, shadow: 3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_doc.title,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(fontSize: 20, letterSpacing: 6, fontWeight: FontWeight.bold)),
              const SizedBox(height: 14),
              if (_edited)
                Text.rich(TextSpan(children: _editedSpans()),
                    style: const TextStyle(fontSize: 13, height: 1.75, color: Px.ink))
              else
                for (final p in _paras)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text.rich(
                      TextSpan(children: [for (final s in p.segs) _span(s)]),
                      textAlign: p.right ? TextAlign.right : TextAlign.left,
                      style: const TextStyle(fontSize: 13, height: 1.75, color: Px.ink),
                    ),
                  ),
            ]),
          )
        else ...[
          const Text('직접 고치기 (내 말투로 바꿔도 좋아요)', style: TextStyle(fontSize: 12, color: Px.sub)),
          const SizedBox(height: 4),
          TextField(
            controller: _text,
            minLines: 14,
            maxLines: null,
            onChanged: (_) => setState(() {
              _edited = true;
              _dirty = true;
              _checked = false;
            }),
            style: const TextStyle(fontSize: 13, height: 1.7),
            decoration: const InputDecoration(
              filled: true,
              fillColor: Colors.white,
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.zero, borderSide: BorderSide(color: Px.ink, width: 3)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.zero,
                  borderSide: BorderSide(color: Px.blue, width: 3)),
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (!_editing)
          SecondaryButton(
              label: _aiBusy ? 'AI가 다듬는 중...' : (_aiUsed ? 'AI로 다시 다듬기' : 'AI로 문장 다듬기 (선택)'),
              icon: Icons.auto_fix_high_rounded,
              onPressed: _aiBusy ? null : _polish),
        if (_beforePolish != null && !_aiBusy)
          SecondaryButton(
              label: '다듬기 전 글로 되돌리기',
              icon: Icons.undo_rounded,
              onPressed: () => setState(() {
                    _text.text = _beforePolish!;
                    _beforePolish = null;
                    _dirty = true;
                    _checked = false;
                    _aiNote = '다듬기 전 글로 되돌렸어요.';
                  })),
        if (_aiNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_aiNote!, style: const TextStyle(fontSize: 12, color: Px.red, height: 1.5)),
          ),
        const SizedBox(height: 10),
        SecondaryButton(
            label: _editing ? '고치기 끝' : '직접 고치기',
            icon: Icons.edit_outlined,
            onPressed: () => setState(() => _editing = !_editing)),
        const SizedBox(height: 10),
        _expander('이 초안은 어떻게 만들었나요?', _showWhy, () => setState(() => _showWhy = !_showWhy)),
        if (_showWhy)
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              '· 상담에서 내가 적은 말과 "내 사건 기록"에 저장한 내용만 썼어요. 없는 사실은 넣지 않아요.\n'
              '· 처음 초안은 이 기기 안에서 양식 틀에 채웠어요. 서버나 AI로 보내지 않았어요.\n'
              '· "AI로 문장 다듬기"를 누르면 가린 재료만 보내고, 보낸 재료에 없던 숫자는 [확인 필요]로 바꿔요.\n'
              '· 기한은 넣지 않았어요. 기한은 상담 답변의 법령 조회 값으로 확인해 주세요.',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
          ),
      ];

  /// 고친 글·AI 글 보기: 맨 위 제목 줄은 빼고, [ ] 빈칸은 노란 칸으로
  List<InlineSpan> _editedSpans() {
    var t = _text.text;
    if (t.startsWith('${_doc.title}\n')) t = t.substring(_doc.title.length).trimLeft();
    final out = <InlineSpan>[];
    t.splitMapJoin(RegExp(r'\[[^\]\n]*\]'), onMatch: (m) {
      out.add(_span(Seg(m.group(0)!, SegKind.blank)));
      return '';
    }, onNonMatch: (x) {
      out.add(TextSpan(text: x));
      return '';
    });
    return out;
  }

  InlineSpan _span(Seg s) => switch (s.kind) {
        SegKind.plain => TextSpan(text: s.text),
        SegKind.chat => TextSpan(
            text: s.text,
            style: const TextStyle(
              backgroundColor: Px.chatLine,
              decoration: TextDecoration.underline,
              decorationColor: Px.blue,
              decorationThickness: 2,
            )),
        SegKind.blank => TextSpan(text: s.text, style: const TextStyle(backgroundColor: Px.fillIn)),
      };

  Widget _legend(String name, Color bg, Color? line, String what) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
              color: bg,
              border: line == null ? null : Border(bottom: BorderSide(color: line, width: 2))),
          child: Text(name, style: const TextStyle(fontSize: 12)),
        ),
        Flexible(child: Text(' $what', style: const TextStyle(fontSize: 12, color: Px.sub))),
      ]);

  // 완료
  List<Widget> _done() => [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: pxBox(shadow: 3),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_copied ? '${_doc.label} 글을 복사했어요' : '${_doc.label} 초안을 만들었어요',
                style: const TextStyle(fontFamily: Px.title, fontSize: 20)),
            const SizedBox(height: 6),
            Text(
                _copied
                    ? '메모장이나 한글 문서에 붙여 넣어 마무리해 주세요.'
                    : 'PDF는 고른 곳에 저장됐어요. 노란 칸은 인쇄한 뒤 손으로 채워도 돼요.',
                style: const TextStyle(fontSize: 13, color: Px.sub)),
            Text(
                _aiUsed
                    ? 'AI로 다듬을 때 가린 재료만 보냈고, 서버에는 남기지 않아요.'
                    : '원본은 이 기기 밖으로 나가지 않았어요.',
                style: const TextStyle(fontSize: 12, color: Px.sub)),
          ]),
        ),
        const SizedBox(height: 12),
        _section('내기 전에 확인', const [
          Text(
              '1. 노란 칸(이름·사건번호·날짜)을 다 채웠나요?\n'
              '2. 서명 또는 도장을 했나요?\n'
              '3. 사건번호를 적어 담당 기관(경찰서·검찰청·법원)에 직접 내요. 방문 또는 우편',
              style: TextStyle(fontSize: 13, height: 1.8)),
        ]),
        const SizedBox(height: 12),
        _note('내기 전에 전문가에게 보여 주고 싶다면 대한법률구조공단(132)에서 무료 상담을 받을 수 있어요.'),
      ];

  Widget _bottom() {
    final children = <Widget>[];
    if (_step == _S.fill) {
      children.add(PrimaryButton(label: '초안 만들기', onPressed: _make));
    }
    if (_step == _S.draft) {
      children.addAll([
        InkWell(
          onTap: () => setState(() => _checked = !_checked),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 32,
              height: 32,
              child: Checkbox(
                value: _checked,
                onChanged: (v) => setState(() => _checked = v ?? false),
              ),
            ),
            const SizedBox(width: 6),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('내가 직접 읽었고, 사실과 다른 부분은 고쳤어요',
                    style: TextStyle(fontSize: 14, height: 1.5)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        PrimaryButton(
            label: 'PDF로 내려받기',
            icon: Icons.picture_as_pdf_outlined,
            onPressed: _checked ? _pdf : null),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: SecondaryButton(label: '글 복사', onPressed: _checked ? _copy : null)),
          if (widget.store != null) ...[
            const SizedBox(width: 8),
            Expanded(
                child: SecondaryButton(
                    label: (_savedId != null && !_dirty) ? '저장됨' : '서류함 저장',
                    icon: Icons.inventory_2_outlined,
                    onPressed: (_savedId != null && !_dirty) ? null : _save)),
          ],
        ]),
      ]);
    }
    if (_step != _S.pick) {
      children.add(TextButton(
        onPressed: _back,
        child: Text(
            switch (_step) {
              _S.done => '다른 서류 만들기',
              _S.draft => '처음부터 다시 만들기',
              _ => '다른 서류 고르기',
            },
            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      ));
    } else {
      children.add(const Text('초안은 내가 고치고 직접 내는 서류예요 · 대신 제출하지 않아요',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)));
    }
    // 키보드가 올라와 글을 고치는 중에는 아래 막대를 접어 글 칸이 보이게 한다
    if (_step == _S.draft && MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    // 큰 글자·작은 폰에서도 막대가 화면을 다 먹지 않도록 높이를 제한하고 넘치면 스크롤
    final maxH = MediaQuery.sizeOf(context).height * 0.45;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
            color: AppColors.surface, border: Border(top: BorderSide(color: AppColors.divider))),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        constraints: BoxConstraints(maxHeight: maxH),
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Px.ink, width: 2)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontFamily: Px.title, fontSize: 18)),
          const SizedBox(height: 6),
          ...children,
        ]),
      );

  Widget _note(String t) => Container(
        color: Px.sand,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Text(t, style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.6)),
      );
}

/// "이 답은 어떻게 나왔나요? ▼" 같은 펼치기 버튼
Widget _expander(String label, bool open, VoidCallback onTap) => Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: Px.paper, border: Border.all(color: Px.ink, width: 2)),
          child: Text('$label ${open ? '▲' : '▼'}',
              style: const TextStyle(fontSize: 13, color: Px.ink)),
        ),
      ),
    );
