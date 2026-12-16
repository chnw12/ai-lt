"""검증 상태 네 가지(답변·법령 원문·인용 근거·추가 AI 검토)를 따로 계산한다.

근거가 0개면 검토 AI 가 "문제 없음"이라고 해도 전체는 보류다.
"""
from __future__ import annotations

import re

from .law_source import Authority
from .schemas import ReviewResult, Verification


def verify(asked: int, found: int, missing: int, citations: int, removed: int, rv: ReviewResult | None) -> Verification:
    """asked: 찾으려 한 조문 수, found: 원문을 받은 수, missing: 조회 실패나 없음"""
    status = rv.status if rv else "off"
    review = {"passed": "done", "flagged": "partial", "partial": "partial", "pending": "held"}.get(status, "none")
    if asked == 0:  # 법령 근거가 필요 없는 안내
        return Verification(review=review)
    law = "failed" if found == 0 else ("partial" if missing else "done")
    if law == "failed":
        citation = "held"
    elif citations == 0:
        citation = "failed"
    else:
        citation = "partial" if removed else "done"
    if law == "failed" or citation in ("failed", "held") or review == "held":
        overall = "held"
    elif "partial" in (law, citation, review):
        overall = "partial"
    else:
        overall = "done"
    return Verification(law=law, law_count=found, citation=citation, review=review, overall=overall)


_DEADLINE = re.compile(r"(?<![\d월])(?<!월 )\d+\s*(?:일|주|개월|년)\s*(?:이내|안에|내에|까지)")
_SPLIT = re.compile(r"(?<=[.!?])\s+|\n+")


def drop_unbacked_deadlines(text: str, auths: list[Authority]) -> str:
    """법령 원문을 다 못 받았을 때: 받은 조문에 없는 기한을 말하는 문장은 뺀다."""
    corpus = "".join("".join(a.text.split()) for a in auths)

    def ok(s: str) -> bool:
        return all(re.search(r"(?<!\d)" + re.escape("".join(m.split())), corpus) for m in _DEADLINE.findall(s))

    return " ".join(s.strip() for s in _SPLIT.split(text) if s.strip() and ok(s))
