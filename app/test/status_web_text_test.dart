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

  test('길면 송달 줄부터 빼고 기본 내용과 재판 결과를 남긴다', () {
    final text = [
      '사건번호 2099고단1',
      for (var i = 0; i < 300; i++) '2099.01.02 피고인에게 서류 $i 송달',
      '2099.03.04 선고기일 징역',
      for (var i = 300; i < 600; i++) '2099.04.05 피고인에게 서류 $i 송달',
    ].join('\n');
    final out = fitScreenText(text);
    expect(out.length, lessThanOrEqualTo(5000));
    expect(out, startsWith('사건번호 2099고단1'));
    expect(out, contains('선고기일 징역'));
    expect(out, contains('서류 599 송달'));
  });

  test('검색 입력 화면은 담지 않는다', () {
    expect(looksLikeResult('사건번호로 검색\n자동입력방지문자'), isFalse);
    expect(looksLikeResult('사건번호\n2099고단1\n접수일'), isTrue);
  });
}
