import 'package:flutter/material.dart';

import '../ui/pixel.dart';

/// 교차검토 결과 (5주차). 다른 회사 AI 가 답을 조문과 대조한 결과.
/// 서버가 검토를 안 하면(꺼짐) null 이거나 status == 'off'.
class ReviewNote {
  ReviewNote(this.sentence, this.typeLabel, this.articleTitle, this.fix, this.pending);
  final String sentence;
  final String typeLabel;
  final String? articleTitle;
  final String fix;
  final bool pending; // 근거 조문이 확인 안 돼 '검토 보류'
}

class ReviewInfo {
  ReviewInfo(this.status, this.reviewer, this.notes, this.reason);
  final String status; // passed | flagged | pending | skipped | partial | off
  final String reviewer;
  final List<ReviewNote> notes;
  final String reason;

  static ReviewInfo? fromJson(Object? j) {
    if (j is! Map<String, dynamic>) return null;
    final status = (j['status'] as String?) ?? 'off';
    if (status == 'off') return null;
    return ReviewInfo(
      status,
      (j['reviewer'] as String?) ?? '',
      [
        for (final n in (j['notes'] as List?) ?? const [])
          ReviewNote(
            n['sentence'] as String,
            (n['type_label'] as String?) ?? '확인 필요',
            n['article_title'] as String?,
            n['fix'] as String,
            n['status'] == 'pending',
          )
      ],
      (j['reason'] as String?) ?? '',
    );
  }
}

/// 답 아래에 붙는 교차검토 칸. 답을 가리지 않고, 확인할 문장만 보여준다.
class ReviewBox extends StatelessWidget {
  const ReviewBox(this.review, {super.key});
  final ReviewInfo review;

  @override
  Widget build(BuildContext context) {
    final r = review;
    if (r.status == 'skipped') {
      return Text('추가 AI 검토 생략 · ${r.reason}', style: const TextStyle(fontSize: 12, color: Px.sub));
    }
    if (r.status == 'passed') {
      return Text('✓ 교차검토: 다른 AI가 조문과 대조했고, 고칠 문장이 없었어요.',
          style: const TextStyle(fontSize: 12, color: Px.green, height: 1.5));
    }
    if (r.status == 'pending') {
      return Text('검토 보류: ${r.reason.isEmpty ? '다른 AI 검토를 이번에는 못 했어요' : r.reason}. 답은 규칙 검사만 거쳤어요.',
          style: const TextStyle(fontSize: 12, color: Px.sub, height: 1.5));
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(color: Px.warn, border: Border.all(color: Px.ink, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('교차검토: 확인이 필요한 문장',
            style: TextStyle(fontFamily: Px.title, fontSize: 17)),
        const Text('다른 AI가 조문과 대조해 표시했어요. 고친 문장을 참고해 주세요.',
            style: TextStyle(fontSize: 11, color: Px.sub, height: 1.4)),
        for (final n in r.notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${n.pending ? '검토 보류' : n.typeLabel}${n.articleTitle != null ? ' · ${n.articleTitle}' : ''}',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.bold, color: n.pending ? Px.sub : Px.red)),
              Text('“${n.sentence}”',
                  style: const TextStyle(fontSize: 13, height: 1.5, color: Px.sub)),
              Text('→ ${n.fix}', style: const TextStyle(fontSize: 13, height: 1.5)),
            ]),
          ),
      ]),
    );
  }
}
