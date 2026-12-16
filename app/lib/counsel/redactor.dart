/// 서버로 보내기 전에 이름·연락처·계좌·주민번호·사건번호·이메일·인증번호·상품권 핀·상세 주소를 ■■■ 로 가린다.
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
  ];

  // 이름으로 보이는 말 (기기 안 규칙. 다 잡지는 못하고 잘못 잡을 수도 있다 → 보내기 전에 미리보기로 확인)
  // 1번 묶음 = 남길 앞말, 2번 묶음 = 가릴 이름
  static final _labeled = RegExp(r'((?:이름|성명|예금주|계좌주|입금자명|입금자|수취인|받는\s?분|받는\s?사람|보내는\s?분|보내는\s?사람|대표자)(?:은|는|이|가)?(?:\s*[:：]\s*|\s+)|(?:피고인|피의자|고소인|피해자|판매자|구매자)\s*[:：]\s*)([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{1,2})(?=(?:씨|님)?(?:은|는|이|가|을|를|과|와|도|의|에게|한테|입니다|이에요|예요|이고|이며)?(?![가-힣]))');
  static final _honorific = RegExp(r'((?<![가-힣]))([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{2})(?=\s?(?:씨|님)(?:은|는|이|가|을|를|과|와|의|도|에게|한테|께서|께)?(?![가-힣]))');
  static final _titled = RegExp(r'((?<![가-힣]))([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{2})(?=\s(?:사장|대표|팀장|과장|대리|부장|실장|주임|검사|수사관|형사|변호사)(?:님)?(?:은|는|이|가|을|를|라는|이라는|라고|이라고|에게|한테|께서)?(?![가-힣]))');
  static const _notNames = {'고객', '선생', '사장', '정보', '이름', '성함', '연락', '주소', '계좌', '확인', '신청', '상대', '모름', '미상', '없음', '조사', '구속', '전화', '성명', '주장', '진술', '선고', '인적', '연락처', '전화번', '계좌번', '담당자', '상대방', '이번에', '지난번', '이모부', '고모부', '시어머', '시아버', '공무원', '피해자', '피고인', '피의자', '고소인', '신청인', '대리인', '이사장', '부사장', '경찰관', '수사관', '변호사', '선생님', '사장님', '주인님', '정보는', '주식회'};
  static const _josa = '은는을를의도로서게고며면데요지에';
  static final _account = RegExp(r'(?<!\d)\d[\d-]{8,20}\d(?!\d)');

  // 인증번호·핀번호·비밀번호 값 (앞말은 남긴다), 상품권 핀, 상세 주소 (12/16, 서버 redact.py 와 같은 규칙)
  static final _secret = RegExp(r'((?:인증\s?(?:번호|코드|문자)|OTP|otp|보안\s?코드|핀\s?번호|PIN|pin|비밀번호|CVC|CVV|cvc|cvv)(?:은|는|이|가)?\s*[:：]?\s*)(\d[\d-]{2,22}\d|\d{4,24})');
  static final _pin = RegExp(r'(?<!\d)(?:\d{4}-\d{4}-\d{4}-\d{4,6}|\d{17,20})(?!\d)');
  static final _address = <RegExp>[
    RegExp(r'(?:[가-힣]{2,}(?:시|도|구|군)\s)+[가-힣0-9]{1,15}(?:대로|로|길)\s?\d{1,4}(?:-\d{1,3})?(?:\s?(?:\d{1,4}동|\d{1,4}층|\d{1,4}호))*'),
    RegExp(r'[가-힣]{1,10}(?:동|읍|면|리)\s?\d{1,4}(?:-\d{1,4})?\s?번지(?:\s?\d{1,4}호)?'),
    RegExp(r'(?<!\d)\d{1,4}동\s?\d{1,4}호(?!\d)'),
  ];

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
    for (final p in [_labeled, _honorific, _titled]) {
      out = out.replaceAllMapped(p, (m) {
        final name = m.group(2)!;
        final ordinary = _notNames.contains(name) ||
            (p == _titled && _josa.contains(name[name.length - 1]));
        if (ordinary) return m.group(0)!;
        count++;
        return '${m.group(1)}$mask';
      });
    }
    out = out.replaceAllMapped(_secret, (m) {
      count++;
      return '${m.group(1)}$mask';
    });
    for (final p in [_pin, ..._address]) {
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
