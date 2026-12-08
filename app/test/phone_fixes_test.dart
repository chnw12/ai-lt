// 12/3 폰 테스트에서 나온 문제 고친 것 확인. 가상 사건, 메모리 DB, 가짜 서버만 사용.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:ai_lt/guide/help_agencies.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Widget _app(Widget home) => MaterialApp(
      home: home,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    );

void main() {
  sqfliteFfiInit();

  testWidgets('이어하기: 저장한 사건의 단계에서 바로 이어 묻고, 요청에 그 단계가 담긴다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final db = (await tester.runAsync(() => databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              version: kCaseDbVersion, onConfigure: configureCaseDb, onCreate: createCaseSchema),
        )))!;
    final repo = CaseRepository(db);
    final id = (await tester.runAsync(() => repo.save(CaseBundle(
          record: CaseRecord(title: '중고거래 35만원 (가상)', stage: CaseStage.trial, summary: '입금 후 연락 두절'),
          timeline: const [],
          evidence: const [],
        ))))!;

    Map<String, dynamic>? sent;
    final api = CounselApi(
        baseUrl: 'https://t.example',
        client: MockClient((req) async {
          sent = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
          return http.Response('{"detail":"x"}', 503);
        }));

    await tester.pumpWidget(_app(CounselScreen(api: api, repo: repo, caseId: id)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();

    expect(find.textContaining('"중고거래 35만원 (가상)" 사건을 이어서 볼게요'), findsOneWidget);
    expect(find.textContaining('"재판 중"'), findsOneWidget);
    expect(find.text('단계가 바뀌었어요'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '공판 날짜가 잡혔어요');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(sent!['stage'], 'trial');
    expect(sent!['case_summary'], '입금 후 연락 두절');

    // 새로 연 상담: 불러온 사건과 분리 → 새 이야기에는 이전 사건 기록이 안 붙는다
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(CounselScreen(api: api, repo: repo)));
    await tester.pumpAndSettle();
    expect(find.textContaining('안녕하세요. 오늘 상담을 맡은 상담사예요'), findsOneWidget);
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pumpAndSettle();
    sent = null;
    await tester.enterText(find.byType(TextField), '70만원 보냈어요');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(sent!['stage'], 'beforeReport');
    expect(sent!['case_summary'], '');
    expect(sent!['timeline'], isEmpty);

    await tester.runAsync(() => db.close());
  });

  test('후속 안내에서 만든 서류는 결과를 받은 단계로', () {
    expect(Outcome.policeNoReferral.stage, CaseStage.police);
    expect(Outcome.indicted.stage, CaseStage.prosecution);
    const f = DocFacts(stage: CaseStage.beforeReport, summary: 's');
    final g = f.withStage(Outcome.policeNoReferral.stage);
    expect(g.stage, CaseStage.police);
    expect(g.summary, 's');
  });

  testWidgets('금감원에 "먼저"를 붙이지 않고, 유형별 도움받을 곳이 있으면 공통 기관만', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: HelpAgencies(stage: CaseStage.beforeReport, initiallyOpen: true)))));
    expect(find.text('금융감독원'), findsOneWidget);
    expect(find.text('금융감독원  · 먼저'), findsNothing);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: HelpAgencies(stage: CaseStage.beforeReport, initiallyOpen: true, generalOnly: true)))));
    expect(find.text('금융감독원'), findsNothing);
    expect(find.text('대한법률구조공단'), findsOneWidget);
  });
}
