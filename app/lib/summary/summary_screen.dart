// 상담 결과 요약 화면 + PDF 저장 (5주차).
// 한 장에: 지금 위치 · 지금 할 일 · 기한 · 근거 · 유형별 먼저 챙길 것 · 내 사건 기록 · 도움받을 곳.
// PDF 에는 이름·전화번호·계좌를 가린 글만 담는다(공유될 수 있으니까).
// 이 파일을 빼려면: 이 파일과 상담 답변의 "요약 보기·PDF 저장" 버튼만 지우면 된다.
import 'package:flutter/material.dart';

import '../counsel/counsel_api.dart';
import '../counsel/redactor.dart';
import '../docs/doc_templates.dart';
import '../guide/help_agencies.dart';
import '../ui/pixel.dart';
import 'pdf_export.dart';

/// 화면과 PDF 가 같은 내용을 쓰도록 요약을 한 번만 만든다.
List<PdfSection> summarySections(CounselAnswer a, DocFacts f) {
  final r = Redactor();
  String m(String s) => r.redact(s).text;
  String d(DateTime t) => '${t.year}.${t.month}.${t.day}';
  final past = f.timeline.where((t) => !t.planned).toList();
  final planned = f.timeline.where((t) => t.planned).toList();
  return [
    PdfSection('지금 위치', [a.stageLabel + (a.fraudLabel == null ? '' : ' · ${a.fraudLabel}')]),
    PdfSection('상담사 답변', [m(a.reply)]),
    PdfSection('지금 할 일', [for (var i = 0; i < a.todo.length; i++) '${i + 1}. ${m(a.todo[i])}']),
    if (a.deadlines.isNotEmpty)
      PdfSection('기한 (법제처 조문에서 확인된 것만)', [for (final x in a.deadlines) '${x.name}: ${x.value}'],
          boxed: true),
    if (a.typeTips.isNotEmpty)
      PdfSection(a.tipsByAi ? '먼저 챙길 것 (AI가 정리한 안내, 참고용)' : '먼저 챙길 것',
          [for (final t in a.typeTips) '· $t']),
    if (a.typeHelp.isNotEmpty)
      PdfSection('이 유형에서 도움받을 곳', [for (final h in a.typeHelp) '· ${h.$1} ${h.$2} - ${h.$3}']),
    if (a.citations.isNotEmpty)
      PdfSection('근거 조문', [for (final c in a.citations) '· ${c.title}: "${c.quote}"']),
    if (f.amount != null || past.isNotEmpty || f.evidence.isNotEmpty)
      PdfSection('내 사건 기록', [
        if (f.amount != null) '피해 금액: ${won(f.amount!)}',
        for (final t in past) '· ${t.date == null ? '' : '${d(t.date!)} '}${m(t.content)}',
        for (final t in planned) '· (예정) ${t.date == null ? '' : '${d(t.date!)} '}${m(t.content)}',
        if (f.evidence.isNotEmpty)
          '증거: ${f.evidence.map((e) => '${m(e.label)}${e.have ? '' : '(아직 없음)'}').join(', ')}',
      ]),
    PdfSection('무료로 도움받을 곳', [
      for (final g in agenciesFor(f.stage)) '· ${g.name} ${g.contact} - ${g.what}',
    ]),
    PdfSection('', [a.disclaimer]),
  ];
}

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key, required this.answer, required this.facts, this.share});
  final CounselAnswer answer;
  final DocFacts facts;
  final Future<void> Function(List<int> bytes, String name)? share; // 테스트용

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  bool _saving = false;

  Future<void> _savePdf(List<PdfSection> sections) async {
    setState(() => _saving = true);
    try {
      final bytes = await buildPdf(
        font: await loadPdfFont(),
        title: '상담 요약',
        subtitle: '만든 날 ${DateTime.now().toString().substring(0, 16)} · 이름·번호·계좌는 가린 채로 담았어요',
        sections: sections,
        footer: 'AI 변호인단 · 절차 정보 안내이며 법률 자문이 아닙니다',
      );
      final name = pdfFileName('상담요약');
      if (widget.share != null) {
        await widget.share!(bytes, name);
      } else {
        await sharePdf(bytes, name);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF를 만들지 못했어요. 다시 시도해 주세요. ($e)')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = summarySections(widget.answer, widget.facts);
    return Scaffold(
      backgroundColor: Px.paper,
      appBar: AppBar(title: const Text('상담 요약')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), children: [
        const Text('오늘 상담에서 정리한 내용을 한 장에 모았어요.\n경찰서·법원에 갈 때 이 화면이나 PDF를 보여 주면 설명하기 쉬워요.',
            style: TextStyle(fontSize: 14, height: 1.6)),
        const SizedBox(height: 12),
        for (final s in sections)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
                color: s.heading.isEmpty ? Px.sand : Colors.white,
                border: Border.all(color: s.boxed ? Px.red : Px.ink, width: 2)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (s.heading.isNotEmpty)
                Text(s.heading,
                    style: TextStyle(
                        fontFamily: Px.title, fontSize: 18, color: s.boxed ? Px.red : Px.ink)),
              for (final l in s.lines)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(l,
                      style: TextStyle(
                          fontSize: s.heading.isEmpty ? 12 : 14,
                          height: 1.5,
                          color: s.boxed ? Px.red : (s.heading.isEmpty ? Px.sub : Px.ink))),
                ),
            ]),
          ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
              color: Colors.white, border: Border(top: BorderSide(color: Px.ink, width: 3))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PixelButton(
                  onTap: _saving ? null : () => _savePdf(sections),
                  color: Px.blue,
                  minHeight: 50,
                  alignment: Alignment.center,
                  child: Text(_saving ? 'PDF 만드는 중...' : 'PDF로 저장하기',
                      style:
                          const TextStyle(fontFamily: Px.title, fontSize: 19, color: Colors.white)),
                ),
              ]),
        ),
      ),
    );
  }
}
