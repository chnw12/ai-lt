// 검증 상태 표시: 근거 0개·조회 실패면 완료라고 하지 않는다.
import 'dart:async';
import 'dart:convert';

import 'package:ai_lt/counsel/counsel_api.dart';
import 'package:ai_lt/counsel/counsel_screen.dart';
import 'package:ai_lt/counsel/verification_box.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String text(Verification v) => v.lines.map((l) => '${l.$1} ${l.$2}').join('\n');

  test('안내 생략과 검토 범위 초과는 추가 AI 검토 완료가 아니다', () {
    final skipped = Verification.from(null, citations: 0, reviewStatus: 'skipped');
    expect(skipped.overall, 'none');
    expect(text(skipped), isNot(contains('추가 AI 검토 완료')));
    final partial = Verification.from(null, citations: 1, reviewStatus: 'partial');
    expect(partial.overall, 'partial');
    expect(partial.review, 'partial');
  });

  test('정상·일부·전체 실패·해당 없음', () {
    expect(text(const Verification('done', 2, 'done', 'done', 'done')), contains('✓ 법령 원문 확인 2건'));
    expect(text(const Verification('partial', 1, 'done', 'done', 'partial')), contains('확인되지 않은 내용'));
    final failed = text(const Verification('failed', 0, 'held', 'done', 'held'));
    expect(failed, allOf(contains('법령 원문 확인 실패'), contains('전체 검증 보류')));
    expect(text(const Verification('none', 0, 'none', 'none', 'none')), contains('해당 없음'));
  });

  test('옛 서버 응답: 근거 0개면 검토가 통과여도 보류', () {
    final v = Verification.from(null, citations: 0, reviewStatus: 'passed');
    expect(v.overall, 'held');
  });

  testWidgets('조회 실패면 안내와 다시 확인 버튼', (t) async {
    var pressed = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: VerificationBox(const Verification('failed', 0, 'held', 'held', 'held', failedQueries: ['형법 제347조']),
                onRetry: () => pressed++))));
    expect(find.textContaining('현재 법령 정보를 확인하지 못했어요'), findsOneWidget);
    await t.tap(find.text('법령 다시 확인하기'));
    expect(pressed, 1);
  });

  test('법령 다시 확인은 /laws/recheck 만 부르고 답 글은 그대로다', () async {
    final paths = <String>[];
    final api = GuideApi(
        baseUrl: 'https://t',
        client: MockClient((req) async {
          paths.add(req.url.path);
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'articles': [{'title': '형법 제347조', 'quote': '가상 조문'}],
                'verification': {'law': 'done', 'law_count': 2, 'citation': 'done', 'review': 'done', 'overall': 'partial'},
                'note': '새 조문 안내'
              })),
              200);
        }));
    final a = QaAnswer('원래 답', [], [], 'general', '', null,
        {'law': 'partial', 'law_count': 1, 'citation': 'done', 'review': 'done', 'overall': 'partial', 'failed_queries': ['형법 제347조']});
    final (articles, v) = await api.recheckLaws(a.verification);
    final b = a.rechecked(articles, v);
    expect(paths, ['/laws/recheck']);
    expect(b.answer, '원래 답');
    expect(b.citations.single.title, contains('형법 제347조'));
    expect(b.verification.note, '새 조문 안내');
  });

  testWidgets('답을 기다리다 화면을 나가도 오류가 없다', (t) async {
    final gate = Completer<http.Response>();
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.push(
                    c,
                    MaterialPageRoute<void>(
                        builder: (_) => CounselScreen(
                            api: CounselApi(baseUrl: 'https://t', client: MockClient((_) => gate.future)),
                            justScammed: true,
                            startTextOnly: true))),
                child: const Text('열기')))));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '가상 사건');
    await t.tap(find.text('말하기'));
    await t.pumpAndSettle();
    await t.tap(find.text('맞아요, 확인 맡기기'));
    await t.pump();
    Navigator.of(t.element(find.byType(CounselScreen))).pop();
    await t.pump(const Duration(seconds: 1));
    gate.complete(http.Response('{}', 500));
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

}
