import 'package:ai_lt/counsel/redactor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final r = Redactor(knownNames: ['김철수']);
  const m = Redactor.mask;

  test('개인정보를 가린다', () {
    expect(r.redact('010-1234-5678로 연락').text, '$m로 연락');
    expect(r.redact('국민 123456-01-234567 계좌').text, '국민 $m 계좌');
    expect(r.redact('900101-1234567').text, m);
    expect(r.redact('a.b@test.com').text, m);
    expect(r.redact('2026고단1234 사건').text, '$m 사건');
    expect(r.redact('판매자 김철수가').text, '판매자 $m가');
  });

  test('날짜·금액은 그대로 둔다', () {
    for (final s in ['2026년 11월 2일', '2026-11-02', '35만원', '350000원']) {
      final res = r.redact(s);
      expect(res.text, s);
      expect(res.count, 0);
    }
  });
}
