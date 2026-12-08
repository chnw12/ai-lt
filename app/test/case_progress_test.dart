// 법원 조회 표 줄에서 재판 진행 상황 읽기. 가상 사건만 사용.
import 'package:ai_lt/guide/case_progress.dart';
import 'package:ai_lt/guide/guide_api.dart';
import 'package:flutter_test/flutter_test.dart';

const _rows = [
  ('2026.10.06', '공판기일 제405호 법정 속행'),
  ('2026.11.24', '공판기일 제405호 법정 변론종결'),
  ('2026.12.22', '선고기일(제405호 법정 10:00)'),
  ('2026.09.10', '선고기일 제405호 법정 (기일외)변론재개(속행)'),
];

void main() {
  final now = DateTime(2026, 12, 8);

  test('변론종결 + 선고기일이면 선고를 기다리는 중', () {
    final p = readProgress(Outcome.indicted, _rows, now: now)!;
    expect(p.awaitingVerdict, isTrue);
    expect(p.headline, '변론이 끝나고 선고를 기다리는 중이에요');
    expect(p.detail, '변론종결 2026.11.24 · 선고기일 2026.12.22');
    expect(p.events.last.planned, isTrue);
  });

  test('변론종결이 없으면 재판 진행 중', () {
    final p = readProgress(Outcome.indicted, [_rows[0], _rows[3]], now: now)!;
    expect(p.awaitingVerdict, isFalse);
    expect(p.headline, '재판이 진행 중이에요');
  });

  test('판결 결과로 읽었으면 진행 상황을 만들지 않는다', () {
    expect(readProgress(Outcome.verdict, _rows, now: now), isNull);
  });
}
