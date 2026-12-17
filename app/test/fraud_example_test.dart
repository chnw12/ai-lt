import 'package:ai_lt/guide/fraud_type_picker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('모든 사기 유형에 서로 다른 입력 예시가 있다', () {
    expect(fraudExamples.keys.toSet(), fraudTypes.map((t) => t.$1).toSet());
    expect(fraudExamples.values.toSet().length, fraudTypes.length);
  });
}
