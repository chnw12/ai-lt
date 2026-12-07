import 'package:ai_lt/guide/guide_api.dart';
import 'package:ai_lt/guide/status_read_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// 아래 글은 모두 가상 사건이다
const _table = '접수일\n2099.01.02\n일자\t시각\t기일구분\t결과\n'
    '2099.03.04\t10:00\t공판기일\t변론종결\n2099.04.05\t10:00\t선고기일\t\n2099.04.06\t피고인에게 통지서 송달';

void main() {
  test('표 줄은 같은 줄의 설명을 날짜에 붙인다', () {
    expect(tableDates(_table), [('2099.03.04', '10:00 공판기일 변론종결'), ('2099.04.05', '10:00 선고기일')]);
    expect(tableDates('처분일 2099.12.01'), isEmpty);
    expect(tableDates('$_table\n2099.04.05\t선고기일(법정 10:00)').length, 2);
  });

  test('근거 글이 뜻이 없으면 표의 줄로 바꾼다', () {
    final rows = tableDates(_table);
    expect(clearerQuote(Outcome.indicted, '피고인선택', rows), '2099.04.05 10:00 선고기일');
    expect(clearerQuote(Outcome.indicted, '공판기일', rows), '공판기일');
  });
}
