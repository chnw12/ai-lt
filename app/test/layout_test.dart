// 작은 화면(320dp)·글자 확대(1.0/1.5/2.0배)·키보드가 올라온 상태에서 화면이 넘치지(Overflow) 않는지 본다.
// Overflow 는 Flutter 가 예외로 알려 주므로, 예외 없이 끝나면 통과다.
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/data/models.dart';
import 'package:ai_lt/guide/followup_screen.dart';
import 'package:ai_lt/main.dart';
import 'package:ai_lt/qa/qa_screen.dart';
import 'package:ai_lt/screens/emergency_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sizes = [Size(320, 568), Size(360, 740), Size(412, 915)];
const _scales = [1.0, 1.5, 2.0];

Map<String, Object?> _answer() => {
      'stage': 'police',
      'stage_label': '경찰 수사 중',
      'reply': '불송치 통지서를 받으셨군요. 천천히 하나씩 해 봐요.',
      'todo': ['통지서 이유 확인하기', '입금 확인증 준비하기', '이의신청서 준비하기'],
      'deadlines': [
        {'name': '이의신청 기간', 'value': '법령에서 확인된 값', 'source_id': 'x'}
      ],
      'citations': [
        {'id': 'x', 'title': '형사소송법 제245조의7', 'quote': '조문 글', 'url': null}
      ],
      'questions': ['통지서를 받은 날짜가 언제예요?'],
      'doc_hint': '이의신청서',
      'how_made': [
        {'name': '접수 정리', 'did': '정리', 'status': 'done'}
      ],
      'fraud_type': 'secondhand',
      'fraud_label': '중고거래 사기',
      'type_tips': ['입금 내역 캡처하기', '판매자 계정 화면 저장하기'],
      'tips_by_ai': false,
      'type_help': [
        {'name': '더치트', 'contact': 'thecheat.co.kr', 'what': '사기 계좌 조회'}
      ],
      'removed_claims': 0,
      'disclaimer': '절차 정보 안내예요.',
    };

Widget _app(Widget home, double scale) => MaterialApp(
      home: home,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
          child: child!),
    );

void _surface(WidgetTester t, Size s, {double keyboard = 0}) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(t.view.reset);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 100, scrollable: find.byType(Scrollable).first);
  }
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
}

void main() {
  for (final size in _sizes) {
    for (final scale in _scales) {
      final tag = '${size.width.toInt()}x${size.height.toInt()} 글자 $scale배';

      testWidgets('홈·긴급 대응·질문 채팅·결과 고르기 넘침 없음 · $tag', (t) async {
        _surface(t, size);
        await t.pumpWidget(_app(const HomeScreen(), scale));
        await t.pump();
        await t.pumpWidget(_app(const EmergencyScreen(), scale));
        await t.pump();
        await t.pumpWidget(_app(const QaScreen(stage: CaseStage.police), scale));
        await t.pump();
        await t.pumpWidget(_app(const FollowupScreen(stage: CaseStage.police), scale));
        await t.pump();
      });

      testWidgets('상담: 시작 → 이야기(키보드) → 확인 → 답변 / 오류 넘침 없음 · $tag', (t) async {
        _surface(t, size);
        var calls = 0;
        final api = CounselApi(
            baseUrl: 'https://t',
            client: MockClient((_) async {
              calls++;
              if (calls == 1) {
                return http.Response.bytes(utf8.encode(jsonEncode({'detail': '연결이 불안정해요'})), 503);
              }
              return http.Response.bytes(utf8.encode(jsonEncode(_answer())), 200,
                  headers: {'content-type': 'application/json'});
            }));
        await t.pumpWidget(_app(CounselScreen(api: api), scale));
        await t.pump();
        await _tap(t, find.text('이미 신고·재판이 진행 중이에요'));
        await t.pump();
        await _tap(t, find.text('재판 중'));
        await t.pump();
        // 키보드가 올라온 이야기 적기
        t.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
        await t.pump();
        await t.enterText(find.byType(TextField), '중고거래로 35만원 보냈어요 (가상)');
        await t.pump();
        t.view.viewInsets = FakeViewPadding.zero;
        await _tap(t, find.text('말하기'));
        await t.pumpAndSettle();
        await _tap(t, find.text('맞아요, 확인 맡기기'));
        await t.pumpAndSettle();
        // 첫 요청은 오류 → 오류 화면에서 입력이 남아 있다가, 다시 시도하면 답변
        expect(find.text('적은 내용은 그대로 남아 있어요.'), findsOneWidget);
        for (var i = 0; i < 60; i++) { // 재시도 간격이 지난 뒤
          await t.pump(const Duration(seconds: 1));
        }
        await _tap(t, find.text('다시 시도'));
        await t.pumpAndSettle();
        await t.drag(find.byType(Scrollable).first, const Offset(0, 4000));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.text('지금 가장 먼저 할 일'), 100,
            scrollable: find.byType(Scrollable).first);
        expect(find.text('지금 가장 먼저 할 일'), findsOneWidget);
        // 답변을 끝까지 내려 본다
        await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
        await t.pumpAndSettle();
      });
    }
  }
}
