// 사건 조회 화면 읽기 화면 테스트. 서버는 MockClient 가짜 응답, 가상 사건만 사용.
import 'dart:convert';

import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/guide/followup_screen.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _app(Widget home) => MaterialApp(
      home: home,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    );

http.Response _json(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});

void main() {
  test('StatusRead: 못 읽으면 outcome null, 모르는 결과 이름도 null', () {
    final a = StatusRead.fromJson({'outcome': null, 'matched_text': '', 'method': 'none', 'dates': []});
    expect(a.outcome, isNull);
    final b = StatusRead.fromJson({
      'outcome': 'prosecution_no_indict',
      'matched_text': '불기소',
      'agency': '서울중앙지방검찰청',
      'method': 'rule',
      'redacted_count': 2,
      'dates': [
        {'text': '2026.12.01', 'context': '처분일'}
      ],
    });
    expect(b.outcome, Outcome.prosecutionNoIndict);
    expect(b.dates.single, ('처분일', '2026.12.01'));
    expect(StatusRead.fromJson({'outcome': 'zzz', 'dates': []}).outcome, isNull);
  });

  testWidgets('붙여넣기 → 가려서 보냄 → 결과 → 후속 안내', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final sent = <String, String>{};
    final api = GuideApi(
      baseUrl: 'https://test.example',
      client: MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        if (req.url.path == '/status') {
          sent['text'] = body['text'] as String;
          return _json({
            'recognized': true,
            'outcome': 'prosecution_no_indict',
            'matched_text': '불기소',
            'method': 'rule',
            'agency': '서울중앙지방검찰청',
            'dates': [
              {'text': '2026.12.01', 'context': '처분일'}
            ],
            'redacted_count': 1,
            'followup': null,
            'disclaimer': 'd',
          });
        }
        return _json({
          'outcome': 'prosecution_no_indict',
          'label': '불기소 처분',
          'means': '검사가 재판에 넘기지 않기로 했다는 뜻이에요.',
          'todo': ['항고장을 쓸 준비를 하세요.'],
          'deadlines': [
            {'name': '항고', 'value': '30일 이내', 'source_id': 'x'}
          ],
          'citations': [],
          'docs': <String>[],
          'next_stage': null,
          'note': '',
          'lookup_failed': false,
          'disclaimer': 'd',
        });
      }),
    );
    await t.pumpWidget(_app(FollowupScreen(stage: CaseStage.prosecution, api: api)));
    await t.scrollUntilVisible(find.text('내 사건 조회 열기'), 200,
        scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('내 사건 조회 열기'));
    await t.pumpAndSettle();
    expect(find.text('법원 나의 사건검색 열기'), findsOneWidget);
    await t.ensureVisible(find.byType(TextField));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '처분결과 불기소 처분일 2026.12.01 연락처 010-1234-5678');
    await t.ensureVisible(find.text('결과 찾기'));
    await t.pumpAndSettle();
    await t.tap(find.text('결과 찾기'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('보내기'));
    await t.pumpAndSettle();
    expect(sent['text'], isNot(contains('5678')));
    expect(find.text('불기소 처분'), findsOneWidget);
    expect(find.text('· 처분일 2026.12.01'), findsOneWidget);
    await t.ensureVisible(find.textContaining('할 일 보기'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('할 일 보기'));
    await t.pumpAndSettle();
    expect(find.text('30일 이내'), findsOneWidget);
  });

  testWidgets('못 읽으면 추측하지 않고 직접 고르게 안내', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final api = GuideApi(
      baseUrl: 'https://test.example',
      client: MockClient((_) async => _json({
            'recognized': false, 'outcome': null, 'matched_text': '', 'method': 'none',
            'agency': '', 'dates': [], 'redacted_count': 0, 'followup': null, 'disclaimer': 'd',
          })),
    );
    await t.pumpWidget(_app(FollowupScreen(stage: CaseStage.police, api: api)));
    await t.scrollUntilVisible(find.text('내 사건 조회 열기'), 200,
        scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('내 사건 조회 열기'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byType(TextField));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '처리 중입니다');
    await t.ensureVisible(find.text('결과 찾기'));
    await t.pumpAndSettle();
    await t.tap(find.text('결과 찾기'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('보내기'));
    await t.pumpAndSettle();
    expect(find.text('결과를 찾지 못했어요'), findsOneWidget);
  });
}
