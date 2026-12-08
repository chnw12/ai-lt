// 1:1 상담 화면 흐름 테스트. 서버는 가짜 응답(MockClient)으로 대신한다. 가상 사건만 사용.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> _answer() => {
      'stage': 'police',
      'stage_label': '경찰 수사 중 · 통지서 받음',
      'reply': '불송치 통지서를 받으셨군요.',
      'todo': ['통지서 이유 확인하기', '입금 확인증 준비하기', '이의신청서 준비하기'],
      'deadlines': [
        {'name': '이의신청 기간', 'value': '3개월 이내', 'source_id': 'law:형사소송법:제245조의7'}
      ],
      'citations': [
        {
          'id': 'law:형사소송법:제245조의7',
          'title': '형사소송법 제245조의7(고소인등의 이의신청)',
          'quote': '통지를 받은 날부터 3개월 이내에 하여야 한다.',
          'url': null
        }
      ],
      'questions': ['통지서를 받은 날짜가 언제예요?'],
      'doc_hint': '이의신청서',
      'how_made': [
        {'name': '접수 정리', 'did': '정리', 'status': 'done'},
        {'name': '인용 확인', 'did': '근거 1개 통과', 'status': 'done'},
      ],
      'removed_claims': 0,
      'disclaimer': '절차 정보 안내예요.',
    };

/// 테스트에서는 도트 애니메이션을 멈춘다 (폰의 "애니메이션 줄이기"와 같은 상태).
/// 계속 도는 애니메이션이 있으면 pumpAndSettle 이 끝나지 않기 때문.
Widget _app(Widget home) => MaterialApp(
      home: home,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
    );

void main() {
  testWidgets('가린 내용 미리보기 → 확인 맡기기 → 답변 카드', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Map<String, dynamic>? sent;
    final client = MockClient((req) async {
      sent = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
      expect(req.url.path, '/counsel');
      return http.Response.bytes(utf8.encode(jsonEncode(_answer())), 200,
          headers: {'content-type': 'application/json'});
    });
    final api = CounselApi(client: client, baseUrl: 'https://test.example');

    await tester.pumpWidget(_app(CounselScreen(api: api)));
    expect(find.textContaining('지금 어떤 상황이세요?'), findsOneWidget);

    await tester.tap(find.text('이미 신고·재판이 진행 중이에요'));
    await tester.pump();
    await tester.tap(find.text('경찰 수사 중'));
    await tester.pump();

    await tester.enterText(find.byType(TextField),
        '불송치 통지서가 왔어요. 제 번호는 010-1234-5678 이고 계좌는 123456-01-234567');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle(); // 상담 메모 카드까지 자동으로 내려감

    // 상담 메모: 가린 글이 보이고, 몇 곳 가렸는지 알려준다
    expect(find.text('상담 메모 (확인 맡기기 전)'), findsOneWidget);
    expect(find.textContaining('■■■'), findsWidgets);
    expect(find.textContaining('2곳을 ■■■ 로 가린 채로'), findsOneWidget);

    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.pumpAndSettle();

    // 서버로 간 글에는 전화번호·계좌가 없다
    final body = jsonEncode(sent);
    expect(body.contains('010-1234-5678'), isFalse);
    expect(body.contains('123456-01-234567'), isFalse);
    expect(sent!['stage'], 'police');

    // 답변 카드
    expect(find.text('경찰 수사 중 · 통지서 받음'), findsOneWidget);
    expect(find.text('1. 통지서 이유 확인하기'), findsOneWidget);
    expect(find.text('이의신청 기간'), findsOneWidget);
    expect(find.text('3개월 이내'), findsOneWidget);
    expect(find.textContaining('형사소송법 제245조의7'), findsOneWidget);
    expect(find.text('서류 초안 만들기 ›'), findsOneWidget);
    expect(find.text('상담 내용으로 이의신청서 초안을 써 드려요'), findsOneWidget);
    expect(find.text('절차 정보 안내예요.'), findsOneWidget);
  });

  testWidgets('답변 뒤에는 아래 입력 영역을 누르거나 끌어서 접고 펼 수 있다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final api = CounselApi(
        baseUrl: 'https://t.example',
        client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(_answer())), 200,
            headers: {'content-type': 'application/json'})));

    await tester.pumpWidget(_app(CounselScreen(api: api)));
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    expect(find.text('▼ 아래로 접기'), findsNothing); // 답변 전에는 손잡이 없음
    await tester.enterText(find.byType(TextField), '35만원 보냈어요 (가상)');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('▼ 아래로 접기'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('▲ 입력 펼치기'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.fling(find.text('▼ 아래로 접기'), const Offset(0, 80), 800);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.fling(find.text('▲ 입력 펼치기'), const Offset(0, -80), 800);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('상담사 질문은 접두어 없이 대화창에 상담사 말로 따로 보인다', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final answer = _answer()..['questions'] = ['통지서를 받은 날짜가 언제예요?', '입금 확인증이 있나요?'];
    final api = CounselApi(
        baseUrl: 'https://t.example',
        client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
            headers: {'content-type': 'application/json'})));

    await tester.pumpWidget(_app(CounselScreen(api: api)));
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '35만원 보냈어요 (가상)');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle();
    expect(find.text('통지서를 받은 날짜가 언제예요?'), findsNothing); // 답변 전에는 없음
    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.pumpAndSettle();

    expect(find.text('통지서를 받은 날짜가 언제예요?'), findsOneWidget);
    expect(find.text('입금 확인증이 있나요?'), findsOneWidget);
    expect(find.textContaining('상담사 질문'), findsNothing);
    // 답변 카드(마지막 안내 문구)보다 아래, 대화창에 나온다
    expect(tester.getTopLeft(find.text('통지서를 받은 날짜가 언제예요?')).dy,
        greaterThan(tester.getTopLeft(find.text('절차 정보 안내예요.')).dy));
  });

  testWidgets('다음 말을 보내도 상담사 질문은 대화창에 한 번만 남고 기록으로 보낸다', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const q = '통지서를 받은 날짜가 언제예요?';
    final sent = <Map<String, dynamic>>[];
    final api = CounselApi(
        baseUrl: 'https://t.example',
        client: MockClient((req) async {
          sent.add(jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>);
          final answer = _answer();
          if (sent.length > 1) answer['questions'] = <String>[];
          return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
              headers: {'content-type': 'application/json'});
        }));

    Future<void> say(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.text('말하기'));
      await tester.pumpAndSettle();
    }

    Future<void> confirm() async {
      await tester.tap(find.text('맞아요, 확인 맡기기'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(_app(CounselScreen(api: api)));
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    await say('35만원 보냈어요 (가상)');
    await confirm();
    expect(find.text(q), findsOneWidget);

    await say('어제 받았어요 (가상)');
    expect(find.text(q), findsOneWidget);
    expect(tester.getTopLeft(find.text(q)).dy,
        lessThan(tester.getTopLeft(find.text('어제 받았어요 (가상)').first).dy));

    await confirm();
    expect(find.text(q), findsOneWidget);
    expect(jsonEncode(sent.last).split(q).length - 1, 1);
  });

  for (final hasQuestion in [true, false]) {
    testWidgets('답변 뒤 입력칸을 누르면 ${hasQuestion ? '상담사 질문이' : '질문이 없으면 일반 문구가'} 대화창에 보인다',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 9000);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      const q = '통지서를 받은 날짜가 언제예요?';
      const generic = '더 궁금한 게 있으면 적어 주세요.';
      final answer = _answer();
      if (!hasQuestion) answer['questions'] = <String>[];
      final api = CounselApi(
          baseUrl: 'https://t.example',
          client: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
              headers: {'content-type': 'application/json'})));

      await tester.pumpWidget(_app(CounselScreen(api: api)));
      await tester.tap(find.text('방금 피해를 알았어요'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '35만원 보냈어요 (가상)');
      await tester.tap(find.text('말하기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('맞아요, 확인 맡기기'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '어제');
      await tester.pumpAndSettle();
      expect(find.text(q), hasQuestion ? findsOneWidget : findsNothing);
      expect(find.text(generic), hasQuestion ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('보낸 말을 누르면 그때 받은 답변이 창에 다시 뜬다', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var calls = 0;
    final api = CounselApi(
        baseUrl: 'https://t.example',
        client: MockClient((_) async {
          calls++;
          final answer = _answer()
            ..['stage_label'] = '위치 $calls'
            ..['todo'] = ['할 일 $calls'];
          return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
              headers: {'content-type': 'application/json'});
        }));

    Future<void> ask(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.text('말하기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('맞아요, 확인 맡기기'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(_app(CounselScreen(api: api)));
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    await ask('첫 번째 말 (가상)');
    expect(find.text('눌러서 이 말의 답변 다시 보기'), findsNothing); // 카드가 보이는 답은 제외

    // 입력칸을 눌러 카드가 사라지면 방금 답도 다시 볼 수 있다
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.text('1. 할 일 1'), findsNothing);
    await tester.tap(find.text('첫 번째 말 (가상)'));
    await tester.pumpAndSettle();
    expect(find.text('1. 할 일 1'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await ask('두 번째 말 (가상)');
    await tester.tap(find.text('첫 번째 말 (가상)'));
    await tester.pumpAndSettle();
    expect(find.text('이전 답변'), findsOneWidget);
    expect(find.text('위치 1'), findsOneWidget);
    expect(find.text('1. 할 일 1'), findsOneWidget);

    // 창 안의 펼치기도 바로 반영된다
    final sheet = find.byType(BottomSheet);
    Finder inSheet(String s) => find.descendant(of: sheet, matching: find.textContaining(s));
    await tester.ensureVisible(inSheet('이 답은 어떻게 나왔나요? ▼'));
    await tester.tap(inSheet('이 답은 어떻게 나왔나요? ▼'));
    await tester.pumpAndSettle();
    expect(inSheet('이 답은 어떻게 나왔나요? ▲'), findsOneWidget);
  });

  testWidgets('내 사건 조회 버튼은 재판 중·판결 이후에만 보인다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const button = '내 사건 조회로 지금 상황 가져오기';
    final cases = {null: false, '경찰 수사 중': false, '검찰 처분': false, '재판 중': true, '판결 이후': true};

    for (final entry in cases.entries) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const CounselScreen()));
      if (entry.key == null) {
        await tester.tap(find.text('방금 피해를 알았어요')); // 고소 전
      } else {
        await tester.tap(find.text('이미 신고·재판이 진행 중이에요'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(entry.key!));
      }
      await tester.pumpAndSettle();
      expect(find.text(button), entry.value ? findsOneWidget : findsNothing,
          reason: entry.key ?? '고소 전');
    }
  });

  testWidgets('서버가 바쁘면 안내를 보여주고 다시 맡길 수 있다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      if (calls == 1) {
        return http.Response.bytes(
            utf8.encode(jsonEncode({'detail': '지금 AI 사용량이 잠시 꽉 찼어요. 1분쯤 뒤에 다시 시도해 주세요.'})),
            503);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(_answer())), 200);
    });
    await tester.pumpWidget(_app(CounselScreen(api: CounselApi(client: client, baseUrl: 'https://t'))));

    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '중고거래로 35만원 보냈는데 연락이 끊겼어요');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle(); // 상담 메모 카드까지 자동으로 내려감
    await tester.tap(find.text('맞아요, 확인 맡기기'));
    await tester.pumpAndSettle();

    expect(find.textContaining('AI 사용량이 잠시 꽉 찼어요'), findsOneWidget);
    await tester.tap(find.text('다시 맡기기'));
    await tester.pumpAndSettle();
    expect(find.text('1. 통지서 이유 확인하기'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('글로만 보기로 바꿔도 입력한 글이 남아 있다', (tester) async {
    await tester.pumpWidget(_app(CounselScreen(
        api: CounselApi(
            client: MockClient((_) async => http.Response('', 500)), baseUrl: 'https://t'))));
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '쓰던 글');
    await tester.tap(find.text('글로만 보기'));
    await tester.pump();
    expect(find.text('도트로 보기'), findsOneWidget);
    expect(find.text('쓰던 글'), findsOneWidget);
    await tester.tap(find.text('도트로 보기'));
    await tester.pump();
    expect(find.text('글로만 보기'), findsOneWidget);
    expect(find.text('쓰던 글'), findsOneWidget);
  });

  testWidgets('애니메이션을 켠 채로도 상담실이 그려지고 홈을 누르면 첫 화면으로', (tester) async {
    final screen = CounselScreen(
        api: CounselApi(
            client: MockClient((_) async => http.Response('', 500)), baseUrl: 'https://t'));
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
                child: const Text('첫 화면')))));
    await tester.tap(find.text('첫 화면'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2)); // 숨쉬기·김·구름이 돌아도 오류 없음
    expect(find.bySemanticsLabel('책상 너머에서 이야기를 듣는 상담사'), findsOneWidget);
    expect(find.text('◀ 뒤로'), findsOneWidget);
    expect(find.text('글로만 보기'), findsOneWidget);
    expect(find.text('처음부터'), findsNothing);
    await tester.tap(find.text('방금 피해를 알았어요'));
    await tester.pump(const Duration(milliseconds: 400)); // 끄덕이는 중
    await tester.tap(find.text('홈'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('첫 화면'), findsOneWidget);
    expect(find.byType(CounselScreen), findsNothing);
  });

  testWidgets('폰 뒤로가기는 한 단계씩 뒤로, 맨 처음 화면에서만 나간다', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => CounselScreen(
                        startTextOnly: true,
                        api: CounselApi(
                            client: MockClient((_) async => http.Response('', 500)),
                            baseUrl: 'https://t')))),
                child: const Text('첫 화면')))));
    await tester.tap(find.text('첫 화면'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이미 신고·재판이 진행 중이에요'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('재판 중'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '쓰던 글 (가상)');
    await tester.tap(find.text('말하기'));
    await tester.pumpAndSettle();

    // 확인 화면 → 이야기 화면 (적은 글은 입력칸에 다시)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('말하기'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '쓰던 글 (가상)');

    // 이야기 화면 → 처음 화면
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('이미 신고·재판이 진행 중이에요'), findsOneWidget);

    // 처음 화면 → 상담에서 나감
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('첫 화면'), findsOneWidget);
    expect(find.byType(CounselScreen), findsNothing);
  });
}
