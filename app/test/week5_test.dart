import 'dart:async';
// 5주차 화면 테스트: 결과별 후속 안내, 궁금한 것 물어보기, 요약·PDF, 서류 초안 AI 다듬기.
// 서버는 MockClient 가짜 응답. 가상 사건만 사용.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/docs/doc_templates.dart';
import 'package:ai_lt/guide/followup_screen.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:ai_lt/guide/help_agencies.dart';
import 'package:ai_lt/qa/qa_screen.dart';
import 'package:ai_lt/screens/doc_draft_screen.dart';
import 'package:ai_lt/summary/pdf_export.dart';
import 'package:ai_lt/summary/summary_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _app(Widget home) => MaterialApp(
      home: home,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    );

http.Response _json(Object body, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), code,
        headers: {'content-type': 'application/json'});

void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

CounselAnswer _answer() => CounselAnswer.fromJson({
      'stage_label': '고소 전',
      'reply': '많이 놀라셨죠. 지금 할 일부터 정리해 드릴게요. 연락처 010-1234-5678',
      'todo': ['은행에 지급정지 요청하기', '대화 캡처하기', '경찰에 신고하기'],
      'deadlines': [
        {'name': '고소 기간', 'value': '6개월 이내', 'source_id': 'x'}
      ],
      'citations': [
        {'title': '형법 제347조', 'quote': '사람을 기망하여', 'url': null}
      ],
      'questions': [],
      'doc_hint': '진술서',
      'how_made': [],
      'disclaimer': '절차 정보 안내예요.',
      'fraud_type': 'phishing',
      'fraud_label': '보이스피싱·메신저피싱',
      'type_tips': ['가장 먼저 지급정지를 요청하세요.'],
    });

void main() {
  test('사기 유형: other 이면 표시하지 않는다, 옛 서버 응답(필드 없음)도 읽힌다', () {
    expect(_answer().fraudLabel, '보이스피싱·메신저피싱');
    final old = CounselAnswer.fromJson({
      'stage_label': 'a',
      'reply': 'b',
      'todo': [],
      'deadlines': [],
      'citations': [],
      'questions': [],
      'doc_hint': null,
      'how_made': [],
      'disclaimer': 'd',
    });
    expect(old.fraudLabel, isNull);
    expect(old.typeTips, isEmpty);
  });

  test('도움받을 곳: 단계별로 거른다', () {
    expect(agenciesFor(CaseStage.beforeReport).map((a) => a.contact), contains('112'));
    expect(agenciesFor(CaseStage.trial).map((a) => a.contact), isNot(contains('112')));
    expect(agenciesFor(CaseStage.trial).map((a) => a.contact), contains('132'));
    // 더치트는 고소 전·수사 중에만 (재판 중엔 안 보임)
    expect(agenciesFor(CaseStage.beforeReport).map((a) => a.contact), contains('thecheat.co.kr'));
    expect(agenciesFor(CaseStage.trial).map((a) => a.contact), isNot(contains('thecheat.co.kr')));
  });

  test('결과 목록은 지금 단계 것이 먼저', () {
    expect(outcomesFor(CaseStage.prosecution).first, Outcome.prosecutionNoIndict);
    expect(outcomesFor(CaseStage.trial).first, Outcome.verdict);
    expect(outcomesFor(CaseStage.police).length, Outcome.values.length);
  });

  testWidgets('후속 안내: 결과 고르기 → 뜻·할 일·기한 → 다음 단계로 이어가기', (t) async {
    _tall(t);
    String? sentOutcome;
    final api = GuideApi(
      baseUrl: 'https://test.example',
      client: MockClient((req) async {
        expect(req.url.path, '/followup');
        sentOutcome = jsonDecode(req.body)['outcome'] as String;
        return _json({
          'outcome': 'prosecution_no_indict',
          'label': '불기소 처분',
          'means': '검사가 재판에 넘기지 않기로 했다는 뜻이에요.',
          'todo': ['이유 확인', '항고장 준비', '무료 상담'],
          'deadlines': [
            {'name': '항고', 'value': '30일 이내', 'source_id': 'law:공소청법:제57조'}
          ],
          'citations': [
            {'id': 'law:공소청법:제57조', 'title': '공소청법 제57조', 'quote': '30일 이내에 항고할 수 있다.', 'url': null}
          ],
          'docs': ['statement'],
          'next_stage': null,
          'note': '',
          'lookup_failed': false,
          'disclaimer': '절차 정보 안내예요.',
        });
      }),
    );
    FollowupResult? result;
    await t.pumpWidget(_app(Builder(
        builder: (ctx) => TextButton(
            onPressed: () async {
              result = await Navigator.of(ctx).push<FollowupResult>(MaterialPageRoute(
                  builder: (_) => FollowupScreen(
                      stage: CaseStage.prosecution, api: api, facts: const DocFacts())));
            },
            child: const Text('열기')))));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
    expect(find.text('받은 결과 고르기'), findsOneWidget);
    await t.tap(find.text('불기소 처분'));
    await t.pumpAndSettle();
    expect(sentOutcome, 'prosecution_no_indict');
    expect(find.text('무슨 뜻인가요?'), findsOneWidget);
    expect(find.text('항고 기한'), findsOneWidget);
    expect(find.text('30일 이내'), findsOneWidget);
    expect(find.textContaining('진술서'), findsWidgets);
    await t.scrollUntilVisible(find.text('상담으로 돌아가기'), 200);
    await t.ensureVisible(find.text('상담으로 돌아가기'));
    await t.pump();
    await t.tap(find.text('상담으로 돌아가기'));
    await t.pumpAndSettle();
    expect(result?.outcome, Outcome.prosecutionNoIndict);
  });

  testWidgets('후속 안내: 옛 서버(404)면 무엇을 하면 되는지 알려준다', (t) async {
    _tall(t);
    final api = GuideApi(
        baseUrl: 'https://test.example', client: MockClient((_) async => http.Response('', 404)));
    await t.pumpWidget(_app(FollowupScreen(stage: CaseStage.police, api: api)));
    await t.tap(find.text('불송치 결정'));
    await t.pumpAndSettle();
    expect(find.textContaining('서버를 새로 올린 뒤'), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);
  });

  testWidgets('궁금한 것 물어보기: 예시 질문 → 답 + 근거 + 이어서 물어보기, 번호는 가려서 보냄', (t) async {
    _tall(t);
    final sent = <Map<String, dynamic>>[];
    final api = GuideApi(
      baseUrl: 'https://test.example',
      client: MockClient((req) async {
        sent.add(jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>);
        return _json({
          'answer': '배상명령은 형사재판에서 피해금도 함께 돌려 달라고 하는 제도예요.',
          'citations': [
            {'id': 'a', 'title': '소송촉진 등에 관한 특례법 제25조', 'quote': '배상을 명할 수 있다', 'url': null}
          ],
          'suggestions': ['언제 신청해요?'],
          'scope': 'general',
          'removed_claims': 0,
          'disclaimer': '절차 정보 안내예요.',
        });
      }),
    );
    await t.pumpWidget(_app(QaScreen(api: api)));
    expect(find.text('배상명령이 뭐예요?'), findsOneWidget);
    await t.tap(find.text('배상명령이 뭐예요?'));
    await t.pumpAndSettle();
    expect(find.textContaining('형사재판에서 피해금도'), findsOneWidget);
    expect(find.textContaining('특례법 제25조'), findsOneWidget);
    expect(find.text('언제 신청해요?'), findsOneWidget);

    await t.enterText(find.byType(TextField), '제 번호 010-2222-3333 인데 항고는요?');
    await t.tap(find.text('묻기'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('보내기'));
    await t.pumpAndSettle();
    expect(sent.last['question'], isNot(contains('3333')));
    expect((sent.last['history'] as List).length, 2);
  });

  test('요약: 가린 글만 담고, PDF 바이트가 만들어진다', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final facts = DocFacts(
      stage: CaseStage.beforeReport,
      amount: 350000,
      timeline: [TimelineEvent(date: DateTime(2026, 11, 2), content: '홍길동 010-9999-8888 에게 송금')],
    );
    final sections = summarySections(_answer(), facts);
    final all = sections.expand((s) => s.lines).join('\n');
    expect(all, isNot(contains('5678')));
    expect(all, isNot(contains('8888')));
    expect(all, contains('350,000원'));
    expect(all, contains('지급정지'));
    expect(sections.any((s) => s.boxed), isTrue);
    final font = await rootBundle.load('assets/fonts/DoHyeon-Regular.ttf');
    final bytes = await buildPdf(font: font, title: '상담 요약', sections: sections, footer: 'f');
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  testWidgets('요약 화면: PDF로 저장하기 누르면 PDF 를 넘긴다', (t) async {
    _tall(t);
    List<int>? got;
    String? name;
    await t.pumpWidget(_app(SummaryScreen(
        answer: _answer(),
        facts: const DocFacts(),
        share: (b, n) async {
          got = b;
          name = n;
        })));
    await t.scrollUntilVisible(find.text('먼저 챙길 것'), 200);
    expect(find.text('먼저 챙길 것'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('PDF로 저장하기'));
      for (var i = 0; i < 50 && got == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    expect(got, isNotNull);
    expect(name, startsWith('AI변호인단_상담요약_'));
  });

  testWidgets('서류 초안: AI로 다듬기 → 보낼 내용 확인 → 본문이 바뀌고 머리·서명 줄은 남는다', (t) async {
    _tall(t);
    Map<String, dynamic>? sent;
    final api = GuideApi(
      baseUrl: 'https://test.example',
      client: MockClient((req) async {
        expect(req.url.path, '/draft');
        sent = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return _json({
          'paragraphs': ['저는 중고거래로 돈을 보낸 뒤 연락이 끊긴 피해자입니다.', '[확인 필요]만원을 더 요구받았습니다.'],
          'fixed': 1,
          'notes': ['보낸 내용에 없던 숫자는 [확인 필요]로 바꿨어요.'],
        });
      }),
    );
    await t.pumpWidget(_app(DocDraftScreen(
      api: api,
      initial: DocKind.statement,
      facts: const DocFacts(saidInCounsel: ['중고거래로 돈을 보냈는데 연락처 010-1111-2222 가 끊겼어요']),
    )));
    await t.tap(find.text('초안 만들기'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('AI로 문장 다듬기 (선택)'));
    await t.pump();
    await t.tap(find.text('AI로 문장 다듬기 (선택)'));
    await t.pumpAndSettle();
    expect(find.text('AI에 이렇게 보낼게요'), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('2222')),
        findsNothing);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('■')),
        findsOneWidget);
    await t.tap(find.text('보내기'));
    await t.pumpAndSettle();
    expect(sent!['kind'], 'statement');
    expect(jsonEncode(sent), isNot(contains('2222')));
    expect(find.textContaining('연락이 끊긴 피해자입니다'), findsOneWidget);
    expect(find.textContaining('사건번호'), findsOneWidget); // 머리 줄은 기기 양식 그대로
    expect(find.textContaining('[확인 필요]로 바꿨어요'), findsOneWidget);
  });

  for (final fail in [true, false]) {
    testWidgets('서류 초안: 직접 고친 글은 다듬기 ${fail ? '실패(시간 초과)해도' : '뒤에도 되돌리기로'} 남는다', (t) async {
      _tall(t);
      final api = GuideApi(
        baseUrl: 'https://test.example',
        client: MockClient((req) async {
          if (fail) throw TimeoutException('느림');
          return _json({'paragraphs': ['AI가 쓴 문단입니다.'], 'fixed': 0, 'notes': []});
        }),
      );
      await t.pumpWidget(_app(DocDraftScreen(
        api: api,
        initial: DocKind.statement,
        facts: const DocFacts(saidInCounsel: ['중고거래로 돈을 보냈어요']),
      )));
      await t.tap(find.text('초안 만들기'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('직접 고치기'));
      await t.pump();
      await t.tap(find.text('직접 고치기'));
      await t.pumpAndSettle();
      final field = find.byType(TextField).first;
      await t.enterText(field, '초안 제목\n\n내가 직접 쓴 문장입니다.');
      await t.ensureVisible(find.text('고치기 끝'));
      await t.pumpAndSettle();
      await t.tap(find.text('고치기 끝'), warnIfMissed: false);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('AI로 문장 다듬기 (선택)'));
      await t.pump();
      await t.tap(find.text('AI로 문장 다듬기 (선택)'));
      await t.pumpAndSettle();
      await t.tap(find.text('보내기'));
      await t.pumpAndSettle();
      if (fail) {
        expect(find.textContaining('내가 직접 쓴 문장입니다.', findRichText: true), findsOneWidget);
        expect(find.text('다듬기 전 글로 되돌리기'), findsNothing);
      } else {
        expect(find.textContaining('내가 직접 쓴 문장입니다.', findRichText: true), findsNothing);
        await t.ensureVisible(find.text('다듬기 전 글로 되돌리기'));
        await t.pumpAndSettle();
        await t.tap(find.text('다듬기 전 글로 되돌리기'));
        await t.pumpAndSettle();
        expect(find.textContaining('내가 직접 쓴 문장입니다.', findRichText: true), findsOneWidget);
      }
    });
  }

  testWidgets('사기 유형 직접 고르기 → 요청에 담기고, 기타면 "AI가 정리한 안내"와 도움받을 곳이 보인다', (t) async {
    _tall(t);
    Map<String, dynamic>? sent;
    final api = CounselApi(
      baseUrl: 'https://test.example',
      client: MockClient((req) async {
        sent = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        return _json({
          'stage_label': '고소 전', 'reply': '정리했어요.', 'todo': ['a'], 'deadlines': [], 'citations': [],
          'questions': [], 'doc_hint': null, 'how_made': [], 'disclaimer': 'd',
          'fraud_type': 'other', 'fraud_label': '명의도용 대출',
          'type_tips': ['대출 받은 금융회사에 명의도용 신고하기'], 'tips_by_ai': true,
          'type_help': [
            {'name': '대한법률구조공단', 'contact': '132', 'what': '무료 법률 상담'}
          ],
        });
      }),
    );
    await t.pumpWidget(_app(CounselScreen(api: api, startTextOnly: true)));
    await t.tap(find.text('방금 피해를 알았어요'));
    await t.pumpAndSettle();
    await t.tap(find.text('사기 유형 고르기 (선택)'));
    await t.pumpAndSettle();
    await t.tap(find.text('전세사기'));
    await t.pumpAndSettle();
    expect(find.text('유형 바꾸기'), findsOneWidget);
    await t.enterText(find.byType(TextField), '보증금을 못 받았어요 (가상)');
    await t.tap(find.text('말하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('맞아요, 확인 맡기기'));
    await t.pumpAndSettle();
    expect(sent!['fraud_type'], 'jeonse');
    expect(find.text('사기 유형: 명의도용 대출'), findsOneWidget);
    expect(find.textContaining('AI가 정리한 안내'), findsOneWidget);
    await t.scrollUntilVisible(find.text('도움받을 곳'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('도움받을 곳'), findsOneWidget);
  });
}
