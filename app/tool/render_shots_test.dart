// 실제 Flutter 위젯을 그려서 PNG 로 저장하는 도구 (에뮬레이터 대신 flutter_test 의 소프트웨어 렌더링).
// 사용: SHOT_DIR=/저장/폴더 NOTO_KR=/글꼴폴더(NotoKR-400~800.ttf) flutter test tool/render_shots_test.dart
// 한글 글꼴과 아이콘 글꼴을 직접 불러오므로 실제 폰 렌더링과 글꼴·그림자가 조금 다를 수 있다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:ai_lt/guide/followup_screen.dart';
import 'package:ai_lt/main.dart';
import 'package:ai_lt/qa/qa_screen.dart';
import 'package:ai_lt/screens/emergency_screen.dart';
import 'package:ai_lt/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<void> _font(String family, String path) async {
  final bytes = File(path).readAsBytesSync();
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
  await l.load();
}

Map<String, Object?> _answer() => {
      'stage': 'police',
      'stage_label': '경찰 수사 중',
      'reply': '중고거래로 35만원을 보낸 뒤 연락이 끊긴 상황이군요. 지금은 증거를 지키고 신고를 이어가는 것이 먼저예요.',
      'todo': ['추가 송금을 멈추고 대화·이체 내역을 저장하세요.', '송금한 은행에 지급정지를 요청하세요.', '경찰서에 수사 진행 상황을 확인하세요.'],
      'deadlines': <Object>[],
      'citations': [
        {'id': 'x', 'title': '형법 제347조(사기)', 'quote': '사람을 기망하여 재물의 교부를 받은 자…', 'url': null}
      ],
      'questions': <Object>[],
      'doc_hint': '진술서',
      'how_made': [
        {'name': '접수 정리', 'did': '정리', 'status': 'done'}
      ],
      'fraud_type': 'secondhand',
      'fraud_label': '중고거래 사기',
      'type_tips': ['판매자 채팅·게시글 캡처하기', '입금 내역 저장하기'],
      'tips_by_ai': false,
      'type_help': [
        {'name': '더치트', 'contact': 'thecheat.co.kr', 'what': '사기 계좌 조회·신고'}
      ],
      'removed_claims': 0,
      'disclaimer': '법률 자문이 아니라 절차 안내예요.',
    };

final _key = GlobalKey();

Widget _app(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light().copyWith(
          textTheme: AppTheme.light().textTheme.apply(fontFamily: 'Roboto'),
          primaryTextTheme: AppTheme.light().primaryTextTheme.apply(fontFamily: 'Roboto')),
      home: RepaintBoundary(key: _key, child: home),
      builder: (c, child) =>
          MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
    );

Future<void> _shot(WidgetTester t, String name) async {
  await t.pump(const Duration(milliseconds: 50));
  final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await b.toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('${Platform.environment['SHOT_DIR']}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 굵기별 정적 글꼴(NotoKR-400/500/600/700/800.ttf)을 Roboto 이름으로 등록
    for (final f in Directory(Platform.environment['NOTO_KR']!).listSync().whereType<File>()) {
      if (f.path.contains('NotoKR-')) await _font('Roboto', f.path);
    }
    await _font('MaterialIcons',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    Directory(Platform.environment['SHOT_DIR']!).createSync(recursive: true);
  });

  testWidgets('화면 캡처', (t) async {
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);

    await t.pumpWidget(_app(const HomeScreen()));
    await _shot(t, '01_home');
    await t.pumpWidget(_app(const EmergencyScreen()));
    await _shot(t, '25_emergency');

    var mode = 'ok';
    final done = Completer<http.Response>();
    final api = CounselApi(
        baseUrl: 'https://t',
        client: MockClient((_) async {
          if (mode == 'hang') return done.future;
          if (mode == 'err') {
            return http.Response.bytes(utf8.encode(jsonEncode({'detail': '지금 AI 사용량이 잠시 꽉 찼어요. 1분쯤 뒤에 다시 시도해 주세요.'})), 503);
          }
          return http.Response.bytes(utf8.encode(jsonEncode(_answer())), 200,
              headers: {'content-type': 'application/json'});
        }));

    Future<void> goStory(String stageLabel) async {
      await t.pumpWidget(_app(CounselScreen(key: UniqueKey(), api: api)));
      await t.pump();
    }

    await goStory('');
    await _shot(t, '05_counsel_start');
    await t.tap(find.text('이미 신고·재판이 진행 중이에요'));
    await t.pump();
    await _shot(t, '06_pick_stage');
    await t.tap(find.text('경찰 수사 중'));
    await t.pump();
    await _shot(t, '08_story');
    await t.enterText(find.byType(TextField), '중고거래 앱에서 노트북을 사려고 35만원을 입금했는데 판매자가 연락을 끊었어요. 연락처 010-1234-5678');
    await t.tap(find.text('말하기'));
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '09_confirm');
    mode = 'err';
    await t.tap(find.text('맞아요, 확인 맡기기'));
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '11_error');
    mode = 'ok';
    await t.tap(find.text('다시 시도'));
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '12_answer_top');
    await t.drag(find.byType(Scrollable).first, const Offset(0, -700));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '12_answer_mid');
    await t.drag(find.byType(Scrollable).first, const Offset(0, -1400));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '12_answer_bottom');

    // 분석 중 (서버가 응답하지 않는 상태)
    mode = 'hang';
    await goStory('');
    await t.tap(find.text('방금 피해를 알았어요'));
    await t.pump();
    await t.enterText(find.byType(TextField), '35만원 보냈어요 (가상)');
    await t.tap(find.text('말하기'));
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('맞아요, 확인 맡기기'));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '10_working');

    // 글로만 보기
    mode = 'ok';
    await t.pumpWidget(_app(CounselScreen(key: UniqueKey(), api: api, startTextOnly: true)));
    await t.pump();
    await _shot(t, '27_text_only');

    await t.pumpWidget(_app(const FollowupScreen(stage: CaseStage.police)));
    await t.pump();
    await _shot(t, '13_pick_result');
    await t.pumpWidget(_app(const QaScreen(stage: CaseStage.police, seedAnswer: '경찰 수사 중이시군요. 추가 증거가 있으면 경찰서에 내세요.')));
    await t.pump();
    await _shot(t, '24_qa');

    // 글자 크게 (1.5배), 작은 화면
    t.view.physicalSize = const Size(640, 1136);
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: RepaintBoundary(key: _key, child: const HomeScreen()),
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: true, textScaler: const TextScaler.linear(1.5)),
            child: child!)));
    await _shot(t, '01_home_320dp_text150');
  });

  testWidgets('3차 화면 캡처 (증거·서류)', (t) async {
    sqfliteFfiInit();
    t.view.physicalSize = const Size(720, 1520);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final db = (await t.runAsync(() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            singleInstance: false,
            version: kCaseDbVersion,
            onConfigure: configureCaseDb,
            onCreate: createCaseSchema))))!;
    final repo = CaseRepository(db);
    final id = (await t.runAsync(() => repo.save(CaseBundle(
        record: CaseRecord(title: '중고거래 35만원', stage: CaseStage.police), timeline: [], evidence: []))))!;
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(_app(EvidenceScreen(store: repo.evidence, caseId: id)));
    await settle();
    await _shot(t, '16_evidence_empty');
    final rec = ui.PictureRecorder();
    final cv = Canvas(rec);
    cv.drawRect(const Rect.fromLTWH(0, 0, 80, 120), Paint()..color = const Color(0xFFDDE8F0));
    cv.drawRect(const Rect.fromLTWH(10, 20, 60, 12), Paint()..color = const Color(0xFF4477AA));
    final png = (await t.runAsync(() async {
      final img = await rec.endRecording().toImage(80, 120);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }))!;
    await t.runAsync(() async {
      await repo.evidence.add(EvidenceFile(caseId: id, name: '송금캡처.png', kind: '송금·입금 내역', note: '이체 내용이 보여요', data: png));
      await repo.evidence.add(EvidenceFile(caseId: id, name: '계약서.pdf', kind: '파일', note: '글자는 읽지 않았어요 (보관만)', data: png));
    });
    await t.pumpWidget(_app(EvidenceScreen(store: repo.evidence, caseId: id)));
    await settle();
    await _shot(t, '16_evidence_list');
    await t.pumpWidget(_app(EvidenceResultScreen(
        verdict: EvidenceVerdict('송금·입금 내역', '이체 내용이 읽혀요', true, '송금 350,000원 ■■■ 계좌로 이체'), fileName: 'a.png')));
    await _shot(t, '19_evidence_result_ok');
    await t.pumpWidget(_app(PhotoMaskScreen(bytes: png)));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump();
    await t.tap(find.text('상자 더하기'));
    await t.pump();
    await _shot(t, '18_photo_mask');
    await t.runAsync(() => repo.drafts.save(SavedDraft(caseId: id, kind: DocKind.statement, body: '진술서\n\n[이름] 은 …')));
    await t.pumpWidget(_app(DraftBoxScreen(repo: repo)));
    await settle();
    await _shot(t, '26_draft_box');
    await t.pumpWidget(_app(DocDraftScreen(facts: const DocFacts(), store: repo.drafts, caseId: id)));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '20_doc_pick');
    await t.tap(find.text('진술서 (피해 경위서)'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('초안 만들기'));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '22_doc_draft');
  });
}
