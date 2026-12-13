// 이름 가림(기기 안 규칙), 보내기 전 확인, 옛 데이터 호환, 응답 실패·시간 초과. 가상 자료만.
import 'dart:async';
import 'dart:typed_data';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/redactor.dart';
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/evidence/evidence_check.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Reader implements TextReader {
  @override
  Future<String> read(Uint8List png) async => '예금주 홍길동 110-123-456789 송금 350,000원';
}

void main() {
  final r = Redactor();

  test('이름으로 보이는 말을 가린다', () {
    for (final (input, name) in [
      ('예금주 홍길동', '홍길동'),
      ('이름은 김지은이에요', '김지은'),
      ('박서준씨에게 보냈어요', '박서준'),
      ('최민수 검사라는 사람', '최민수'),
      ('판매자: 이영희', '이영희'),
    ]) {
      expect(r.redact(input).text, isNot(contains(name)), reason: input);
    }
  });

  test('보통 말은 가리지 않는다', () {
    for (final s in [
      '고객님 안녕하세요', '선생님께 물었어요', '이번에 검사 처분이 나왔어요', '피고인 정보를 적어요',
      '신청인 이름 확인이 필요해요', '대한법률구조공단 132', '배상명령 신청서를 냈어요', '2026-12-13 송금 350,000원',
    ]) {
      expect(r.redact(s).text, s);
    }
  });

  test('번호 가림은 그대로, 직접 고른 말도 가린다', () {
    final t = Redactor(knownNames: ['별빛상회'])
        .redact('별빛상회 010-1234-5678 900101-1234567 110-123-456789')
        .text;
    expect(t, '■■■ ■■■ ■■■ ■■■');
  });

  test('증거 글: 보내기를 그만두면 서버를 부르지 않고, 고친 글만 보낸다', () async {
    final sent = <String>[];
    final api = GuideApi(
        baseUrl: 'https://t',
        client: MockClient((req) async {
          sent.add(req.body);
          return http.Response('{"label":"x","note":"y","usable":true}', 200);
        }));
    final no = await checkEvidencePhoto(Uint8List(0), reader: _Reader(), api: api, confirm: (t) async {
      expect(t, isNot(contains('홍길동')));
      return null;
    });
    expect(sent, isEmpty);
    expect(analysisStatus(kind: no.kind, note: no.note, usable: no.usable), 'AI 확인 안 함');
    await checkEvidencePhoto(Uint8List(0), reader: _Reader(), api: api, confirm: (_) async => '송금 확인');
    expect(sent.single, contains('송금 확인'));
    expect(sent.single, isNot(contains('350,000')));
  });

  test('옛 버전이 저장한 "AI 확인 못 함" 증거도 실패로 보인다', () {
    expect(analysisStatus(kind: '증거(AI 확인 못 함)', note: '서버에 연결하지 못해 글자 규칙으로만 확인했어요', usable: true),
        'AI 확인 실패');
  });

  test('1판 DB 를 올려도 기존 사건이 그대로 열린다', () async {
    sqfliteFfiInit();
    final dir = await databaseFactoryFfi.getDatabasesPath();
    final path = '$dir/upgrade_test.db';
    await databaseFactoryFfi.deleteDatabase(path);
    var db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(version: kCaseDbVersion, onConfigure: configureCaseDb, onCreate: createCaseSchema));
    final id = await CaseRepository(db)
        .save(CaseBundle(record: CaseRecord(title: '옛 사건', stage: CaseStage.police)));
    await db.execute('DROP TABLE evidence_files');
    await db.execute('DROP TABLE doc_drafts');
    await db.setVersion(1);
    await db.close();
    db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: kCaseDbVersion,
            onConfigure: configureCaseDb,
            onCreate: createCaseSchema,
            onUpgrade: upgradeCaseSchema));
    final repo = CaseRepository(db);
    expect((await repo.load(id))!.record.title, '옛 사건');
    expect(await repo.evidence.list(id), isEmpty);
    await db.close();
    await databaseFactoryFfi.deleteDatabase(path);
  });

  test('시간 초과와 서버 오류는 안내 문구가 있는 예외가 된다', () async {
    for (final client in [
      MockClient((_) async => throw TimeoutException('t')),
      MockClient((_) async => http.Response('oops', 500)),
    ]) {
      final api = CounselApi(baseUrl: 'https://t', client: client);
      await expectLater(api.ask(CounselRequest(stage: CaseStage.police, message: '가상')),
          throwsA(isA<CounselApiException>()));
    }
  });
}
