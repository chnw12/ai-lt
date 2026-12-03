"""교차검토 (5주차). Gemini 가 쓴 답을 다른 회사 AI 가 조문 원문과 대조해 본다.

- 규칙 코드(citation_check)는 계속 조문 존재·인용 문장·기한·단정 표현을 맡는다.
- 검토 AI 는 "조문은 있는데 그 조문이 이 문장의 결론을 뒷받침하는지", 요건·예외를 빠뜨렸는지,
  결과를 과장했는지를 본다. 답을 막지 않는다. 문제 문장과 고친 문장을 표시만 한다.
- 검토 AI 가 고른 조문 id 는 서버가 다시 대조한다. 없는 id 면 그 지적은 '검토 보류'.
- 키가 없거나, 한도에 걸리거나, 응답이 이상하면 답 전체를 '검토 보류'로 표시하고 그대로 보낸다.

제공사는 env 로 바꾼다 (OpenAI 호환 API 면 어디든):
  REVIEW_PROVIDER=auto(기본) | groq | openrouter | gemini | openai | none
  auto: GROQ_API_KEY 가 있으면 groq, 없고 OPENROUTER_API_KEY 가 있으면 openrouter, 둘 다 없으면 '검토 보류'.
  REVIEW_MODEL, REVIEW_BASE_URL, REVIEW_API_KEY 로 덮어쓸 수 있다.
  groq=GROQ_API_KEY, openrouter=OPENROUTER_API_KEY, gemini=GEMINI_API_KEY(같은 회사라 교차검토 효과는 약함),
  openai=OPENAI_API_KEY 를 읽는다.
Groq 무료 한도(분당 8천 토큰, 하루 20만 토큰) 때문에 보내는 글을 짧게 자른다.
이 기능을 빼려면: REVIEW_PROVIDER=none 으로 두면 된다(앱에는 아무것도 안 뜸).
"""
from __future__ import annotations

import json
import logging
import os
import re
from typing import Literal, Protocol

import httpx
from pydantic import BaseModel

from .citation_check import _ARTICLE_REF, _norm
from .law_source import Authority
from .redact import redact
from .schemas import ReviewNote, ReviewResult

ErrorType = Literal["no_basis", "wrong_article", "outdated", "overclaim", "missing_condition", "other"]

TYPE_LABEL: dict[str, str] = {
    "no_basis": "근거 없음",
    "wrong_article": "조문과 내용이 다름",
    "outdated": "옛 조문·바뀐 내용",
    "overclaim": "결과를 단정함",
    "missing_condition": "요건·예외 빠짐",
    "other": "확인 필요",
}

# 조문 없이도 지적할 수 있는 종류 (과장 표현은 조문 없이도 문제)
_NO_ARTICLE_OK = {"overclaim", "no_basis", "other"}

MAX_ARTICLES = 5
ARTICLE_CHARS = 450
MAX_SENTENCES = 12


# 검토 AI 에게 받는 모양 (엄격 JSON 스키마)
class _Issue(BaseModel):
    n: int
    error_type: ErrorType
    article_id: str
    fix: str


class _ReviewOut(BaseModel):
    issues: list[_Issue]


# 검토 AI 가 실제로 채우는 모양: 문장마다 한 줄씩 판정하게 해서 대충 "문제 없음"으로 넘기지 못하게 한다
# (12/3 폰 테스트에서 답 7개가 모두 통과로 나와 바꿈)
class _Check(BaseModel):
    n: int
    basis: str  # 이 문장을 뒷받침하는 조문 id, 없으면 ""
    verdict: Literal["ok", "issue"]
    error_type: Literal["none", "no_basis", "wrong_article", "outdated", "overclaim", "missing_condition", "other"]
    fix: str


class _CheckOut(BaseModel):
    checks: list[_Check]

    def to_review(self) -> _ReviewOut:
        return _ReviewOut(issues=[
            _Issue(n=c.n, error_type=c.error_type if c.error_type != "none" else "other",
                   article_id=c.basis, fix=c.fix)
            for c in self.checks if c.verdict == "issue"
        ])


REVIEW_SYSTEM = """너는 한국 법률 절차 안내 답변을 깐깐하게 보는 교차검토자다. 다른 AI 가 쓴 답변의 번호 붙은 문장을 하나씩 '조문' 원문과 대조한다.
checks 에 모든 문장을 번호 순서대로 하나씩 넣는다. 문장마다:
1. basis: 이 문장 내용을 직접 뒷받침하는 조문의 [id=...] 값. 없으면 "".
2. 판정. 아래 중 하나라도 해당하면 verdict="issue", 아니면 "ok"(error_type="none", fix="").
   - 기간·숫자·기관 이름·권리("~할 수 있어요")·절차를 말하는데 basis 조문 원문에서 그 내용이 확인되지 않음 → no_basis
   - basis 조문은 있지만 대상·절차·주체가 달라 문장의 결론을 뒷받침하지 않음 → wrong_article
   - 조문에 있는 요건·기한·예외(누가, 언제까지, 어떤 경우에만)를 빠뜨려 오해하게 만듦 → missing_condition
   - 조문 원문과 다른 옛 내용(기한 숫자, 바뀐 기관 이름 등) → outdated
   - 처벌·피해금 회수·결과를 단정하거나 과장함("돌려받을 수 있어요", "처벌받게 돼요") → overclaim
   - 그 밖에 사실과 다름 → other
   확신이 없으면 issue 로 표시한다. 단, "규정을 찾지 못했어요", "기관에 문의해 보세요", 공감·인사 문장, 증거 모으기 같은 일반 행동 안내는 ok.
3. fix: issue 일 때 그 문장을 고친 한 문장. 쉬운 존댓말, 조문에 있는 내용만, 결과 단정 금지."""


class Reviewer(Protocol):
    name: str

    async def review(self, question: str, sentences: list[str], auths: list[Authority]) -> _ReviewOut: ...


class ReviewUnavailable(RuntimeError):
    """키 없음·한도·응답 이상. 이유 문구를 담는다."""


class NoReviewer:
    name = ""

    async def review(self, question, sentences, auths):  # pragma: no cover - 부르지 않음
        raise ReviewUnavailable("off")


_PRESETS = {
    "groq": ("https://api.groq.com/openai/v1", "qwen/qwen3.8-27b", "GROQ_API_KEY"),
    "openrouter": ("https://openrouter.ai/api/v1", "nvidia/nemotron-3.5-super-vl:free", "OPENROUTER_API_KEY"),
    "gemini": ("https://generativelanguage.googleapis.com/v1beta/openai", "gemini-4-hydrogen", "GEMINI_API_KEY"),
    "openai": ("https://api.openai.com/v1", "gpt-6.1-terra", "OPENAI_API_KEY"),
}


def _auto_provider() -> str:
    if os.getenv("GROQ_API_KEY"):
        return "groq"
    if os.getenv("OPENROUTER_API_KEY"):
        return "openrouter"
    return "groq"  # 키가 없으면 groq 로 두고 '검토 보류'만 뜬다


def _schema() -> dict:
    """엄격 모드용: 모든 칸 required, additionalProperties false"""
    return {
        "type": "object",
        "properties": {
            "checks": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {
                        "n": {"type": "integer"},
                        "basis": {"type": "string"},
                        "verdict": {"type": "string", "enum": ["ok", "issue"]},
                        "error_type": {"type": "string", "enum": ["none", *TYPE_LABEL]},
                        "fix": {"type": "string"},
                    },
                    "required": ["n", "basis", "verdict", "error_type", "fix"],
                    "additionalProperties": False,
                },
            }
        },
        "required": ["checks"],
        "additionalProperties": False,
    }


log = logging.getLogger("counsel.review")

# JSON 모드(스키마 없음)일 때 프롬프트로 모양을 알려 준다
_JSON_SHAPE = (
    '반드시 이 모양의 JSON 하나만 답한다: {"checks":[{"n":1,"basis":"조문 id 또는 빈 문자열","verdict":"ok 또는 issue",'
    '"error_type":"none|no_basis|wrong_article|outdated|overclaim|missing_condition|other","fix":"고친 문장 또는 빈 문자열"}]}'
)

_THINK = re.compile(r"<think>.*?</think>", re.S)


class OpenAICompatReviewer:
    """OpenAI 호환 /chat/completions (Groq, OpenAI 등). SDK 없이 httpx 로 부른다."""

    def __init__(self, provider: str, api_key: str, model: str, base_url: str, extra: dict | None = None,
                 timeout: float = 25.0) -> None:
        self.name = f"{provider} {model}"
        self._key, self._model, self._url = api_key, model, base_url.rstrip("/") + "/chat/completions"
        self._extra = extra or {}
        self._timeout = timeout
        self._works_from: int | None = None

    async def review(self, question: str, sentences: list[str], auths: list[Authority]) -> _ReviewOut:
        user = _review_input(question, sentences, auths)
        base = {
            "model": self._model,
            "messages": [{"role": "system", "content": REVIEW_SYSTEM}, {"role": "user", "content": user}],
            "max_tokens": 1500,
        }
        strict = {"type": "json_schema", "json_schema": {"name": "review_checks", "strict": True, "schema": _schema()}}
        loose = {"type": "json_schema", "json_schema": {"name": "review_checks", "strict": False, "schema": _schema()}}
        # 400(요청 모양 거절)이면 한 단계씩 단순하게 다시 시도한다. 한 번 통한 단계는 기억해서 다음부터 바로 쓴다.
        # 12/3 폰 재테스트: Groq 가 400 을 줘서 매번 실패 → 원인 모를 때를 대비한 사다리.
        ladder: list[tuple[str, dict]] = [
            ("strict+옵션", {**base, "temperature": 0, "response_format": strict, **self._extra}),
            ("strict", {**base, "temperature": 0, "response_format": strict}),
            ("느슨한 스키마", {**base, "response_format": loose}),
            ("JSON 모드", {**base, "messages": [
                {"role": "system", "content": REVIEW_SYSTEM + "\n\n" + _JSON_SHAPE}, base["messages"][1]],
                "response_format": {"type": "json_object"}}),
        ]
        start = self._works_from if self._works_from is not None else 0
        headers = {"Authorization": f"Bearer {self._key}"}
        r = None
        try:
            async with httpx.AsyncClient(timeout=self._timeout) as c:
                for i in range(start, len(ladder)):
                    label, body = ladder[i]
                    r = await c.post(self._url, json=body, headers=headers)
                    if r.status_code != 400:
                        if r.status_code == 200:
                            self._works_from = i
                        break
                    # 서버 로그에만 남긴다 (키·요청 본문은 안 남김, 오류 글만 앞 300자)
                    log.warning("교차검토 400 [%s]: %s", label, (r.text or "")[:300].replace("\n", " "))
        except httpx.HTTPError:
            raise ReviewUnavailable("검토 AI 에 연결하지 못했어요") from None
        assert r is not None
        if r.status_code == 429:
            raise ReviewUnavailable("검토 AI 무료 사용량이 잠시 꽉 찼어요")
        if r.status_code in (401, 403):
            raise ReviewUnavailable("검토 AI 키를 확인해 주세요")
        if r.status_code != 200:
            raise ReviewUnavailable(f"검토 AI 응답 오류 ({r.status_code})")
        try:
            content = r.json()["choices"][0]["message"]["content"] or ""
            content = _THINK.sub("", content).strip()
            if content.startswith("```"):
                content = content.strip("`").removeprefix("json").strip()
            return _CheckOut.model_validate_json(content).to_review()
        except Exception:
            log.warning("교차검토 응답 모양 불일치: %s", (r.text or "")[:200].replace("\n", " "))
            raise ReviewUnavailable("검토 AI 응답 모양이 맞지 않았어요") from None


def make_reviewer(provider: str | None = None) -> Reviewer | NoReviewer:
    name = (provider or os.getenv("REVIEW_PROVIDER", "auto")).lower().strip()
    if name in ("none", "off"):
        return NoReviewer()
    if name in ("", "auto"):
        name = _auto_provider()
    base, model, key_env = _PRESETS.get(name, ("", "", ""))
    base = os.getenv("REVIEW_BASE_URL") or base
    model = os.getenv("REVIEW_MODEL") or model
    key = os.getenv("REVIEW_API_KEY") or (os.getenv(key_env) if key_env else "") or ""
    if not (base and model):
        raise ValueError(f"REVIEW_PROVIDER={name} 는 REVIEW_BASE_URL 과 REVIEW_MODEL 이 필요해요")
    extra: dict = {}
    effort = os.getenv("REVIEW_REASONING", "none" if name == "groq" else "")
    if effort:  # Groq Qwen: none = 생각 토큰 안 씀 (무료 토큰 한도 아낌)
        extra["reasoning_effort"] = effort
    if not key:
        return _MissingKey(f"{name} {model}")
    return OpenAICompatReviewer(name, key, model, base, extra)


class _MissingKey:
    """키를 아직 안 넣었을 때. 답은 그대로 나가고 '검토 보류'만 뜬다."""

    def __init__(self, name: str) -> None:
        self.name = name

    async def review(self, question, sentences, auths):
        raise ReviewUnavailable("검토 AI 키가 아직 없어요")


# ---- 문장 나누기·입력 만들기 ----

_SPLIT = re.compile(r"(?<=[.!?。])\s+|\n+")


def split_sentences(reply: str, todo: list[str] | None = None) -> list[str]:
    out = [s.strip() for s in _SPLIT.split(reply) if s and s.strip()]
    out += [t.strip() for t in (todo or []) if t.strip()]
    return out[:MAX_SENTENCES]


def pick_articles(auths: list[Authority], cited_ids: list[str]) -> list[Authority]:
    """인용된 조문 먼저, 나머지는 남는 자리만큼"""
    by = {a.id: a for a in auths}
    first = [by[i] for i in cited_ids if i in by]
    rest = [a for a in auths if a.id not in cited_ids]
    return (first + rest)[:MAX_ARTICLES]


def _review_input(question: str, sentences: list[str], auths: list[Authority]) -> str:
    arts = "\n".join(f"[id={a.id}] {a.title}: {' '.join(a.text.split())[:ARTICLE_CHARS]}" for a in auths) or "(조문 없음)"
    lines = "\n".join(f"{i}. {redact(s)[0]}" for i, s in enumerate(sentences, 1))
    return f"사용자 질문: {redact(question)[0][:300]}\n\n답변 문장:\n{lines}\n\n조문:\n{arts}"


def _strip_unknown_refs(text: str, auths: list[Authority]) -> str:
    titles = [_norm(a.title) for a in auths]

    def repl(m: re.Match[str]) -> str:
        ref = _norm(m.group(0))
        return m.group(0) if any(t.startswith(ref) or ref in t for t in titles) else "관련 법령"

    return _ARTICLE_REF.sub(repl, text)


async def run_review(reviewer, question: str, sentences: list[str], auths: list[Authority]) -> ReviewResult:
    """검토 AI 를 부르고, 받은 지적을 서버가 다시 대조한다. 절대 예외를 밖으로 던지지 않는다."""
    if isinstance(reviewer, NoReviewer) or reviewer is None:
        return ReviewResult(status="off")
    if not sentences:
        return ReviewResult(status="passed", reviewer=reviewer.name)
    if not auths:  # 대조할 조문이 없으면 "문제 없음"이라고 할 수 없다
        return ReviewResult(status="pending", reviewer=reviewer.name,
                            reason="법제처에서 대조할 조문을 찾지 못해 검토하지 않았어요")
    try:
        out = await reviewer.review(question, sentences, auths)
    except ReviewUnavailable as e:
        return ReviewResult(status="pending", reviewer=reviewer.name, reason=str(e))
    except Exception as e:  # 어떤 오류든 답을 막지 않는다
        return ReviewResult(status="pending", reviewer=reviewer.name, reason=f"검토 중 문제가 생겼어요 ({type(e).__name__})")

    by_id = {a.id: a for a in auths}
    notes: list[ReviewNote] = []
    seen: set[int] = set()
    for it in out.issues:
        if not (1 <= it.n <= len(sentences)) or it.n in seen:
            continue  # 없는 문장 번호는 버린다
        seen.add(it.n)
        art = by_id.get(it.article_id.strip()) if it.article_id else None
        grounded = art is not None or (not it.article_id.strip() and it.error_type in _NO_ARTICLE_OK)
        fix = _strip_unknown_refs(redact(it.fix)[0].strip(), auths)
        notes.append(ReviewNote(
            sentence=sentences[it.n - 1],
            error_type=it.error_type,
            type_label=TYPE_LABEL.get(it.error_type, "확인 필요"),
            article_id=art.id if art else None,
            article_title=art.title if art else None,
            fix=fix or "이 문장은 담당 수사관이나 변호사에게 확인해 주세요.",
            status="confirmed" if grounded else "pending",
        ))
    if not notes:
        return ReviewResult(status="passed", reviewer=reviewer.name)
    return ReviewResult(status="flagged", reviewer=reviewer.name, notes=notes)


def step_text(r: ReviewResult) -> tuple[str, str]:
    """상담 '어떻게 만들었나' 줄에 넣을 말"""
    if r.status == "passed":
        return f"다른 AI({r.reviewer})가 조문과 대조, 문제 없음", "done"
    if r.status == "flagged":
        p = sum(1 for n in r.notes if n.status == "pending")
        return f"다른 AI({r.reviewer})가 문장 {len(r.notes)}개 확인 필요로 표시" + (f" (그중 {p}개는 근거 확인 안 됨)" if p else ""), "done"
    return f"검토 보류: {r.reason}", "skipped"


__all__ = ["ReviewResult", "ReviewNote", "make_reviewer", "run_review", "split_sentences", "pick_articles",
           "NoReviewer", "ReviewUnavailable", "step_text", "json"]
