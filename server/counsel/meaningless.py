"""사건과 상관없거나 뜻 없는 짧은 입력(예: "바보", "ㅋㅋ", "테스트")을 AI 호출 전에 거른다. 앱 lib/counsel/meaningless.dart 와 같은 규칙."""
from __future__ import annotations

import re

_JAMO_ONLY = re.compile(r"^[ㄱ-ㅎㅏ-ㅣ\s.?!~,]+$")
_FILLER = ("바보", "멍청", "시발", "씨발", "ㅅㅂ", "병신", "테스트", "test", "asdf", "ㅁㄴㅇ", "안녕", "하이", "ㅎㅇ", "뭐해")

ASK_MORE = "무슨 뜻인지 조금 더 알려 주세요. 언제, 어디서, 얼마를, 어떻게 보냈는지 적어 주시면 정리해 드릴게요."


def is_meaningless(text: str) -> bool:
    t = text.strip()
    core = re.sub(r"[\s.?!~,]+", "", t)
    if len(core) < 2:
        return True
    if _JAMO_ONLY.match(t):
        return True
    if len(core) <= 6 and any(w in core.lower() for w in _FILLER):
        return True
    return False
