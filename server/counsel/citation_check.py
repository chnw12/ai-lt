"""인용 확인 (AI 가 아니라 정해진 규칙으로 검사).

- 근거: 조회된 조문 id 여야 하고, 인용 문장이 조문 원문 안에 그대로 있어야 통과
- 기한: 조회된 조문에 적힌 글자 그대로여야 통과 (AI 가 기한을 지어내지 못하게)
- 답변·할 일 속 "○○법 제N조" 표기는 통과한 근거에 없으면 "관련 법령"으로 바꿈
- 결과를 단정하는 표현은 지움
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

from .law_source import Authority
from .schemas import Citation, Deadline

_WS = re.compile(r"\s+")
_ARTICLE_REF = re.compile(r"[가-힣]+(?:법|령|규칙)\s*제\s*\d+\s*조(?:의\s*\d+)?")
_BANNED = re.compile(r"(무조건|반드시\s*(?:이길|승소|돌려받)|승소할\s*(?:거|것)|100\s*%|확실히\s*(?:이길|처벌))")


def _norm(s: str) -> str:
    return _WS.sub("", s)


@dataclass
class CheckResult:
    citations: list[Citation] = field(default_factory=list)
    deadlines: list[Deadline] = field(default_factory=list)
    reply: str = ""
    todo: list[str] = field(default_factory=list)
    removed: int = 0


def check(
    authorities: list[Authority],
    citations: list[dict],
    deadlines: list[dict],
    reply: str,
    todo: list[str],
) -> CheckResult:
    by_id = {a.id: a for a in authorities}
    res = CheckResult()

    seen: set[str] = set()
    for c in citations:
        a = by_id.get(c.get("id", ""))
        quote = (c.get("quote") or "").strip()
        if a is None or not quote or _norm(quote) not in _norm(a.text) or a.id in seen:
            res.removed += 1
            continue
        seen.add(a.id)
        res.citations.append(Citation(id=a.id, title=a.title, quote=quote, url=a.url))

    for d in deadlines:
        a = by_id.get(d.get("source_id", ""))
        value = (d.get("value") or "").strip()
        if a is None or not value or not re.search(r"\d", value) or _norm(value) not in _norm(a.text):
            res.removed += 1
            continue
        res.deadlines.append(Deadline(name=d.get("name") or "확인할 기한", value=value, source_id=a.id))
        if a.id not in seen:  # 기한의 근거 조문은 근거 목록에도 보여준다
            seen.add(a.id)
            res.citations.append(Citation(id=a.id, title=a.title, quote=value, url=a.url))

    ok_titles = [_norm(c.title) for c in res.citations]

    def clean(text: str) -> str:
        def repl(m: re.Match[str]) -> str:
            ref = _norm(m.group(0))
            if any(ref in t or t.startswith(ref) for t in ok_titles):
                return m.group(0)
            res.removed += 1
            return "관련 법령"

        text = _ARTICLE_REF.sub(repl, text)
        if _BANNED.search(text):
            res.removed += 1
            text = _BANNED.sub("", text)
        return text.strip()

    res.reply = clean(reply)
    res.todo = [t for t in (clean(x) for x in todo) if t][:3]
    return res
