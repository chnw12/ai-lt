// 내 사건 조회에서 읽은 진행 상황 저장: 상담 → 조회 → 저장. 가상 사건, 메모리 DB, 가짜 서버만 사용.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

http.Response _json(Object body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200,
    headers: {'content-type': 'application/json'});

const _table = '2099.11.24 공판기일 제405호 법정 변론종결\n2099.12.22 선고기일(제405호 법정 10:00)';

final _server = MockClient((req) async {
  if (req.url.path == '/counsel') {
    return _json({
      'stage': 'trial', 'stage_label': '재판 중', 'reply': '확인했어요.', 'todo': <String>[],
      'deadlines': <Object>[], 'citations': <Object>[], 'questions': <String>[], 'doc_hint': null,
      'how_made': <Object>[], 'removed_claims': 0, 'disclaimer': 'd',
    });
  }
  if (req.url.path == '/status') {
    return _json({
      'recognized': true, 'outcome': 'indicted', 'matched_text': '공판기일', 'method': 'rule',
      'agency': '', 'dates': <Object>[], 'redacted_count': 0, 'followup': null, 'disclaimer': 'd',
    });
  }
  return _json({
    'outcome': 'verdict', 'label': '판결 선고', 'means': '뜻', 'todo': ['할 일'],
    'deadlines': <Object>[], 'citations': <Object>[], 'docs': <String>[],
    'next_stage': 'afterVerdict', 'note': '', 'lookup_failed': false, 'disclaimer': 'd',
  });
});

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await _settle(t);
}

/// 저장한 사건 없이 상담 → 답변 → 내 사건 조회에서 표를 읽는 데까지
Future<CaseRepository> _readStatus(WidgetTester t) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final db = (await t.runAsync(() => databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            version: kCaseDbVersion, onConfigure: configureCaseDb, onCreate: createCaseSchema),
      )))!;
  addTearDown(db.close);
  final repo = CaseRepository(db);

  await t.pumpWidget(MaterialApp(
    home: CounselScreen(api: CounselApi(client: _server, baseUrl: 'https://t'), repo: repo),
    builder: (context, child) =>
        MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
  ));
  await _tap(t, find.text('방금 피해를 알았어요'));
  await t.enterText(find.byType(TextField), '재판 중이에요 (가상)');
  await _tap(t, find.text('말하기'));
  await _tap(t, find.text('맞아요, 확인 맡기기'));
  await _tap(t, find.text('결과나 통지서를 받았어요'));
  await _tap(t, find.text('받은 결과 고르기'));
  await t.scrollUntilVisible(find.text('내 사건 조회 열기'), 200,
      scrollable: find.byType(Scrollable).first);
  await _tap(t, find.text('내 사건 조회 열기'));
  await t.enterText(find.byType(TextField), _table);
  await _tap(t, find.text('결과 찾기'));
  await _tap(t, find.text('보내기'));
  expect(find.text('변론이 끝나고 선고를 기다리는 중이에요'), findsOneWidget);
  return repo;
}

Future<CaseBundle> _onlyCase(WidgetTester t, CaseRepository repo) async {
  final cases = (await t.runAsync(repo.listCases))!;
  expect(cases, hasLength(1));
  return (await t.runAsync(() => repo.load(cases.single.id!)))!;
}

void main() {
  sqfliteFfiInit();

  testWidgets('저장한 사건이 없으면 조회한 진행 상황으로 새 사건을 저장한다', (t) async {
    await http.runWithClient(() async {
      final repo = await _readStatus(t);
      await _tap(t, find.text('이 진행 상황 저장하고 상담하기 ›'));

      final b = await _onlyCase(t, repo);
      expect(b.record.title, '조회한 재판 사건');
      expect(b.record.stage, CaseStage.trial);
      expect(b.timeline.map((e) => e.content), contains('변론종결'));
    }, () => _server);
  });

  testWidgets('선고 대기 중에는 할 일을 보고 이어가도 재판 중으로 둔다', (t) async {
    await http.runWithClient(() async {
      final repo = await _readStatus(t);
      await _tap(t, find.text('선고가 나면 할 일 보기 ›'));
      await _tap(t, find.textContaining('단계로 상담 이어가기'));

      final b = await _onlyCase(t, repo);
      expect(b.record.stage, CaseStage.trial);
    }, () => _server);
  });
}
