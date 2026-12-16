// 붙여넣은 사건 조회 글을 글자 제한(서버 5000자) 안에 최대한 많이 담도록 줄인다.
// 개인정보 가림(Redactor)을 먼저 한 글에만 쓴다. 날짜·단계가 든 줄은 마지막까지 남긴다.
const int kStatusLimit = 5000;

final _keyLine = RegExp(r'(?:19|20)\d{2}\s*[.\-/년]\s*\d{1,2}|불송치|송치|기소|불기소|공소|선고|기일|판결|수사중지|혐의없음|각하|결정|통지|항고|이의');

String compactPaste(String text, [int limit = kStatusLimit]) {
  // 1) 줄 단위 정리: 공백 모으기, 빈 줄 없애기, 똑같은 줄 한 번만
  final seen = <String>{};
  var lines = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.replaceAll(RegExp(r'[ \t ]+'), ' ').trim();
    if (line.isEmpty) continue;
    if (seen.add(line.replaceAll(' ', ''))) lines.add(line);
  }
  // 2) 더 긴 줄 안에 그대로 들어 있는 짧은 줄은 뺀다 (예: "선고기일" ⊂ "2026.12.01 선고기일 ...")
  final keep = List<bool>.filled(lines.length, true);
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].length < 8) continue;
    for (var j = 0; j < lines.length; j++) {
      if (i != j && keep[j] && lines[j].length > lines[i].length && lines[j].contains(lines[i])) {
        keep[i] = false;
        break;
      }
    }
  }
  lines = [for (var i = 0; i < lines.length; i++) if (keep[i]) lines[i]];

  int total(Iterable<String> ls) => ls.fold<int>(0, (a, l) => a + l.length + 1);
  if (total(lines) <= limit) return lines.join('\n');

  // 3) 그래도 길면 단계·날짜 줄을 먼저, 그다음 나머지를 최근(아래) 줄부터 채운다
  final chosen = <int>{};
  var used = 0;
  for (final key in [true, false]) {
    for (var i = lines.length - 1; i >= 0; i--) {
      if (_keyLine.hasMatch(lines[i]) != key) continue;
      final cost = lines[i].length + 1;
      if (used + cost > limit) continue;
      chosen.add(i);
      used += cost;
    }
  }
  final out = [for (var i = 0; i < lines.length; i++) if (chosen.contains(i)) lines[i]];
  return out.join('\n');
}
