// PDF 만들기·저장 (5주차). 상담 요약과 서류 초안을 PDF 로 만든다.
// PDF 는 기기 안에서 만들고, 공유 창에서 사용자가 저장할 곳(파일·드라이브 등)을 직접 고른다.
// 한글 글꼴은 앱에 들어 있는 DoHyeon 을 쓴다 (제목용 글꼴이라 본문이 다소 굵게 보임 → 6주차에 본문 글꼴 교체 검토).
// 이 파일을 빼려면: 이 파일, summary_screen.dart, pubspec 의 pdf·printing 을 지우면 된다.
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class PdfSection {
  const PdfSection(this.heading, this.lines, {this.boxed = false});
  final String heading;
  final List<String> lines;
  final bool boxed; // 기한처럼 눈에 띄게
}

/// DoHyeon 에 없는 글자(가운뎃점 등)를 있는 글자로 바꾼다. 안 바꾸면 PDF 에 네모로 나온다.
String pdfSafe(String s) =>
    s.replaceAll('·', '/').replaceAll('›', '>').replaceAll('…', '...').replaceAll('•', '-');

/// 글꼴 바이트를 받아 PDF 를 만든다 (테스트에서도 그대로 쓸 수 있게 순수 함수).
Future<Uint8List> buildPdf({
  required ByteData font,
  required String title,
  String? subtitle,
  required List<PdfSection> sections,
  String? footer,
  bool document = false, // 서류 초안이면 제목 가운데·넓은 줄 간격
}) async {
  final f = pw.Font.ttf(font);
  final doc = pw.Document(title: title, creator: 'AI 변호인단');
  final base = pw.TextStyle(font: f, fontSize: 11, lineSpacing: document ? 6 : 3);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(48, 48, 48, 48),
    theme: pw.ThemeData.withFont(base: f, bold: f),
    footer: footer == null
        ? null
        : (ctx) => pw.Text(pdfSafe('$footer   ${ctx.pageNumber}/${ctx.pagesCount}'),
            style: base.copyWith(fontSize: 8, color: PdfColors.grey700)),
    build: (ctx) => [
      pw.Text(pdfSafe(title),
          textAlign: document ? pw.TextAlign.center : pw.TextAlign.left,
          style: base.copyWith(fontSize: document ? 22 : 18, letterSpacing: document ? 6 : 0)),
      if (subtitle != null) ...[
        pw.SizedBox(height: 4),
        pw.Text(pdfSafe(subtitle), style: base.copyWith(fontSize: 9, color: PdfColors.grey700)),
      ],
      pw.SizedBox(height: 14),
      for (final s in sections) ...[
        if (s.heading.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8, bottom: 4),
            child: pw.Text(pdfSafe(s.heading), style: base.copyWith(fontSize: 13)),
          ),
        if (s.boxed)
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration:
                pw.BoxDecoration(border: pw.Border.all(color: PdfColors.red800, width: 1.2)),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              for (final l in s.lines) pw.Text(pdfSafe(l), style: base.copyWith(color: PdfColors.red800)),
            ]),
          )
        else
          for (final l in s.lines)
            pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 3), child: pw.Text(pdfSafe(l), style: base)),
      ],
    ],
  ));
  return doc.save();
}

Future<ByteData> loadPdfFont() => rootBundle.load('assets/fonts/DoHyeon-Regular.ttf');

/// 만든 PDF 를 공유 창으로 넘긴다 (파일 앱에 저장, 메신저로 보내기 등은 사용자가 고름)
Future<void> sharePdf(Uint8List bytes, String filename) =>
    Printing.sharePdf(bytes: bytes, filename: filename);

String pdfFileName(String what) {
  final d = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return 'AI변호인단_${what}_${d.year}${two(d.month)}${two(d.day)}.pdf';
}
