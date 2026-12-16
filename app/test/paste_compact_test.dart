import 'dart:convert';

import 'package:ai_lt/counsel/redactor.dart';
import 'package:ai_lt/guide/paste_compact.dart';
import 'package:ai_lt/widgets/send_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('중복 줄·빈 줄·날짜만 붙은 같은 줄을 합친다', () {
    final t = '2026.12.01.  선고기일 지정 안내\n\n2026.12.01. 선고기일 지정 안내\n선고기일 지정 안내\n일반내용';
    expect(compactPaste(t), '2026.12.01. 선고기일 지정 안내\n일반내용');
  });
  test('길면 날짜·단계 줄을 남긴다', () {
    final filler = [for (var i = 0; i < 400; i++) '안내문구 번호$i 가나다라마바사아자차카타파하'];
    final t = ['2026.01.02. 불송치 결정', ...filler, '2026.12.01. 선고기일'].join('\n');
    final out = compactPaste(t);
    expect(out.length <= kStatusLimit, true);
    expect(out.contains('2026.01.02. 불송치 결정'), true);
    expect(out.contains('2026.12.01. 선고기일'), true);
  });

  group('한 줄 입력', () {
    for (final n in [4999, 5000]) {
      test('$n자는 그대로', () {
        final s = '가' * n;
        final r = compactPasteInfo(s);
        expect(r.text, s);
        expect(r.notice, isNull);
      });
    }
    for (final n in [5001, 10001, 50000]) {
      test('$n자는 비지 않고 앞뒤를 남겨 줄인다', () {
        final s = '시작${'가' * (n - 4)}끝말';
        final r = compactPasteInfo(s);
        expect(r.text.length, lessThanOrEqualTo(kStatusLimit));
        expect(r.text.length, greaterThan(4900));
        expect(r.text, startsWith('시작'));
        expect(r.text, endsWith('끝말'));
        expect(r.shortened, 1);
        expect(r.notice, contains('줄였어요'));
      });
    }
  });

  test('딱 맞는 두 줄은 줄바꿈 포함 5000자까지 그대로', () {
    final t = '${'가' * 2500}\n${'나' * 2499}';
    expect(t.length, 5000);
    expect(compactPaste(t), t);
  });
  test('모든 줄이 제한을 넘어도 비지 않는다', () {
    final t = ['가' * 6000, '나' * 7000, '다' * 8000].join('\n');
    final r = compactPasteInfo(t);
    expect(r.text, isNotEmpty);
    expect(r.text.length, lessThanOrEqualTo(kStatusLimit));
  });

  List<String> days() =>
      [for (var i = 1; i <= 28; i++) '2026.11.${i.toString().padLeft(2, '0')}. 공판기일 $i회 ${'내용' * 150}'];
  test('날짜 오름차순: 최근 날짜가 남는다', () {
    final r = compactPasteInfo(days().join('\n'));
    expect(r.text, contains('2026.11.28.'));
    expect(r.text, isNot(contains('2026.11.01.')));
    expect(r.dropped, greaterThan(0));
    expect(r.notice, contains('뺐어요'));
  });
  test('날짜 내림차순: 위에 있는 최근 날짜가 남는다', () {
    final out = compactPaste(days().reversed.join('\n'));
    expect(out, contains('2026.11.28.'));
    expect(out, isNot(contains('2026.11.01.')));
  });
  test('같은 날짜라도 내용이 다르면 둘 다 남는다', () {
    const t = '2026.12.01. 공판기일 연기\n2026.12.01. 배상명령 신청서 접수';
    expect(compactPaste(t), t);
  });

  group('뜻이 다른 문장', () {
    test('포함 관계라는 이유로 지우지 않는다', () {
      const t = '불송치 결정 통지를 받음\n불송치 결정 통지를 받음이라는 안내는 착오';
      expect(compactPaste(t), t);
    });
    test('받음과 받지 않음이 섞이면 둘 다, 순서대로 남는다', () {
      const t = '불송치 통지를 받지 않음\n불송치 통지를 받음\n불송치 통지를 받지 않음';
      expect(compactPaste(t), t);
    });
    test('부정문은 날짜 줄과 겹쳐 보여도 남는다', () {
      const t = '2026.12.01. 통지서를 받지 못함\n통지서를 받지 못함';
      expect(compactPaste(t), t);
    });
    test('길어서 고를 때도 정정 기록은 일반 줄보다 먼저', () {
      final filler = [for (var i = 0; i < 400; i++) '안내문구 번호$i 가나다라마바사아자차카타파하'];
      final t = [...filler.take(200), '정정: 앞의 안내는 다른 사건임', ...filler.skip(200)].join('\n');
      expect(compactPaste(t), contains('정정: 앞의 안내는 다른 사건임'));
    });
  });

  test('개인정보를 가린 뒤에 같아진 줄을 합친다', () {
    final masked = Redactor().redact('문의 안내 전화 010-1234-5678\n문의 안내 전화 010-9876-5432').text;
    final r = compactPasteInfo(masked);
    expect(r.text, isNot(contains('1234')));
    expect(r.text, isNot(contains('9876')));
    expect(r.text.split('\n').length, 1);
    expect(r.merged, 1);
  });

  test('이모지·특수문자 긴 입력: 두 칸 글자를 반으로 자르지 않는다', () {
    for (final pad in ['', 'a']) {
      final s = '$pad${'😀§※' * 4000}';
      final out = compactPaste(s);
      expect(out.length, lessThanOrEqualTo(kStatusLimit));
      expect(utf8.decode(utf8.encode(out)), out); // 짝 잃은 글자가 있으면 달라진다
    }
  });

  test('2만 줄도 1초 안에 끝난다', () {
    final t = [for (var i = 0; i < 20000; i++) '서로 다른 안내 문구 번호 $i 입니다'].join('\n');
    final w = Stopwatch()..start();
    compactPaste(t);
    expect(w.elapsedMilliseconds, lessThan(1000));
  });

  testWidgets('줄인 것이 있으면 보내기 전 창에서 알린다', (t) async {
    final r = compactPasteInfo('가' * 6000);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => confirmSend(c, r.text, notice: r.notice), child: const Text('열기')))));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('send-notice')), findsOneWidget);
    expect(find.textContaining('가운데를 줄였어요'), findsOneWidget);
  });
}
