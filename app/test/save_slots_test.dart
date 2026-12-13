// "사건 불러오기" 창의 사건 관리: X → 삭제 확인. 가상 사건, 메모리 DB만 사용.
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/screens/save_slots.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pumpAndSettle();
}

void main() {
  sqfliteFfiInit();

  testWidgets('사건 관리 → X → 취소하면 남고, 삭제하면 사라진다', (t) async {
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
    await t.runAsync(() => repo.save(CaseBundle(
          record: CaseRecord(title: '지울 사건 (가상)', stage: CaseStage.trial, summary: 's'),
          timeline: const [],
          evidence: const [],
        )));

    await t.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => TextButton(
              onPressed: () => showSaveSlotDialog(context, repo), child: const Text('열기'))),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    ));
    await t.tap(find.text('열기'));
    await _settle(t);
    await _settle(t); // 창이 뜬 뒤 목록을 읽어 올 시간을 한 번 더
    expect(find.byIcon(Icons.close), findsNothing);

    await t.tap(find.text('사건 관리 (지우기)'));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(find.byIcon(Icons.article_outlined), findsNothing);

    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    expect(find.text('삭제하시겠습니까?'), findsOneWidget);
    await t.tap(find.text('취소'));
    await _settle(t);
    expect(find.text('지울 사건 (가상)'), findsOneWidget);
    expect(await t.runAsync(repo.listCases), hasLength(1));

    await t.tap(find.byIcon(Icons.close));
    await t.pumpAndSettle();
    await t.tap(find.text('삭제'));
    await _settle(t);
    expect(find.text('지울 사건 (가상)'), findsNothing);
    expect(await t.runAsync(repo.listCases), isEmpty);
    expect(t.takeException(), isNull);
  });
}
