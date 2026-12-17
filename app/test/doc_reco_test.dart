// 서류 추천이 서버(counsel/doc_reco.py)와 같은지 골든 파일로 확인한다 (12/16).
// 골든 파일: ../server/tests/doc_reco_cases.json (서버 테스트가 같은 파일을 규칙에서 다시 만들어 비교한다).
import 'dart:convert';
import 'dart:io';

import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:ai_lt/screens/doc_draft_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final file = File('../server/tests/doc_reco_cases.json');

  test('골든 파일이 있다', () => expect(file.existsSync(), isTrue));

  test('앱 recommendDocs 가 서버 규칙(골든)과 모든 조합에서 같다', () {
    final cases = (jsonDecode(file.readAsStringSync()) as List).cast<Map<String, dynamic>>();
    expect(cases.length, 16 * 5 * 2 * 3); // 15개 유형 + 유형 모름(null)
    for (final c in cases) {
      final r = recommendDocs(CaseStage.values.byName(c['stage'] as String),
          notice: c['notice'] as bool, fraudType: c['type'] as String?, procedure: c['procedure'] as String?);
      expect(r.docs.map((d) => d.name).toSet(), (c['docs'] as List).cast<String>().toSet(), reason: '$c');
      expect(r.ask, c['ask'], reason: '$c');
    }
  });

  test('유형을 모르는 옛 저장 사건(내 사건→기록 보기): 재판 단계에서는 민사/형사를 먼저 묻고, 나머지는 단계만 본다', () {
    final r = recommendDocs(CaseStage.trial);
    expect(r.docs, isEmpty);
    expect(r.ask, isTrue);
    expect(recommendedDocs(CaseStage.trial, procedure: 'criminal'), {DocKind.plea, DocKind.restitution});
    expect(recommendedDocs(CaseStage.police, notice: true), {DocKind.objection});
    expect(recommendedDocs(CaseStage.beforeReport), {DocKind.statement});
  });

  test('단순 지인 차용 민사: 배상명령·탄원서 제외, 절차 불명확하면 보류하고 묻는다', () {
    expect(recommendedDocs(CaseStage.trial, fraudType: 'acquaintance_loan', procedure: 'civil'), isEmpty);
    final r = recommendDocs(CaseStage.trial, fraudType: 'acquaintance_loan');
    expect(r.docs, isEmpty);
    expect(r.ask, isTrue);
    expect(recommendedDocs(CaseStage.trial, fraudType: 'acquaintance_loan', procedure: 'criminal'),
        {DocKind.plea, DocKind.restitution});
  });

  test('전세 결정 이의신청은 불송치 이의신청서가 아니다', () {
    expect(recommendedDocs(CaseStage.beforeReport, fraudType: 'jeonse'), isNot(contains(DocKind.objection)));
  });

  testWidgets('지인 차용 재판 단계: 서류를 정하기 전에 민사/형사를 묻고, 민사면 배상명령을 보여주지 않는다', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: DocDraftScreen(facts: DocFacts(stage: CaseStage.trial, fraudType: 'acquaintance_loan'))));
    await t.pumpAndSettle();
    expect(find.textContaining('어떤 절차로 진행 중인가요'), findsOneWidget);
    expect(find.text('배상명령 신청서'), findsNothing);
    await t.tap(find.textContaining('민사 (돈 돌려받는'));
    await t.pumpAndSettle();
    expect(find.textContaining('민사 절차에는 이 앱이 만드는 서류 초안이 없어요'), findsOneWidget);
    expect(find.text('엄벌 탄원서'), findsNothing);
    await t.tap(find.textContaining('형사 고소·재판도 함께'));
    await t.pumpAndSettle();
    expect(find.text('배상명령 신청서'), findsOneWidget);
  });

  testWidgets('저장 사건 기록에서 연 서류 화면(유형 없음, 재판 중)도 절차를 먼저 묻고 "재판 중이라" 문장이 맞다', (t) async {
    await t.pumpWidget(const MaterialApp(home: DocDraftScreen(facts: DocFacts(stage: CaseStage.trial))));
    await t.pumpAndSettle();
    expect(find.textContaining('어떤 절차로 진행 중인가요'), findsOneWidget);
    await t.tap(find.textContaining('형사 (경찰 고소'));
    await t.pumpAndSettle();
    expect(find.textContaining('재판 중이라 맨 위 서류를 먼저 추천해요'), findsOneWidget);
    expect(find.textContaining('재판 중라'), findsNothing);
    expect(find.text('배상명령 신청서'), findsOneWidget);
  });
}
