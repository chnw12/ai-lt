// 검증 상태 표시: 근거 0개·조회 실패면 완료라고 하지 않는다.
import 'package:ai_lt/counsel/verification_box.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String text(Verification v) => v.lines.map((l) => '${l.$1} ${l.$2}').join('\n');

  test('정상·일부·전체 실패·해당 없음', () {
    expect(text(const Verification('done', 2, 'done', 'done', 'done')), contains('✓ 법령 원문 확인 2건'));
    expect(text(const Verification('partial', 1, 'done', 'done', 'partial')), contains('확인되지 않은 내용'));
    final failed = text(const Verification('failed', 0, 'held', 'done', 'held'));
    expect(failed, allOf(contains('법령 원문 확인 실패'), contains('전체 검증 보류')));
    expect(text(const Verification('none', 0, 'none', 'none', 'none')), contains('해당 없음'));
  });

  test('옛 서버 응답: 근거 0개면 검토가 통과여도 보류', () {
    final v = Verification.from(null, citations: 0, reviewStatus: 'passed');
    expect(v.overall, 'held');
  });

  testWidgets('조회 실패면 안내와 다시 확인 버튼', (t) async {
    var pressed = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: VerificationBox(const Verification('failed', 0, 'held', 'held', 'held'), onRetry: () => pressed++))));
    expect(find.textContaining('현재 법령 정보를 확인하지 못했어요'), findsOneWidget);
    await t.tap(find.text('법령 다시 확인하기'));
    expect(pressed, 1);
  });
}
