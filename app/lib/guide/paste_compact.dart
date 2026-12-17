// 붙여넣은 사건 조회 글을 글자 제한(서버 5000자) 안에 최대한 많이 담도록 줄인다.
// 개인정보 가림(Redactor)을 먼저 한 글에만 쓴다.
//
// 원칙
// - 글이 있으면 결과가 비지 않는다. 한 줄이 제한보다 길면 버리지 않고 앞과 뒤를 남겨 줄인다.
// - 똑같은 줄만 합친다. 한 줄이 다른 줄에 '포함'된다는 이유로는 지우지 않는다("받음" ⊂ "받음 아님").
//   예외는 하나: 날짜만 앞에 붙은 완전히 같은 줄이 있을 때.
// - 넘치면 날짜·단계·부정·정정 줄을 먼저, 그 안에서는 실제 날짜가 최근인 줄부터 담는다(위가 최신이든 아래가 최신이든).
const int kStatusLimit = 5000;

class CompactResult {
  const CompactResult(this.text, {this.merged = 0, this.dropped = 0, this.shortened = 0});
  final String text;
  final int merged; // 똑같아서 합친 줄 수
  final int dropped; // 자리가 없어 뺀 줄 수
  final int shortened; // 너무 길어 가운데를 줄인 줄 수

  /// 보내기 전에 사용자에게 알릴 말. 줄인 것이 없으면 null.
  String? get notice {
    final parts = [
      if (dropped > 0) '$dropped줄은 길이 때문에 뺐어요',
      if (shortened > 0) '긴 줄 $shortened개는 가운데를 줄였어요',
      if (merged > 0) '똑같은 $merged줄은 한 번만 넣었어요',
    ];
    if (parts.isEmpty) return null;
    return '${parts.join('. ')}. 꼭 필요한 내용이 빠지지 않았는지 확인해 주세요.';
  }
}

final _date = RegExp(r'((?:19|20)\d{2})\s*[.\-/년]\s*(\d{1,2})(?:\s*[.\-/월]\s*(\d{1,2}))?');
final _leadingDate = RegExp(r'^(?:19|20)\d{2}\s*[.\-/년]\s*\d{1,2}\s*[.\-/월]\s*\d{1,2}\s*[.일]?\s*');
final _status = RegExp(r'불송치|송치|기소|불기소|공소|선고|기일|판결|수사중지|혐의없음|각하|결정|통지|항고|이의|받|정정|취소|변경|철회|않|없|못|아니|아님|미도달|미송달');
const _cut = ' … (줄임) … ';

int? _dateOf(String line) {
  int? best;
  for (final m in _date.allMatches(line)) {
    final month = int.parse(m.group(2)!);
    final day = int.tryParse(m.group(3) ?? '') ?? 0;
    if (month < 1 || month > 12 || day > 31) continue;
    final v = int.parse(m.group(1)!) * 10000 + month * 100 + day;
    if (best == null || v > best) best = v;
  }
  return best;
}

bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;
bool _isLow(int c) => c >= 0xDC00 && c <= 0xDFFF;

/// 앞과 뒤를 남기고 가운데를 줄인다. 이모지(두 칸 글자)를 반으로 자르지 않는다.
String _shorten(String s, int max) {
  if (s.length <= max) return s;
  if (max <= _cut.length + 2) {
    var end = max;
    if (end > 0 && _isHigh(s.codeUnitAt(end - 1))) end--;
    return s.substring(0, end);
  }
  final room = max - _cut.length;
  var head = (room * 0.6).floor();
  var tail = s.length - (room - head);
  if (head > 0 && _isHigh(s.codeUnitAt(head - 1))) head--;
  if (tail < s.length && _isLow(s.codeUnitAt(tail))) tail++;
  return s.substring(0, head) + _cut + s.substring(tail);
}

CompactResult compactPasteInfo(String text, [int limit = kStatusLimit]) {
  final all = <String>[];
  for (final raw in text.split('\n')) {
    final line = raw.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ').trim();
    if (line.isNotEmpty) all.add(line);
  }

  // 1) 똑같은 줄 합치기. 날짜 없는 단계·부정·정정 줄은 순서에 뜻이 있어서(받지 않음 → 받음 → 받지 않음) 연달아 나온 것만 합친다.
  final seen = <String>{};
  var lines = <String>[];
  for (final line in all) {
    final ordered = _dateOf(line) == null && _status.hasMatch(line);
    final fresh = seen.add(line);
    if (ordered ? (lines.isEmpty || lines.last != line) : fresh) lines.add(line);
  }
  // 날짜 없는 일반 줄이 '날짜 + 똑같은 내용' 줄과 같으면 한 번만 (집합 조회라 줄 수에 비례하는 시간)
  final dated = <String>{
    for (final l in lines)
      if (_leadingDate.hasMatch(l)) l.replaceFirst(_leadingDate, '')
  };
  lines = [
    for (final l in lines)
      if (_leadingDate.hasMatch(l) || !dated.contains(l) || RegExp(r'않|없|못|아니|아님|정정|취소').hasMatch(l)) l
  ];
  final merged = all.length - lines.length;

  var total = lines.isEmpty ? 0 : lines.length - 1; // 줄바꿈은 줄 사이에만
  for (final l in lines) {
    total += l.length;
  }
  if (total <= limit) return CompactResult(lines.join('\n'), merged: merged);

  // 2) 우선순위: 날짜·단계 줄 먼저 → 날짜 최근 순. 날짜 없는 줄은 바로 위 날짜를 따른다.
  final date = List<int>.filled(lines.length, 0);
  var last = 0;
  for (var i = 0; i < lines.length; i++) {
    last = _dateOf(lines[i]) ?? last;
    date[i] = last;
  }
  // 날짜가 같거나 없을 때: 양 끝에 가까운 줄부터 (위가 최신인지 아래가 최신인지 알 수 없어서)
  int edge(int i) => i < lines.length - 1 - i ? i : lines.length - 1 - i;
  final key = [for (final l in lines) _dateOf(l) != null || _status.hasMatch(l)];
  final order = List<int>.generate(lines.length, (i) => i)
    ..sort((a, b) {
      if (key[a] != key[b]) return key[a] ? -1 : 1;
      if (date[a] != date[b]) return date[b].compareTo(date[a]);
      final e = edge(a).compareTo(edge(b));
      return e != 0 ? e : b.compareTo(a);
    });

  final chosen = <int, String>{};
  var used = 0;
  var shortened = 0;
  for (final i in order) {
    final sep = chosen.isEmpty ? 0 : 1;
    final room = limit - used - sep;
    if (room <= 0) break;
    var line = lines[i];
    if (line.length > room) {
      // 처음 담는 줄이거나, 중요한 줄인데 자리가 꽤 남았으면 줄여서라도 담는다
      if (chosen.isNotEmpty && !(key[i] && room >= 200)) continue;
      line = _shorten(line, room);
      if (line.isEmpty) continue;
      shortened++;
    }
    chosen[i] = line;
    used += line.length + sep;
  }
  final idx = chosen.keys.toList()..sort();
  return CompactResult([for (final i in idx) chosen[i]!].join('\n'),
      merged: merged, dropped: lines.length - chosen.length, shortened: shortened);
}

String compactPaste(String text, [int limit = kStatusLimit]) => compactPasteInfo(text, limit).text;
