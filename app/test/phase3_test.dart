// 3차 리디자인 확인: 증거↔증거 목록 연동, 서류함(암호화 DB 저장), 가림 위치, 유형 바꾸기, 화면 넘침. 가상 사건만.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/data/case_repository.dart';
import 'package:ai_lt/data/db_schema.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:ai_lt/docs/draft_store.dart';
import 'package:ai_lt/evidence/evidence_check.dart';
import 'package:ai_lt/evidence/evidence_screen.dart';
import 'package:ai_lt/evidence/evidence_store.dart';
import 'package:ai_lt/evidence/photo_mask_screen.dart';
import 'package:ai_lt/screens/doc_draft_screen.dart';
import 'package:ai_lt/screens/draft_box_screen.dart';
import 'package:ai_lt/summary/summary_screen.dart';
import 'package:ai_lt/widgets/app_buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<CaseRepository> _repo({int version = kCaseDbVersion}) async {
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          singleInstance: false,
          version: version, onConfigure: configureCaseDb, onCreate: createCaseSchema));
  return CaseRepository(db);
}

Future<int> _case(CaseRepository r, {List<EvidenceItem> evidence = const []}) => r.save(CaseBundle(
    record: CaseRecord(title: '가상 사건', stage: CaseStage.police), timeline: [], evidence: evidence));

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
      home: home,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
          child: child!),
    );

Map<String, Object?> _ans(String label) => {
      'stage': 'police',
      'stage_label': '경찰 수사 중',
      'reply': '답변이에요.',
      'todo': ['할 일 하나'],
      'deadlines': <Object>[],
      'citations': <Object>[],
      'questions': <Object>[],
      'doc_hint': '진술서',
      'how_made': <Object>[],
      'fraud_label': label,
      'removed_claims': 0,
      'disclaimer': '절차 정보 안내예요.',
    };

/// 암호화 DB 대신 쓰는 ffi DB 는 진짜 시간이 흘러야 끝나서, 짧게 기다리며 화면을 돌린다
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
  }
}

void main() {
  sqfliteFfiInit();

  group('증거 ↔ 증거 목록 연동', () {
    test('보관함에 넣으면 목록에 "있음"이 생기고, 마지막 파일을 지우면 "없음"으로 돌아간다', () async {
      final repo = await _repo();
      final id = await _case(repo);
      final f1 = await repo.evidence.add(EvidenceFile(
          caseId: id, name: 'a.png', kind: '송금·입금 내역', data: Uint8List.fromList([1])));
      final f2 = await repo.evidence.add(EvidenceFile(
          caseId: id, name: 'b.png', kind: '송금·입금 내역', data: Uint8List.fromList([2])));
      var b = (await repo.load(id))!;
      expect(b.evidence.single.label, '송금·입금 내역');
      expect(b.evidence.single.have, isTrue);
      await repo.evidence.delete(f1);
      expect((await repo.load(id))!.evidence.single.have, isTrue); // 한 장 남아 있음
      await repo.evidence.delete(f2);
      b = (await repo.load(id))!;
      expect(b.evidence.single.have, isFalse);
    });

    test('증거 아님으로 보관한 사진은 목록에 "있음"을 만들지 않는다', () async {
      final repo = await _repo();
      final id = await _case(repo);
      await repo.evidence.add(EvidenceFile(
          caseId: id, name: 'x.png', kind: '증거로 보기 어려움', usable: false, data: Uint8List.fromList([1])));
      expect((await repo.load(id))!.evidence, isEmpty);
    });

    test('직접 적은 항목은 건드리지 않고, 사건을 다시 저장해도(오래된 목록) 자동 항목을 잃지 않는다', () async {
      final repo = await _repo();
      final id = await _case(repo, evidence: [EvidenceItem(label: '송금·입금 내역', note: '내가 적음', have: false)]);
      await repo.evidence.add(EvidenceFile(
          caseId: id, name: 'a.png', kind: '송금·입금 내역', data: Uint8List.fromList([1])));
      expect((await repo.load(id))!.evidence.single.have, isTrue); // 같은 이름은 "있음"으로
      final fid = (await repo.evidence.list(id)).single.id!;
      await repo.evidence.delete(fid);
      expect((await repo.load(id))!.evidence.single.have, isTrue); // 직접 적은 항목은 그대로

      // 자동 항목이 있는 사건을 오래된(자동 항목 없는) 화면 내용으로 다시 저장
      final id2 = await _case(repo);
      await repo.evidence.add(EvidenceFile(
          caseId: id2, name: 'c.png', kind: '대화 캡처', data: Uint8List.fromList([3])));
      final stale = CaseBundle(
          record: (await repo.load(id2))!.record, timeline: [], evidence: []);
      await repo.save(stale);
      expect((await repo.load(id2))!.evidence.single.label, '대화 캡처');
    });
  });

  group('서류함', () {
    test('저장·덮어쓰기·사건별 목록·삭제, 사건을 지우면 같이 지워진다', () async {
      final repo = await _repo();
      await repo.listCases(); // DB 열림 확인
      final db1 = await _case(repo);
      final db2 = await _case(repo);
      final s = repo.drafts;
      final a = await s.save(SavedDraft(caseId: db1, kind: DocKind.statement, body: '진술서 [사건번호]'));
      await s.save(SavedDraft(caseId: db2, kind: DocKind.plea, body: '탄원서'));
      await s.save(SavedDraft(kind: DocKind.objection, body: '사건 없이'));
      expect((await s.list()).length, 3);
      expect((await s.list(caseId: db1)).single.body, '진술서 [사건번호]');
      final a2 = await s.save(SavedDraft(id: a, caseId: db1, kind: DocKind.statement, body: '고친 글'));
      expect(a2, a);
      expect((await s.list(caseId: db1)).single.body, '고친 글');
      expect(() => s.save(SavedDraft(kind: DocKind.plea, body: '  ')), throwsArgumentError);
      await repo.delete(db1);
      expect((await s.list()).length, 2);
      await s.delete((await s.list(caseId: db2)).single.id!);
      expect((await s.list()).single.body, '사건 없이');
    });

    test('옛 DB(v2)를 열면 서류함 표만 새로 생기고 기존 증거는 그대로다', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(
              singleInstance: false,
              version: 2,
              onConfigure: configureCaseDb,
              onCreate: (d, v) async {
                await createCaseSchema(d, v);
                await d.execute('DROP TABLE doc_drafts'); // v2 에는 없던 표
              }));
      await db.insert('cases', {
        'title': '옛 사건',
        'stage': 'police',
        'summary': '',
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String()
      });
      await upgradeCaseSchema(db, 2, 3);
      final repo = CaseRepository(db);
      await repo.drafts.save(SavedDraft(kind: DocKind.plea, body: '탄원서'));
      expect((await repo.drafts.list()).length, 1);
      expect((await repo.listCases()).single.title, '옛 사건');
    });

    testWidgets('서류 초안 → 서류함에 저장 → 목록에서 다시 열기 → 지우기(확인)', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final repo = (await t.runAsync(_repo))!;
      final id = (await t.runAsync(() => _case(repo)))!;
      await t.pumpWidget(_app(DraftBoxScreen(repo: repo, caseId: id)));
      await _settle(t);
      expect(find.text('저장한 서류가 없어요.'), findsOneWidget);

      await t.tap(find.text('새 서류 만들기'));
      await _settle(t);
      await t.tap(find.text('진술서 (피해 경위서)'));
      await _settle(t);
      await t.tap(find.text('초안 만들기'));
      await _settle(t);
      // 직접 읽었다고 체크하기 전에는 PDF 를 받을 수 없다
      final pdf = find.widgetWithText(PrimaryButton, 'PDF로 내려받기');
      expect(t.widget<PrimaryButton>(pdf).onPressed, isNull);
      await t.tap(find.text('내가 직접 읽었고, 사실과 다른 부분은 고쳤어요'));
      await t.pump();
      expect(t.widget<PrimaryButton>(pdf).onPressed, isNotNull); // 읽었다고 체크하면 열린다
      await t.tap(find.text('내가 직접 읽었고, 사실과 다른 부분은 고쳤어요'));
      await t.pump();
      await t.tap(find.text('서류함 저장'));
      await _settle(t);
      expect(find.text('저장됨'), findsOneWidget);
      expect((await t.runAsync(() => repo.drafts.list(caseId: id)))!.length, 1);

      // 저장했으면 그냥 나가도 묻지 않는다
      await t.pageBack();
      await _settle(t);
      expect(find.text('진술서 (피해 경위서)'), findsOneWidget);
      expect(find.text('빈칸 있음'), findsOneWidget);

      await t.tap(find.text('진술서 (피해 경위서)'));
      await _settle(t);
      expect(find.text('직접 고치기'), findsOneWidget); // 초안 단계로 바로 열림
      await t.pageBack();
      await _settle(t);

      await t.tap(find.byTooltip('서류 지우기'));
      await _settle(t);
      expect(find.text('이 서류를 지울까요?'), findsOneWidget);
      await t.tap(find.text('지우기'));
      await _settle(t);
      expect(find.text('저장한 서류가 없어요.'), findsOneWidget);
    });

    testWidgets('고친 글을 저장하지 않고 나가려 하면 한 번 묻고, 계속 쓰면 글이 그대로다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(Builder(
          builder: (c) => Scaffold(
              body: TextButton(
                  onPressed: () => Navigator.of(c).push(MaterialPageRoute(
                      builder: (_) => const DocDraftScreen(facts: DocFacts(), initial: DocKind.statement))),
                  child: const Text('열기'))))));
      await t.tap(find.text('열기'));
      await _settle(t);
      await t.tap(find.text('초안 만들기'));
      await _settle(t);
      await t.ensureVisible(find.text('직접 고치기'));
      await t.pump();
      await t.tap(find.text('직접 고치기'));
      await _settle(t);
      await t.enterText(find.byType(TextField), '내가 고친 글 12345');
      await t.pump();
      await t.pageBack();
      await _settle(t);
      expect(find.text('나가면 고친 내용이 사라져요'), findsOneWidget);
      await t.tap(find.text('계속 쓰기'));
      await _settle(t);
      expect(find.text('내가 고친 글 12345'), findsOneWidget);
    });
  });

  group('사진 가리기', () {
    test('저장되는 가린 사진은 상자 위치와 정확히 같은 곳만 까맣다 (좌표 일치)', () async {
      // 흰 100x50 사진, 상자 = 가로 20~60%, 세로 40~80%
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(const Rect.fromLTWH(0, 0, 100, 50), Paint()..color = const Color(0xFFFFFFFF));
      final src = await rec.endRecording().toImage(100, 50);
      final png = await renderMasked(src, [MaskBox(0.2, 0.4, 0.4, 0.4)]);
      final codec = await ui.instantiateImageCodec(png);
      final out = (await codec.getNextFrame()).image;
      expect((out.width, out.height), (100, 50));
      final raw = (await out.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      int px(int x, int y) => raw.getUint32((y * 100 + x) * 4);
      const black = 0x000000FF, white = 0xFFFFFFFF;
      expect(px(40, 30), black); // 상자 가운데
      expect(px(25, 22), black); // 상자 안쪽 모서리 근처
      expect(px(10, 30), white); // 왼쪽 밖
      expect(px(70, 30), white); // 오른쪽 밖
      expect(px(40, 5), white); // 위쪽 밖
      expect(px(40, 47), white); // 아래쪽 밖
    });
  });

  group('사진 가리기 화면', () {
    Future<Uint8List> pngBytes() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 40, 30), Paint()..color = const Color(0xFFFFFFFF));
      final img = await rec.endRecording().toImage(40, 30);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }

    testWidgets('상자 더하기 → 되돌리기, 가린 모습 보기 ↔ 다시 고치기', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final bytes = (await t.runAsync(pngBytes))!;
      await t.pumpWidget(_app(PhotoMaskScreen(bytes: bytes)));
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await _settle(t);
      expect(find.text('가릴 곳 없어요'), findsOneWidget);
      await t.tap(find.text('상자 더하기'));
      await t.pump();
      expect(find.text('가리고 완료'), findsOneWidget);
      await t.tap(find.byTooltip('되돌리기'));
      await t.pump();
      expect(find.text('가릴 곳 없어요'), findsOneWidget);
      await t.tap(find.text('상자 더하기'));
      await t.pump();
      await t.runAsync(() async {
        await t.tap(find.text('가린 모습 보기'));
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await t.pump();
      expect(find.text('다시 고치기'), findsOneWidget);
      await t.tap(find.text('다시 고치기'));
      await t.pump();
      expect(find.text('가린 모습 보기'), findsOneWidget);
    });
  });

  group('다시 가리기', () {
    testWidgets('돌아와도 앞서 그린 상자가 그대로 있다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 40, 30), Paint()..color = const Color(0xFFFFFFFF));
      final bytes = (await t.runAsync(() async => (await (await rec.endRecording().toImage(40, 30))
          .toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List()))!;
      final kept = <MaskBox>[];
      Widget screen() => _app(PhotoMaskScreen(bytes: bytes, keepBoxes: kept));
      await t.pumpWidget(screen());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
      await t.tap(find.text('상자 더하기'));
      await t.pump();
      await t.runAsync(() async {
        await t.tap(find.text('가리고 완료'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pump();
      expect(kept.length, 1);
      // 같은 목록으로 화면을 다시 열면 상자가 있다
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(screen());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
      expect(find.text('가리고 완료'), findsOneWidget); // 상자 있음 → "가릴 곳 없어요"가 아님
    });
  });

  group('증거 확인 결과 화면', () {
    testWidgets('증거 아님이면 "그래도 보관 / 다시 가리기 / 넘어가기" 세 갈래', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      EvidenceChoice? got;
      await t.pumpWidget(_app(Builder(
          builder: (c) => Scaffold(
              body: TextButton(
                  onPressed: () async => got = await Navigator.of(c).push(MaterialPageRoute(
                      builder: (_) => EvidenceResultScreen(
                          verdict: EvidenceVerdict('증거로 보기 어려움', '글자가 거의 없어요', false, ''),
                          fileName: 'a.png'))),
                  child: const Text('열기'))))));
      await t.tap(find.text('열기'));
      await _settle(t);
      expect(find.text('증거로 보기 어려운 사진이에요'), findsOneWidget);
      expect(find.text('읽힌 글이 없어요.'), findsOneWidget);
      await t.tap(find.text('다시 가리기'));
      await _settle(t);
      expect(got, EvidenceChoice.redo);
    });

    testWidgets('보관함: 비어 있으면 안내, 파일을 넣고 지울 때 확인한다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final repo = (await t.runAsync(_repo))!;
      final id = (await t.runAsync(() => _case(repo)))!;
      await t.pumpWidget(_app(EvidenceScreen(
          store: repo.evidence,
          caseId: id,
          filePicker: () async => PickedFile('계약서.pdf', Uint8List.fromList([1, 2, 3])))));
      await _settle(t);
      expect(find.text('아직 넣은 증거가 없어요.'), findsOneWidget);
      await t.tap(find.text('증거 넣기'));
      await _settle(t);
      await t.tap(find.text('파일 고르기 (PDF 등)'));
      await _settle(t);
      expect(find.text('파일'), findsOneWidget);
      expect(find.text('폰 안에 암호화 보관'), findsOneWidget);
      await t.tap(find.byTooltip('지우기'));
      await _settle(t);
      expect(find.text('이 증거를 지울까요?'), findsOneWidget);
      await t.tap(find.text('취소'));
      await _settle(t);
      expect(find.text('파일'), findsOneWidget); // 취소하면 그대로
      await t.tap(find.byTooltip('지우기'));
      await _settle(t);
      await t.tap(find.text('지우기'));
      await _settle(t);
      expect(find.text('아직 넣은 증거가 없어요.'), findsOneWidget);
    });
  });

  group('유형 바꾸기', () {
    Future<(List<Map<String, dynamic>>, Widget)> setup({required bool failSecond}) async {
      final calls = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        calls.add(jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>);
        if (calls.length == 2 && failSecond) {
          return http.Response.bytes(utf8.encode('{"detail":"문제"}'), 500,
              headers: {'content-type': 'application/json'});
        }
        final label = calls.length == 1 ? '중고거래 사기' : '가짜 쇼핑몰 사기';
        return http.Response.bytes(utf8.encode(jsonEncode(_ans(label))), 200,
            headers: {'content-type': 'application/json'});
      });
      return (calls, _app(CounselScreen(api: CounselApi(client: client, baseUrl: 'https://t.example'))));
    }

    Future<void> toAnswer(WidgetTester t) async {
      await t.tap(find.text('이미 신고·재판이 진행 중이에요'));
      await t.pump();
      await t.tap(find.text('경찰 수사 중'));
      await t.pump();
      await t.enterText(find.byType(TextField), '중고거래로 돈을 보냈어요');
      await t.tap(find.text('말하기'));
      await _settle(t);
      await t.tap(find.text('맞아요, 확인 맡기기'));
      await _settle(t);
    }

    Future<void> change(WidgetTester t, {bool confirm = true}) async {
      final f = find.text('사기 유형 바꿔서 다시 확인');
      await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
      await t.tap(f);
      await _settle(t);
      await t.tap(find.text('가짜 쇼핑몰·직거래 사이트'));
      await _settle(t);
      if (find.text('유형을 바꿔 다시 확인할까요?').evaluate().isEmpty) return;
      await t.tap(find.text(confirm ? '다시 확인' : '그만두기'));
      await _settle(t);
    }

    testWidgets('확인하면 새 유형으로 한 번만 다시 요청하고 답이 바뀐다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final (calls, app) = await setup(failSecond: false);
      await t.pumpWidget(app);
      await toAnswer(t);
      expect(calls.length, 1);
      await change(t);
      expect(calls.length, 2);
      expect(calls[1]['fraud_type'], isNotNull);
      expect(find.text('지금: 가짜 쇼핑몰·직거래 사이트'), findsOneWidget);
    });

    testWidgets('그만두기를 누르면 서버를 다시 부르지 않는다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final (calls, app) = await setup(failSecond: false);
      await t.pumpWidget(app);
      await toAnswer(t);
      await change(t, confirm: false);
      expect(calls.length, 1);
    });

    testWidgets('다시 확인이 실패해도 지금 답이 그대로 남는다', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final (calls, app) = await setup(failSecond: true);
      await t.pumpWidget(app);
      await toAnswer(t);
      await change(t);
      expect(calls.length, 2);
      expect(find.textContaining('지금 답은 그대로예요'), findsOneWidget);
      expect(find.text('지금: 중고거래 사기'), findsOneWidget);
    });
  });

  group('작은 화면·큰 글자·키보드에서 넘치지 않는다', () {
    const sizes = [Size(320, 568), Size(360, 740), Size(412, 915)];
    for (final s in sizes) {
      for (final scale in [1.0, 1.5, 2.0]) {
        testWidgets('새 화면들 ${s.width.toInt()}x${s.height.toInt()} 글자 $scale배', (t) async {
          t.view.physicalSize = s;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final repo = (await t.runAsync(_repo))!;
          final id = (await t.runAsync(() => _case(repo)))!;
          await t.runAsync(() => repo.drafts.save(SavedDraft(
              caseId: id,
              kind: DocKind.plea,
              body: '탄원서\n\n${'아주 긴 문장입니다. ' * 40}\n\n[이름] [사건번호]')));
          await t.runAsync(() => repo.evidence.add(EvidenceFile(
              caseId: id, name: '아주아주아주긴파일이름아주아주아주긴파일이름.pdf', kind: '송금·입금 내역', note: '글자 확인', data: Uint8List.fromList([1]))));

          for (final w in <Widget>[
            EvidenceScreen(store: repo.evidence, caseId: id),
            DraftBoxScreen(repo: repo, caseId: id),
            DocDraftScreen(facts: const DocFacts(saidInCounsel: ['중고거래로 돈을 보냈어요']), store: repo.drafts, caseId: id),
            DocDraftScreen(
                facts: const DocFacts(), initial: DocKind.plea, store: repo.drafts, caseId: id),
            EvidenceResultScreen(
                verdict: EvidenceVerdict('증거로 보기 어려움', '글자가 거의 없거나 송금·대화 내용이 보이지 않아요', false, '가린 글 ' * 40),
                fileName: 'a.png'),
          ]) {
            await t.pumpWidget(_app(w, scale: scale));
            await _settle(t);
            expect(t.takeException(), isNull);
          }
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 3));
        });
      }
    }

    testWidgets('서류 초안 3단계 + 긴 서류 + 키보드(작은 폰)', (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(
          DocDraftScreen(facts: DocFacts(saidInCounsel: ['긴 이야기 ' * 50]), initial: DocKind.statement),
          scale: 1.5));
      await _settle(t);
      await t.tap(find.text('초안 만들기'));
      await _settle(t);
      // 큰 글자 + 작은 폰에서 아래 막대(체크·PDF·복사·저장)가 화면을 다 먹지 않는다
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('직접 고치기'));
      await t.pump();
      await t.tap(find.text('직접 고치기'));
      await _settle(t);
      t.view.viewInsets = const FakeViewPadding(bottom: 250);
      await t.enterText(find.byType(TextField), '아주 긴 글 ' * 300);
      await _settle(t);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('한 장 요약 화면이 큰 글자·작은 폰에서도 넘치지 않는다', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final a = CounselAnswer.fromJson(_ans('중고거래 사기'));
    await t.pumpWidget(_app(SummaryScreen(answer: a, facts: const DocFacts()), scale: 2.0));
    await _settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('PDF로 저장하기'), findsOneWidget);
  });
}
