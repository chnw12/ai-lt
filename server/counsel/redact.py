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
    # "이름: 홍길동", "성명 홍길동"
    re.compile(r"(?<=이름[: ])\s?[가-힣]{2,3}|(?<=성명[: ])\s?[가-힣]{2,3}"),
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
    before = text.count(MASK)
    text = _ACCOUNT.sub(_account_sub, text)
    count += text.count(MASK) - before
    return text, count
