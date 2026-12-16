// 12/16: 서류 버튼 상태(추천·보류·불가)와 배상명령 확인. 모든 진입 경로가 같은 DocDraftScreen 확인을 거치는지 본다. 가상 사건.
import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:ai_lt/screens/doc_draft_screen.dart';
import 'package:ai_lt/summary/summary_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(Object? doc, String? hint) => {
      'stage_label': '재판 중',
      'reply': '같은 피해로 민사 손해배상 소송이 법원에 진행 중이면 배상명령은 신청할 수 없어요.',
      'todo': ['재판 날짜 확인하기'],
      'deadlines': <Object>[],
      'citations': <Object>[],
      'questions': <String>[],
      'doc_hint': hint,
      'doc': doc,
      'how_made': <Object>[],
      'disclaimer': 'd',
    };

const _facts = DocFacts(stage: CaseStage.trial, fraudType: 'phishing', procedure: 'criminal');

void main() {
  test('서류 상태·안내 문구·막힌 서류를 따로 읽는다', () {
    final a = CounselAnswer.fromJson(_json({
      'state': 'hold', 'kinds': <String>[], 'note': '절차를 먼저 확인해 주세요.',
      'procedure': null, 'blocked': {'restitution': '사유'},
    }, null));
    expect(a.docHint, isNull);
    expect(a.doc!.state, 'hold');
    expect(a.doc!.note, '절차를 먼저 확인해 주세요.');
    expect(a.doc!.blocked, {'restitution': '사유'});
    expect(CounselAnswer.fromJson(_json(null, '진술서')).doc, isNull); // 옛 서버
  });

  test('PDF 요약은 서버가 정리한 답을 그대로 써서 배상명령을 권하지 않는다', () {
    final s = summarySections(CounselAnswer.fromJson(_json(null, null)), _facts);
    final text = s.expand((x) => x.lines).join('\n');
    expect(text, contains('배상명령은 신청할 수 없어요'));
    expect(text, isNot(contains('배상명령 신청서 초안')));
  });

  Future<void> open(WidgetTester t, DocDraftScreen w) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: w));
    await t.pumpAndSettle();
  }

  testWidgets('목록에서 배상명령을 고르면 같은 피해 민사소송부터 묻는다', (t) async {
    await open(t, const DocDraftScreen(facts: _facts));
    await t.tap(find.text('배상명령 신청서'));
    await t.pumpAndSettle();
    expect(find.textContaining('만들기 전에 하나만 확인할게요'), findsOneWidget);
    await t.tap(find.text('네, 같은 피해로 진행 중이에요'));
    await t.pumpAndSettle();
    expect(find.text('배상명령 신청서는 지금 만들지 않아요'), findsOneWidget);
  });

  testWidgets('잘 모르겠으면 만들지 않고 확인을 권한다', (t) async {
    await open(t, const DocDraftScreen(facts: _facts, initial: DocKind.restitution));
    await t.tap(find.text('잘 모르겠어요'));
    await t.pumpAndSettle();
    expect(find.text('배상명령 신청서는 지금 만들지 않아요'), findsOneWidget);
  });

  testWidgets('민사소송이 없으면 그대로 진행한다', (t) async {
    await open(t, const DocDraftScreen(facts: _facts, initial: DocKind.restitution));
    await t.tap(find.textContaining('아니요 (없거나'));
    await t.pumpAndSettle();
    expect(find.textContaining('만들기 전에 하나만 확인할게요'), findsNothing);
    expect(find.text('배상명령 신청서는 지금 만들지 않아요'), findsNothing);
  });

  testWidgets('상담에서 막힌 서류는 추천 표시 없이, 열어도 사유만 보인다 (후속 안내 경로 포함)', (t) async {
    final f = const DocFacts(
        stage: CaseStage.trial, procedure: 'criminal',
        blocked: {DocKind.restitution: '같은 피해 민사 진행 중 사유'}).withStage(CaseStage.trial);
    await open(t, DocDraftScreen(facts: f));
    expect(find.text('지금 단계 추천'), findsOneWidget); // 탄원서 하나만
    await t.tap(find.text('배상명령 신청서'));
    await t.pumpAndSettle();
    expect(find.text('같은 피해 민사 진행 중 사유'), findsOneWidget);
    expect(find.textContaining('만들기 전에 하나만 확인할게요'), findsNothing);
  });

  testWidgets('다른 서류는 묻지 않는다', (t) async {
    await open(t, const DocDraftScreen(facts: _facts, initial: DocKind.plea));
    expect(find.textContaining('만들기 전에 하나만 확인할게요'), findsNothing);
  });
}
