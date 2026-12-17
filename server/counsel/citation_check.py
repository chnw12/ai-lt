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
# 조문 뒤 조사까지 함께 잡아서 "관련 법령" 에 맞는 조사로 바꾼다 (예: 제999조는 → 관련 법령은)
_PARTICLE = {"는": "은", "가": "이", "를": "을", "로": "으로", "와": "과"}
_ARTICLE_REF_P = re.compile(_ARTICLE_REF.pattern + r"(는|은|가|이|를|을|로|으로|와|과|에|의)?")
# 기관이 지켜야 하는 기한 문장 (피해자가 할 일이 아님)
_AGENCY_SUBJECT = re.compile(r"^\s*(?:[①-⑳]|\d+\.)?\s*(사법경찰관|검사|법원|경찰|수사기관|재판장|판사)(?:은|는|이|가)\s")
_BANNED = re.compile(r"(무조건|반드시\s*(?:이길|승소|돌려받)|승소할\s*(?:거|것)|100\s*%|확실히\s*(?:이길|처벌))")


# 인용 대조에서 무시하는 것: 한자 병기 "물적(物的)", 개정 표시 "<개정 …>", 가운뎃점·따옴표 모양, 끝 마침표
_NOISE = re.compile(r"\([\u3400-\u4dbf\u4e00-\u9fff·ㆍ\s]+\)|<[^>]*>|[·ㆍ‧\"'“”‘’「」]")


def _norm(s: str) -> str:
    return _WS.sub("", _NOISE.sub("", s)).rstrip(".")


def match_from_source(answer: str, authorities: list[Authority], limit: int = 2) -> list[Citation]:
    """AI 가 옮긴 인용이 모두 탈락했을 때: 답과 낱말이 3개 이상 겹치는 조문 문장을 원문 그대로 근거로 붙인다.
    답에 맞는 문장이 없으면 아무것도 붙이지 않는다."""
    words = {w for w in re.findall(r"[가-힣]{2,}", answer)}
    picks: list[tuple[int, Citation]] = []
    for a in authorities:
        best, score = "", 2
        for s in re.split(r"(?<=[다\]])\.\s+|\n+|(?=[②③④⑤])", a.text):
            s = re.sub(r"<[^>]*>", "", s).strip()
            n = sum(1 for w in words if w in s)
            if n > score and len(s) > 15:
                best, score = s, n
        if best:
            picks.append((score, Citation(id=a.id, title=a.title, quote=best[:300], url=a.url)))
    return [c for _, c in sorted(picks, key=lambda x: -x[0])[:limit]]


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
        sentence = (d.get("sentence") or "").strip()
        if (
            a is None
            or not value
            or not re.search(r"\d", value)
            or not sentence
            # 조문 글자 그대로. 숫자 중간부터 맞는 것(13일 안의 "3일")은 안 됨
            or not re.search(r"(?<![\d,])" + r"\s*".join(map(re.escape, _norm(value))), sentence)
            or _norm(sentence) not in _norm(a.text)
            or _AGENCY_SUBJECT.search(sentence)
        ):
            res.removed += 1
            continue
        res.deadlines.append(Deadline(name=d.get("name") or "확인할 기한", value=value, source_id=a.id))
        if a.id not in seen:  # 기한의 근거 조문은 근거 목록에도 보여준다
            seen.add(a.id)
            res.citations.append(Citation(id=a.id, title=a.title, quote=sentence, url=a.url))

    ok_titles = [_norm(c.title) for c in res.citations]

    def clean(text: str) -> str:
        def repl(m: re.Match[str]) -> str:
            ref = _norm(m.group(0)[: len(m.group(0)) - len(m.group(1) or "")])
            if any(ref in t or t.startswith(ref) for t in ok_titles):
                return m.group(0)
            res.removed += 1
            p = m.group(1) or ""
            return "관련 법령" + _PARTICLE.get(p, p)

        text = _ARTICLE_REF_P.sub(repl, text)
        if _BANNED.search(text):
            res.removed += 1
            text = _BANNED.sub("", text)
        return text.strip()

    res.reply = clean(reply)
    res.todo = [t for t in (clean(x) for x in todo) if t][:3]
    return res
