// 12/17: 기다리는 동안·AI 실패 시 기본 안내. 가짜 서버, 가상 사건.
import 'dart:async';
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/counsel/waiting_guide.dart';
import 'package:ai_lt/data/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, int status) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

final _answer = {
  'stage_label': '고소 전',
  'reply': '가상 AI 답변이에요.',
  'todo': ['가상 할 일'],
  'deadlines': <Object>[],
  'citations': <Object>[],
  'questions': <String>[],
  'doc_hint': null,
  'how_made': <Object>[],
  'disclaimer': 'd',
};

Future<void> _send(WidgetTester t, Future<http.Response> Function() respond) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = CounselApi(baseUrl: 'https://t.example', client: MockClient((_) => respond()));
  await t.pumpWidget(MaterialApp(
    home: CounselScreen(api: api, justScammed: true, startTextOnly: true),
    builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
  ));
  await t.enterText(find.byType(TextField), '가상 사건이에요');
  await t.tap(find.text('말하기'));
  await t.pumpAndSettle();
  await t.scrollUntilVisible(find.text('맞아요, 확인 맡기기'), 200, scrollable: find.byType(Scrollable).first);
  await t.tap(find.text('맞아요, 확인 맡기기'));
  await t.pump();
  await t.pump();
}

void main() {
  test('지급정지는 전기통신금융사기 유형이거나 조건을 붙여서만 말한다', () {
    String steps(String? type) => basicGuideFor(CaseStage.beforeReport, type).steps.join('\n');
    expect(steps('phishing'), contains('지급정지를 요청하세요'));
    expect(steps('secondhand'), contains('대상이 아닐 수 있어요'));
    expect(steps('secondhand'), isNot(contains('지급정지를 요청하세요')));
    expect(steps(null), contains('사칭한 사람에게 속아 보냈다면'));
    expect(steps('acquaintance_loan'), isNot(contains('지급정지')));
  });

  test('기한 숫자·배상명령 권유는 넣지 않는다', () {
    for (final s in CaseStage.values) {
      final c = basicGuideFor(s, null);
      final all = [...c.steps, ...c.evidence, ...c.prevent].join('\n');
      expect(all, isNot(contains('배상명령')));
      expect(RegExp(r'\d+\s*(일|개월)\s*(이내|안에)').hasMatch(all), isFalse);
    }
  });

  testWidgets('답을 기다리는 동안 기본 안내가 AI 답변과 구분되어 바로 보인다', (t) async {
    final gate = Completer<http.Response>();
    await _send(t, () => gate.future);
    expect(find.byType(BasicGuide), findsOneWidget);
    expect(find.textContaining('AI 답변이 아니고', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('준비됐어요'), findsNothing);
    expect(find.textContaining('✓', skipOffstage: false), findsNothing);
    gate.complete(_json(_answer, 200));
    await t.pumpAndSettle();
    expect(find.text('가상 AI 답변이에요.'), findsOneWidget); // 안 만졌고 금방 왔으면 바로 답변
  });

  testWidgets('기본 안내를 읽는 중에 답이 와도 화면이 바뀌지 않고 버튼이 뜬다', (t) async {
    final gate = Completer<http.Response>();
    await _send(t, () => gate.future);
    await t.drag(find.byType(ListView), const Offset(0, -300));
    await t.pump();
    final before = t.widget<ListView>(find.byType(ListView)).controller!.offset;
    gate.complete(_json(_answer, 200));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(BasicGuide, skipOffstage: false), findsOneWidget);
    expect(find.text('가상 AI 답변이에요.'), findsNothing);
    expect(t.widget<ListView>(find.byType(ListView)).controller!.offset, before);
    await t.tap(find.text('AI 답변이 준비됐어요 · 답변 보기'));
    await t.pumpAndSettle();
    expect(find.text('가상 AI 답변이에요.'), findsOneWidget);
  });

  for (final (status, wait) in [(504, 10), (503, 30), (429, 60)]) {
    testWidgets('AI 실패($status): 기본 안내와 재시도 버튼, $wait초 뒤에 눌린다', (t) async {
      var calls = 0;
      await _send(t, () async {
        calls++;
        return calls == 1 ? _json({'detail': '가상 실패 안내'}, status) : _json(_answer, 200);
      });
      await t.pumpAndSettle();
      expect(find.text('가상 실패 안내'), findsOneWidget);
      expect(find.byType(BasicGuide, skipOffstage: false), findsOneWidget);
      expect(find.text('다시 시도 ($wait초 뒤)'), findsOneWidget);
      await t.tap(find.text('다시 시도 ($wait초 뒤)'), warnIfMissed: false);
      await t.pump();
      expect(calls, 1); // 기다리는 동안은 눌러도 보내지 않는다
      for (var i = 0; i < wait; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.tap(find.text('다시 시도'));
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('가상 AI 답변이에요.'), findsOneWidget);
    });
  }

  test('재시도 간격: 연결 실패 10초, 503 30초, 429 60초', () {
    expect(retryWaitSeconds(null), 10);
    expect(retryWaitSeconds(503), 30);
    expect(retryWaitSeconds(429), 60);
  });
}
