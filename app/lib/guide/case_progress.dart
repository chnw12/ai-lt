// 내 사건 조회에서 읽은 "재판이 어디까지 왔는지" (5주차). 법원 조회 표의 날짜 줄에서 낱말 규칙으로만 찾는다(AI 없음).
// 날짜는 화면에 적힌 그대로 보여주고 계산하지 않는다. 사건에 저장할 타임라인 줄도 같이 만든다.
// 이 파일을 빼려면: status_read_screen.dart 의 CaseProgress 쓰는 곳과 counsel_screen.dart 의 _applyProgress 를 지우면 된다.
import 'guide_api.dart';

class ProgressEvent {
  const ProgressEvent(this.date, this.text, this.planned);
  final DateTime? date;
  final String text; // 예: "변론종결", "선고기일 제405호 법정 10:00"
  final bool planned; // 아직 안 지난 날짜
}

class CaseProgress {
  const CaseProgress({
    required this.headline,
    required this.detail,
    required this.events,
    required this.awaitingVerdict,
  });
  final String headline; // 한 줄 요약
  final String detail; // 날짜 포함 설명
  final List<ProgressEvent> events;
  final bool awaitingVerdict; // 변론이 끝나고 선고를 기다리는 중
}

DateTime? _parse(String d) {
  final m = RegExp(r'(\d{4})\.(\d{2})\.(\d{2})').firstMatch(d);
  if (m == null) return null;
  return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
}

/// rows: (날짜 "2026.12.22", 내용). 재판(기소) 결과로 읽었을 때만 만든다.
CaseProgress? readProgress(Outcome outcome, List<(String, String)> rows, {DateTime? now}) {
  if (outcome != Outcome.indicted && outcome != Outcome.verdict) return null;
  final today = now ?? DateTime.now();
  bool isPlanned(DateTime? d) => d != null && !d.isBefore(DateTime(today.year, today.month, today.day));

  (String, String)? closing;
  (String, String)? sentence;
  (String, String)? lastTrial;
  for (final r in rows) {
    final w = r.$2;
    if (RegExp('변론\\s*종결').hasMatch(w)) {
      if (closing == null || r.$1.compareTo(closing.$1) > 0) closing = r;
    }
    if (w.contains('선고기일') && !w.contains('변론재개')) {
      if (sentence == null || r.$1.compareTo(sentence.$1) > 0) sentence = r;
    }
    if (w.contains('공판기일')) {
      if (lastTrial == null || r.$1.compareTo(lastTrial.$1) > 0) lastTrial = r;
    }
  }
  if (closing == null && sentence == null && lastTrial == null) return null;

  final events = <ProgressEvent>[];
  if (lastTrial != null) {
    final d = _parse(lastTrial.$1);
    events.add(ProgressEvent(d, '공판기일 ${_short(lastTrial.$2)}', isPlanned(d)));
  }
  if (closing != null) {
    events.add(ProgressEvent(_parse(closing.$1), '변론종결', false));
  }
  if (sentence != null) {
    final d = _parse(sentence.$1);
    events.add(ProgressEvent(d, '선고기일 ${_short(sentence.$2)}', isPlanned(d)));
  }

  final awaiting = closing != null &&
      sentence != null &&
      sentence.$1.compareTo(closing.$1) >= 0 &&
      outcome == Outcome.indicted;
  if (awaiting) {
    final past = !isPlanned(_parse(sentence.$1));
    return CaseProgress(
      headline: past ? '변론이 끝났고 선고기일이 지났어요' : '변론이 끝나고 선고를 기다리는 중이에요',
      detail: '변론종결 ${closing.$1} · 선고기일 ${sentence.$1}'
          '${past ? '\n선고 결과가 나왔는지 법원 사건검색에서 확인해 주세요.' : ''}',
      events: events,
      awaitingVerdict: true,
    );
  }
  if (lastTrial != null || closing != null) {
    return CaseProgress(
      headline: '재판이 진행 중이에요',
      detail: [
        if (lastTrial != null) '가장 최근 공판기일 ${lastTrial.$1}',
        if (sentence != null) '선고기일 ${sentence.$1}',
      ].join(' · '),
      events: events,
      awaitingVerdict: false,
    );
  }
  return null;
}

String _short(String what) =>
    what.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^(공판기일|선고기일)\s*'), '').trim();
