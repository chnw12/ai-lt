// 저장·불러오기 규칙 테스트. 암호화 없는 메모리 DB(sqflite_common_ffi)로 돌린다.
// 실제 앱은 SQLCipher 로 같은 표를 쓰고, 암호화 자체는 폰에서 확인한다(README 참고).
import 'dart:convert';

import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/data/secure_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late CaseRepository repo;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: kCaseDbVersion,
        onConfigure: configureCaseDb,
        onCreate: createCaseSchema,
      ),
    );
    repo = CaseRepository(db);
  });

  tearDown(() => db.close());

  // 가상 사건 데이터만 사용
  CaseBundle sample({int? id, String title = '중고거래 35만원'}) => CaseBundle(
        record: CaseRecord(
          id: id,
          title: title,
          stage: CaseStage.police,
          damageAmount: 350000,
          incidentDate: DateTime(2026, 11, 2),
          summary: '중고거래 앱에서 입금 후 연락 두절',
        ),
        timeline: [
          TimelineEvent(content: '수사 결과 통지 대기', planned: true),
          TimelineEvent(date: DateTime(2026, 11, 5), content: '판매자 연락 두절'),
          TimelineEvent(date: DateTime(2026, 11, 2), content: '거래 약속, 입금'),
        ],
        evidence: [
          EvidenceItem(label: '판매자와 나눈 채팅 캡처', note: '11/02~11/05'),
          EvidenceItem(label: '입금 확인증', have: false),
        ],
      );

  test('새 사건을 저장하고 그대로 불러온다', () async {
    final id = await repo.save(sample());
    final b = (await repo.load(id))!;
    expect(b.record.title, '중고거래 35만원');
    expect(b.record.stage, CaseStage.police);
    expect(b.record.damageAmount, 350000);
    expect(b.record.incidentDate, DateTime(2026, 11, 2));
    expect(b.evidence.length, 2);
    expect(b.missingEvidence.single.label, '입금 확인증');
  });

  test('타임라인은 날짜순, 날짜 없는 예정 항목은 맨 뒤', () async {
    final id = await repo.save(sample());
    final t = (await repo.load(id))!.timeline;
    expect(t.map((e) => e.content).toList(),
        ['거래 약속, 입금', '판매자 연락 두절', '수사 결과 통지 대기']);
    expect(t.last.planned, isTrue);
  });

  test('다시 저장하면 덮어쓰고 줄이 두 배가 되지 않는다', () async {
    final id = await repo.save(sample());
    final loaded = (await repo.load(id))!;
    await repo.save(CaseBundle(
      record: loaded.record.copyWith(stage: CaseStage.prosecution),
      timeline: loaded.timeline,
      evidence: [EvidenceItem(label: '채팅 캡처')],
    ));
    final again = (await repo.load(id))!;
    expect(again.record.stage, CaseStage.prosecution);
    expect(again.timeline.length, 3);
    expect(again.evidence.length, 1);
    expect((await repo.listCases()).length, 1);
  });

  test('이어하기 목록은 최근 저장한 사건이 먼저', () async {
    final a = await repo.save(sample(title: 'A'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.save(sample(title: 'B'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final aBundle = (await repo.load(a))!;
    await repo.save(aBundle);
    final titles = (await repo.listCases()).map((c) => c.title).toList();
    expect(titles, ['A', 'B']);
  });

  test('사건을 지우면 딸린 타임라인·증거도 지워진다', () async {
    final id = await repo.save(sample());
    await repo.delete(id);
    expect(await repo.load(id), isNull);
    expect(await db.query('timeline_events'), isEmpty);
    expect(await db.query('evidence_items'), isEmpty);
  });

  test('없는 사건 id 로 저장하면 오류', () async {
    expect(() => repo.save(sample(id: 999)), throwsStateError);
  });

  test('암호화 열쇠는 매번 다르고 32바이트', () {
    final k1 = SecureKeyStore.generateKey();
    final k2 = SecureKeyStore.generateKey();
    expect(k1, isNot(k2));
    expect(base64Url.decode(k1).length, 32);
  });
}
