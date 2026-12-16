import 'package:flutter_test/flutter_test.dart';
import 'package:ai_lt/guide/paste_compact.dart';

void main() {
  test('중복 줄·빈 줄·포함된 짧은 줄을 합친다', () {
    final t = '2026.12.01.  선고기일 지정 안내\n\n2026.12.01. 선고기일 지정 안내\n선고기일 지정 안내\n일반내용';
    expect(compactPaste(t), '2026.12.01. 선고기일 지정 안내\n일반내용');
  });
  test('길면 날짜·단계 줄을 남기고 최근 줄 우선', () {
    final filler = [for (var i = 0; i < 400; i++) '안내문구 번호$i 가나다라마바사아자차카타파하'];
    final t = ['2026.01.02. 불송치 결정', ...filler, '2026.12.01. 선고기일'].join('\n');
    final out = compactPaste(t);
    expect(out.length <= kStatusLimit, true);
    expect(out.contains('2026.01.02. 불송치 결정'), true);
    expect(out.contains('2026.12.01. 선고기일'), true);
  });
}
