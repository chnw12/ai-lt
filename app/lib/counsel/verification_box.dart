import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../widgets/info_widgets.dart';

/// 검증 상태 네 가지. 값: done(완료) partial(일부 확인) failed(확인 실패) held(검토 보류) none(해당 없음)
class Verification {
  const Verification(this.law, this.lawCount, this.citation, this.review, this.overall,
      {this.failedQueries = const [], this.note = ''});
  final String law, citation, review, overall;
  final List<String> failedQueries; // 다시 조회할 수 있는 조문 (연결 실패)
  final String note;
  final int lawCount;

  /// 옛 서버(상태를 안 보냄)면 근거 수로만 판단한다: 근거 0개면 "완료"라고 하지 않는다
  factory Verification.from(Object? j, {required int citations, String? reviewStatus}) {
    if (j is Map<String, dynamic>) {
      return Verification(j['law'] as String? ?? 'none', j['law_count'] as int? ?? 0,
          j['citation'] as String? ?? 'none', j['review'] as String? ?? 'none', j['overall'] as String? ?? 'none',
          failedQueries: [...?(j['failed_queries'] as List?)?.cast<String>()], note: j['note'] as String? ?? '');
    }
    if (reviewStatus == 'skipped' && citations == 0) {
      return const Verification('none', 0, 'none', 'none', 'none');
    }
    final review = switch (reviewStatus) { 'passed' => 'done', 'flagged' || 'partial' => 'partial', 'pending' => 'held', _ => 'none' };
    final has = citations > 0;
    return Verification(has ? 'done' : 'failed', citations, has ? 'done' : 'failed', review,
        !has ? 'held' : (review == 'done' || review == 'none' ? 'done' : 'partial'));
  }

  bool get lawIncomplete => law == 'failed' || law == 'partial';

  /// (표시, 문구). ✓ 완료 · ⚠ 확인 필요 · － 보류·해당 없음
  List<(String, String)> get lines => [
        ('✓', 'AI 답변 생성 완료'),
        switch (law) {
          'done' => ('✓', '법령 원문 확인 $lawCount건'),
          'partial' => ('⚠', '법령 근거 일부 확인 ($lawCount건)'),
          'failed' => ('⚠', '법령 원문 확인 실패'),
          _ => ('－', '법령 근거 해당 없음'),
        },
        switch (citation) {
          'done' => ('✓', '인용 근거 검증 완료'),
          'partial' => ('⚠', '인용 근거 일부 확인'),
          'failed' => ('⚠', '확인된 인용 근거 없음'),
          'held' => ('－', '인용 근거 검증 보류'),
          _ => ('－', '인용 근거 해당 없음'),
        },
        switch (review) {
          'done' => ('✓', '추가 AI 검토 완료'),
          'partial' => ('⚠', '추가 AI 검토: 일부 확인 또는 확인 필요'),
          'held' => ('－', '추가 AI 검토 보류'),
          _ => ('－', '추가 AI 검토 해당 없음'),
        },
        if (overall == 'held') ('－', '전체 검증 보류'),
        if (overall == 'partial') ('⚠', '확인되지 않은 내용이 있어요'),
      ];
}

class VerificationBox extends StatelessWidget {
  const VerificationBox(this.v, {super.key, this.onRetry});
  final Verification v;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => InformationCard(
        color: v.overall == 'done' || v.overall == 'none' ? AppColors.surface : AppColors.warning,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (mark, text) in v.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text('$mark $text', style: const TextStyle(fontSize: 14, height: 1.5)),
            ),
          if (v.lawIncomplete) ...[
            const SizedBox(height: 6),
            const Text('현재 법령 정보를 확인하지 못했어요. 기한과 법률 근거는 다시 확인해 주세요.',
                style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.warningText)),
            if (onRetry != null && v.failedQueries.isNotEmpty)
              TextButton(onPressed: onRetry, child: const Text('법령 다시 확인하기')),
          ],
          if (v.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(v.note,
                  style: const TextStyle(fontSize: 14, height: 1.5, color: AppColors.warningText)),
            ),
        ]),
      );
}
