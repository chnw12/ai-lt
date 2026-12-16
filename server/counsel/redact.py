"""서버 쪽 한 번 더 가리기. 앱에서 이미 가리지만, 빠진 것이 있어도 AI 로 넘어가지 않게 막는다.
가린 결과는 로그에 남기지 않는다. (앱 lib/counsel/redactor.dart 와 같은 규칙)

한글은 숫자 바로 뒤에 붙는 경우가 많아서(예: 010-1234-5678로) \\b 대신 숫자 앞뒤만 본다.
"""
from __future__ import annotations

import re

MASK = "■■■"

_ND_L = r"(?<![\d])"
_ND_R = r"(?![\d])"

_PATTERNS: list[re.Pattern[str]] = [
    # 주민등록번호
    re.compile(_ND_L + r"\d{6}\s*-\s*[1-4]\d{6}" + _ND_R),
    # 이메일
    re.compile(r"[\w.+-]+@[\w-]+\.[A-Za-z]{2,}"),
    # 휴대폰·전화 (010-1234-5678, 01012345678, 02-123-4567)
    re.compile(_ND_L + r"0\d{1,2}[\s.-]?\d{3,4}[\s.-]?\d{4}" + _ND_R),
    # 사건번호 (2026고단1234, 2026형제12345). 연도 뒤 '년·월' 같은 날짜 글자는 제외
    re.compile(_ND_L + r"(?:19|20)\d{2}\s?(?![년월일회원만천시분])[가-힣]{1,3}\s?\d{2,7}" + _ND_R),
]

# 이름으로 보이는 말 (앱 redactor.dart 와 같은 규칙. 다 잡지는 못한다)
_LABELED = re.compile(r"((?:이름|성명|예금주|계좌주|입금자명|입금자|수취인|받는\s?분|받는\s?사람|보내는\s?분|보내는\s?사람|대표자)(?:은|는|이|가)?(?:\s*[:：]\s*|\s+)|(?:피고인|피의자|고소인|피해자|판매자|구매자)\s*[:：]\s*)([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{1,2})(?=(?:씨|님)?(?:은|는|이|가|을|를|과|와|도|의|에게|한테|입니다|이에요|예요|이고|이며)?(?![가-힣]))")
_HONORIFIC = re.compile(r"((?<![가-힣]))([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{2})(?=\s?(?:씨|님)(?:은|는|이|가|을|를|과|와|의|도|에게|한테|께서|께)?(?![가-힣]))")
_TITLED = re.compile(r"((?<![가-힣]))([김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남노하곽성차주우구민류나진지엄채원천방공현함변염여추도석선설마길연표명기반왕금옥육인맹제모탁국어은편용][가-힣]{2})(?=\s(?:사장|대표|팀장|과장|대리|부장|실장|주임|검사|수사관|형사|변호사)(?:님)?(?:은|는|이|가|을|를|라는|이라는|라고|이라고|에게|한테|께서)?(?![가-힣]))")
_NOT_NAMES = frozenset("고객 선생 사장 정보 이름 성함 연락 주소 계좌 확인 신청 상대 모름 미상 없음 조사 구속 전화 성명 주장 진술 선고 인적 연락처 전화번 계좌번 담당자 상대방 이번에 지난번 이모부 고모부 시어머 시아버 공무원 피해자 피고인 피의자 고소인 신청인 대리인 이사장 부사장 경찰관 수사관 변호사 선생님 사장님 주인님 정보는 주식회".split())
_JOSA = "은는을를의도로서게고며면데요지에"

# 인증번호·핀번호·비밀번호 같은 값 (12/16). 앞말은 남기고 값만 가린다. 앱 redactor.dart 와 같은 규칙.
_SECRET = re.compile(r"((?:인증\s?(?:번호|코드|문자)|OTP|otp|보안\s?코드|핀\s?번호|PIN|pin|비밀번호|CVC|CVV|cvc|cvv)(?:은|는|이|가)?\s*[:：]?\s*)(\d[\d-]{2,22}\d|\d{4,24})")
# 상품권 핀(하이픈 18~19자리, 붙여 쓴 17~20자리)
_PIN = re.compile(_ND_L + r"(?:\d{4}-\d{4}-\d{4}-\d{4,6}|\d{17,20})" + _ND_R)
# 상세 주소: 시·구·군 이름 뒤 도로명+번호, 지번+번지, 아파트 동호수. 시·구가 없는 '정도로 100원' 같은 말은 건드리지 않는다.
_ADDRESS = [
    re.compile(r"(?:[가-힣]{2,}(?:시|도|구|군)\s)+[가-힣0-9]{1,15}(?:대로|로|길)\s?\d{1,4}(?:-\d{1,3})?(?:\s?(?:\d{1,4}동|\d{1,4}층|\d{1,4}호))*"),
    re.compile(r"[가-힣]{1,10}(?:동|읍|면|리)\s?\d{1,4}(?:-\d{1,4})?\s?번지(?:\s?\d{1,4}호)?"),
    re.compile(_ND_L + r"\d{1,4}동\s?\d{1,4}호" + _ND_R),
]

# 계좌번호처럼 보이는 숫자 (하이픈 포함 가능, 숫자만 10~16자리). 날짜(2026-11-02)는 자리 수가 모자라 안 걸림
_ACCOUNT = re.compile(_ND_L + r"\d[\d-]{8,20}\d" + _ND_R)


def _account_sub(m: re.Match[str]) -> str:
    digits = sum(ch.isdigit() for ch in m.group(0))
    return MASK if 10 <= digits <= 16 else m.group(0)


def redact(text: str) -> tuple[str, int]:
    """가린 글과 가린 개수를 돌려준다."""
    count = 0
    for pat in _PATTERNS:
        text, n = pat.subn(MASK, text)
        count += n
    for pat in (_LABELED, _HONORIFIC, _TITLED):
        def sub(m: re.Match[str], titled: bool = pat is _TITLED) -> str:
            nonlocal count
            name = m.group(2)
            if name in _NOT_NAMES or (titled and name[-1] in _JOSA):
                return m.group(0)
            count += 1
            return m.group(1) + MASK
        text = pat.sub(sub, text)
    def secret(m: re.Match[str]) -> str:
        nonlocal count
        count += 1
        return m.group(1) + MASK
    text = _SECRET.sub(secret, text)
    for pat in (_PIN, *_ADDRESS):
        text, n = pat.subn(MASK, text)
        count += n
    before = text.count(MASK)
    text = _ACCOUNT.sub(_account_sub, text)
    count += text.count(MASK) - before
    return text, count
