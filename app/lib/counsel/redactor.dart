/// 서버로 보내기 전에 이름·연락처·계좌·주민번호·사건번호·이메일을 ■■■ 로 가린다.
/// 서버 counsel/redact.py 와 같은 규칙. 원본은 기기 안에만 남는다.
class Redactor {
  Redactor({List<String> knownNames = const []})
      : _names = knownNames.where((n) => n.trim().length >= 2).toList();

  static const mask = '■■■';
  final List<String> _names; // 사용자가 알려 준 이름 (내 이름, 상대 이름 등)

  static final _patterns = <RegExp>[
    RegExp(r'(?<!\d)\d{6}\s*-\s*[1-4]\d{6}(?!\d)'), // 주민등록번호
    RegExp(r'[\w.+-]+@[\w-]+\.[A-Za-z]{2,}'), // 이메일
    RegExp(r'(?<!\d)0\d{1,2}[\s.-]?\d{3,4}[\s.-]?\d{4}(?!\d)'), // 전화
    RegExp(r'(?<!\d)(?:19|20)\d{2}\s?(?![년월일회원만천시분])[가-힣]{1,3}\s?\d{2,7}(?!\d)'), // 사건번호
    RegExp(r'(?<=이름[: ])\s?[가-힣]{2,3}|(?<=성명[: ])\s?[가-힣]{2,3}'),
  ];
  static final _account = RegExp(r'(?<!\d)\d[\d-]{8,20}\d(?!\d)');

  RedactResult redact(String text) {
    var out = text;
    var count = 0;
    for (final name in _names) {
      final n = name.trim();
      final c = n.allMatches(out).length;
      if (c > 0) {
        out = out.replaceAll(n, mask);
        count += c;
      }
    }
    for (final p in _patterns) {
      out = out.replaceAllMapped(p, (m) {
        count++;
        return mask;
      });
    }
    out = out.replaceAllMapped(_account, (m) {
      final digits = m.group(0)!.replaceAll(RegExp(r'\D'), '').length;
      if (digits >= 10 && digits <= 16) {
        count++;
        return mask;
      }
      return m.group(0)!;
    });
    return RedactResult(out, count);
  }
}

class RedactResult {
  const RedactResult(this.text, this.count);
  final String text;
  final int count;
}
