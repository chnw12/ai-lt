// 서버 counsel/redact.py 와 같은 규칙인지 확인 (12/16): 인증번호·핀·상세 주소. 가상 값만.
import 'package:ai_lt/counsel/redactor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final r = Redactor();
  for (final (raw, leak) in [
    ('인증번호는 123456입니다', '123456'),
    ('OTP: 884211', '884211'),
    ('핀번호 1234-5678-9012-3456', '9012'),
    ('문화상품권 1234-5678-9012-123456', '123456'),
    ('서울특별시 강남구 테헤란로 123 4층 502호', '테헤란로'),
    ('경기도 성남시 분당구 판교로 12-3', '판교로'),
    ('역삼동 123-4번지', '123-4'),
    ('비밀번호는 4455667', '4455667'),
  ]) {
    test('가린다: $raw', () {
      final o = r.redact(raw);
      expect(o.count, greaterThanOrEqualTo(1));
      expect(o.text.contains(leak), isFalse);
    });
  }
  test('보통 글은 그대로', () {
    for (final t in ['정도로 100원 보냈고 2026-11-02에 35만원', '3층에서 만나기로 했어요', '1번 출구 앞에서 거래']) {
      expect(r.redact(t).text, t);
    }
  });
}
