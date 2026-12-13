// 12/13 실사용 평가: 답변에서 다른 입력으로 갔다가 뒤로 오면 답변이 남아 있고, 긴급 대응 뒤에는 다시 묻지 않는다.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _api = CounselApi(
    baseUrl: 'https://t',
    client: MockClient((_) async => http.Response.bytes(
        utf8.encode(jsonEncode({
          'stage_label': '고소 전', 'reply': '가상 답변이에요', 'todo': ['할 일'], 'deadlines': [],
          'citations': [], 'questions': [], 'doc_hint': null, 'how_made': [], 'disclaimer': 'd',
        })),
        200)));

Widget _app(Widget w) => MaterialApp(
    home: w,
    builder: (c, child) =>
        MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!));

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('통지서 문구 적기를 그만두고 뒤로 가면 받은 답변으로 돌아온다', (t) async {
    await t.pumpWidget(_app(CounselScreen(api: _api, startTextOnly: true)));
    await _tap(t, find.text('방금 피해를 알았어요'));
    await t.enterText(find.byType(TextField), '가상 사건이에요');
    await _tap(t, find.text('말하기'));
    await _tap(t, find.text('맞아요, 확인 맡기기'));
    await t.scrollUntilVisible(find.text('결과나 통지서를 받았어요'), 200,
        scrollable: find.byType(Scrollable).first);
    await _tap(t, find.text('결과나 통지서를 받았어요'));
    await _tap(t, find.text('통지서 문구 그대로 적기'));
    await _tap(t, find.byTooltip('뒤로'));
    expect(find.text('상담 답변'), findsOneWidget);
    expect(find.text('결과나 통지서를 받았어요'), findsOneWidget);
    // 답변에서 뒤로 가면 묻고, 계속 보기를 고르면 그대로
    await _tap(t, find.byTooltip('뒤로'));
    await _tap(t, find.text('답변 계속 보기'));
    expect(find.text('상담 답변'), findsOneWidget);
  });

  testWidgets('긴급 대응에서 넘어오면 상황을 다시 묻지 않는다', (t) async {
    await t.pumpWidget(_app(CounselScreen(api: _api, justScammed: true)));
    await t.pump();
    expect(find.text('이야기 적기'), findsOneWidget);
    expect(find.text('지금 어떤 상황이세요?'), findsNothing);
  });
}
