// 강제집행 안내 버튼: 재판 중·판결 이후 답변에서만. 가상 사건, 가짜 서버만 사용.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/guide/followup_screen.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200,
    headers: {'content-type': 'application/json'});

void main() {
  testWidgets('강제집행 버튼은 재판 중·판결 이후 답변에만 있고, 누르면 강제집행 안내가 열린다', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    const button = '상대가 돈을 안 줄 때 (강제집행 안내)';

    String? asked;
    final server = MockClient((req) async {
      if (req.url.path == '/counsel') {
        return _json({
          'stage': 'trial', 'stage_label': '확인', 'reply': '확인했어요.', 'todo': <String>[],
          'deadlines': <Object>[], 'citations': <Object>[], 'questions': <String>[], 'doc_hint': null,
          'how_made': <Object>[], 'removed_claims': 0, 'disclaimer': 'd',
        });
      }
      asked = (jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>)['outcome'] as String?;
      return _json({
        'outcome': 'enforcement', 'label': '강제집행', 'means': '강제집행 뜻 (가상)', 'todo': ['집행 서류 준비'],
        'deadlines': <Object>[], 'citations': <Object>[], 'docs': <String>[],
        'next_stage': null, 'note': '', 'lookup_failed': false, 'disclaimer': 'd',
      });
    });

    await http.runWithClient(() async {
      final cases = {null: false, '경찰 수사 중': false, '검찰 처분': false, '재판 중': true, '판결 이후': true};
      for (final entry in cases.entries) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(MaterialApp(
          home: CounselScreen(api: CounselApi(client: server, baseUrl: 'https://t')),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        ));
        if (entry.key == null) {
          await t.tap(find.text('방금 피해를 알았어요')); // 고소 전
        } else {
          await t.tap(find.text('이미 신고·재판이 진행 중이에요'));
          await t.pumpAndSettle();
          await t.tap(find.text(entry.key!));
        }
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), '돈을 못 받았어요 (가상)');
        await t.tap(find.text('말하기'));
        await t.pumpAndSettle();
        await t.tap(find.text('맞아요, 확인 맡기기'));
        await t.pumpAndSettle();
        expect(find.text(button), entry.value ? findsOneWidget : findsNothing,
            reason: entry.key ?? '고소 전');
      }

      await t.tap(find.text(button));
      await t.pumpAndSettle();
      expect(find.byType(FollowupScreen), findsOneWidget);
      expect(t.widget<FollowupScreen>(find.byType(FollowupScreen)).initial, Outcome.enforcement);
      expect(asked, 'enforcement');
      expect(find.textContaining('강제집행 뜻 (가상)'), findsOneWidget);
    }, () => server);
  });
}
