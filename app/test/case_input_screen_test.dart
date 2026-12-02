// 사건 입력 화면 → 저장 → 다시 열기. 암호화 없는 메모리 DB 로 확인 (암호화는 폰에서 확인).
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/screens/case_input_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('사건을 적고 저장하면 다시 열었을 때 그대로 나온다', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final db = (await tester.runAsync(() => databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              version: kCaseDbVersion,
              onConfigure: configureCaseDb,
              onCreate: createCaseSchema),
        )))!;
    final repo = CaseRepository(db);

    await tester.pumpWidget(MaterialApp(home: CaseInputScreen(repo: repo)));
    await tester.enterText(find.widgetWithText(TextFormField, '사건 이름'), '중고거래 35만원 (가상)');
    await tester.tap(find.text('경찰 수사 중'));
    await tester.enterText(find.widgetWithText(TextFormField, '피해 금액(원)'), '350000');
    await tester.enterText(find.widgetWithText(TextFormField, '무슨 일이 있었나요?'), '입금 후 연락 두절');

    await tester.tap(find.text('추가').at(1)); // 증거 추가
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, '예: 판매자와 나눈 채팅 캡처'), '입금 확인증');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(find.text('빠진 증거 1개가 있어요.'), findsOneWidget);

    await tester.tap(find.text('이 기기에 저장하기'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.textContaining('암호화해서 저장했어요'), findsOneWidget);

    final cases = (await tester.runAsync(() => repo.listCases()))!;
    expect(cases.single.title, '중고거래 35만원 (가상)');
    expect(cases.single.damageAmount, 350000);
    final b = (await tester.runAsync(() => repo.load(cases.single.id!)))!;
    expect(b.missingEvidence.single.label, '입금 확인증');

    // 다시 열기 (이어하기)
    await tester.pumpWidget(MaterialApp(
        home: CaseInputScreen(key: UniqueKey(), repo: repo, caseId: cases.single.id)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.text('중고거래 35만원 (가상)'), findsOneWidget);
    expect(find.text('입금 확인증'), findsOneWidget);

    await tester.runAsync(() => db.close());
  });
}
