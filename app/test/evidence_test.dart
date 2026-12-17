// 12/11 증거 보관함·사진 가리기·글 확인·이어서 물어보기 테스트 (가상 글만 사용)
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/evidence/evidence_check.dart';
import 'package:ai_lt/evidence/evidence_store.dart';
import 'package:ai_lt/evidence/photo_mask_screen.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:ai_lt/qa/qa_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Reader implements TextReader {
  _Reader(this.text);
  final String text;
  @override
  Future<String> read(Uint8List png) async => text;
}

http.Response _json(Object body, [int code = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)), code,
    headers: {'content-type': 'application/json'});

void main() {
  sqfliteFfiInit();

  test('증거 파일은 저장·목록(내용 제외)·불러오기·삭제가 된다', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            version: kCaseDbVersion,
            onConfigure: configureCaseDb,
            onCreate: createCaseSchema));
    final repo = CaseRepository(db);
    final id = await repo.save(CaseBundle(
        record: CaseRecord(title: '가상 사건', stage: CaseStage.police), timeline: [], evidence: []));
    final store = repo.evidence;
    final fid = await store.add(EvidenceFile(
        caseId: id, name: 'a.png', kind: '송금', data: Uint8List.fromList([1, 2, 3])));
    final list = await store.list(id);
    expect(list.single.kind, '송금');
    expect(list.single.data, isNull);
    expect(await store.loadData(fid), [1, 2, 3]);
    expect(() => store.add(EvidenceFile(caseId: id, name: 'e', data: Uint8List(0))),
        throwsArgumentError);
    // 사건을 지우면 증거 파일도 같이 지워진다
    await repo.delete(id);
    expect(await store.list(id), isEmpty);
    await db.close();
  });

  test('글자가 거의 없는 사진은 서버에 묻지 않고 증거 아님', () async {
    var calls = 0;
    final api = GuideApi(client: MockClient((r) async {
      calls++;
      return _json({});
    }));
    final v = await checkEvidencePhoto(Uint8List(1), reader: _Reader('ㅋㅋ'), api: api);
    expect(v.usable, isFalse);
    expect(calls, 0);
  });

  test('송금 캡처는 읽은 글의 이름·계좌를 가려서 서버에 보낸다', () async {
    String? sent;
    final api = GuideApi(client: MockClient((r) async {
      sent = (jsonDecode(r.body) as Map)['text'] as String;
      return _json({'kind': 'transfer', 'label': '송금·입금 내역', 'note': '35만원 이체', 'usable': true});
    }));
    final v = await checkEvidencePhoto(Uint8List(1),
        reader: _Reader('12월 3일 350,000원 이체 계좌 110-1234-567890 문의 010-1234-5678'),
        api: api);
    expect(v.usable, isTrue);
    expect(sent, isNot(contains('567890')));
    expect(sent, isNot(contains('5678')));
    expect(v.kind, '송금·입금 내역');
  });

  test('서버가 안 되면 규칙 판정으로 보관 가능', () async {
    final api = GuideApi(client: MockClient((r) async => throw Exception('x')));
    final v = await checkEvidencePhoto(Uint8List(1),
        reader: _Reader('12월 3일 이체 350,000원 보냈습니다 확인'), api: api);
    expect(v.usable, isTrue);
    expect(v.note, contains('AI 확인은 못 했어요'));
  });

  test('가림 상자는 사진 밖으로 나가지 않고 너무 작아지지 않는다', () {
    final b = MaskBox(0.1, 0.1, 0.3, 0.2);
    b.move(5, 5);
    expect(b.left, closeTo(0.7, 1e-9));
    expect(b.top, closeTo(0.8, 1e-9));
    b.resize(-5, -5);
    expect(b.width, MaskBox.minSize);
    b.resize(5, 5);
    expect(b.left + b.width, lessThanOrEqualTo(1.0));
  });

  testWidgets('이어서 물어보기는 단계와 앞 답변을 서버에 같이 보낸다', (t) async {
    Map? body;
    final api = GuideApi(client: MockClient((r) async {
      body = jsonDecode(r.body) as Map;
      return _json({
        'answer': '배상명령은 재판 중 신청해요.',
        'citations': [],
        'suggestions': [],
        'scope': 'general',
        'disclaimer': '참고용'
      });
    }));
    await t.pumpWidget(MaterialApp(
        home: QaScreen(showBanner: false, api: api, stage: CaseStage.trial, seedAnswer: '재판 중이시군요. 연락처 010-1234-5678')));
    expect(find.textContaining('재판 중이시군요'), findsOneWidget);
    expect(find.textContaining('5678'), findsNothing);
    await t.enterText(find.byType(TextField), '배상명령은 어떻게 해요?');
    await t.tap(find.text('묻기'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('보내기'));
    await t.pumpAndSettle();
    expect(body!['stage'], 'trial');
    expect((body!['history'] as List).first['role'], 'assistant');
  });
}
