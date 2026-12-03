// 교차검토 칸 (5주차). 서버 응답 모양 → 화면 글.
import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/review_box.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget w) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: w)));

void main() {
  test('off 이거나 없으면 null', () {
    expect(ReviewInfo.fromJson(null), isNull);
    expect(ReviewInfo.fromJson({'status': 'off'}), isNull);
  });

  test('상담·질문 답에서 review 를 읽는다 (없어도 됨)', () {
    final base = {
      'stage_label': '경찰 수사 중',
      'reply': 'r',
      'todo': <String>[],
      'deadlines': [],
      'citations': [],
      'questions': <String>[],
      'doc_hint': null,
      'how_made': [],
      'disclaimer': 'd',
    };
    expect(CounselAnswer.fromJson(base).review, isNull);
    final a = CounselAnswer.fromJson({
      ...base,
      'review': {'status': 'pending', 'reviewer': 'groq', 'notes': [], 'reason': '검토 AI 키가 아직 없어요'}
    });
    expect(a.review!.status, 'pending');
    final q = QaAnswer.fromJson({
      'answer': 'a',
      'citations': [],
      'suggestions': <String>[],
      'scope': 'general',
      'disclaimer': 'd',
      'review': {'status': 'passed', 'reviewer': 'groq', 'notes': [], 'reason': ''}
    });
    expect(q.review!.status, 'passed');
  });

  testWidgets('확인 필요 문장과 고친 문장, 검토 보류를 보여준다', (tester) async {
    final r = ReviewInfo.fromJson({
      'status': 'flagged',
      'reviewer': 'groq qwen',
      'reason': '',
      'notes': [
        {
          'sentence': '10일 안에 이의신청하면 돼요.',
          'error_type': 'outdated',
          'type_label': '옛 조문·바뀐 내용',
          'article_title': '형사소송법 제245조의7',
          'fix': '통지를 받은 날부터 정해진 기간 안에 신청할 수 있어요.',
          'status': 'confirmed'
        },
        {
          'sentence': '돈은 꼭 돌려받아요.',
          'error_type': 'wrong_article',
          'type_label': '조문과 내용이 다름',
          'article_title': null,
          'fix': '돌려받을지는 단정할 수 없어요.',
          'status': 'pending'
        },
      ]
    })!;
    await tester.pumpWidget(_wrap(ReviewBox(r)));
    expect(find.text('교차검토: 확인이 필요한 문장'), findsOneWidget);
    expect(find.text('옛 조문·바뀐 내용 · 형사소송법 제245조의7'), findsOneWidget);
    expect(find.text('→ 통지를 받은 날부터 정해진 기간 안에 신청할 수 있어요.'), findsOneWidget);
    expect(find.text('검토 보류'), findsOneWidget);
  });

  testWidgets('통과·보류 한 줄', (tester) async {
    await tester.pumpWidget(_wrap(ReviewBox(ReviewInfo('passed', 'g', const [], ''))));
    expect(find.textContaining('고칠 문장이 없었어요'), findsOneWidget);
    await tester.pumpWidget(_wrap(ReviewBox(ReviewInfo('pending', 'g', const [], '검토 AI 키가 아직 없어요'))));
    expect(find.textContaining('검토 보류: 검토 AI 키가 아직 없어요'), findsOneWidget);
  });
}
