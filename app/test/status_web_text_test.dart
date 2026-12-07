import 'package:ai_lt/guide/status_web_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// 아래 글은 모두 가상 사건이다
void main() {
  test('새 화면의 처음 보는 줄만 덧붙인다', () {
    final lines = <String>[];
    addScreenText(lines, '사건번호\n2099고단1\n접수일');
    addScreenText(lines, '접수일\n\n2099.01.02 공판기일');
    expect(lines, ['사건번호', '2099고단1', '접수일', '2099.01.02 공판기일']);
  });

  test('길면 앞과 뒤를 남겨 5000자에 맞춘다', () {
    final out = fitScreenText('${'a' * 6000}끝');
    expect(out.length, lessThanOrEqualTo(5000));
    expect(out.endsWith('끝'), isTrue);
  });

  test('검색 입력 화면은 담지 않는다', () {
    expect(looksLikeResult('사건번호로 검색\n자동입력방지문자'), isFalse);
    expect(looksLikeResult('사건번호\n2099고단1\n접수일'), isTrue);
  });
}
