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
import asyncio
import re
import time
from typing import Literal, Protocol

import httpx
from pydantic import BaseModel

from .citation_check import _ARTICLE_REF, _norm
from .korean import KOREAN_ONLY, is_mixed
from .llm import remaining as time_left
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

# Groq 무료는 분당 8천 토큰(보낸 글 + 답 최대 길이를 합쳐 셈). 한 번에 3천 안쪽으로 작게 보내야 분당 두세 번은 돈다.
# (12/3 폰 재테스트: 5조문·12문장·1500토큰으로 보내 연달아 누르면 매번 "사용량이 꽉 참")
MAX_ARTICLES = 3
ARTICLE_CHARS = 600
MAX_SENTENCES = 8
MAX_OUT_TOKENS = 700
REVIEW_BUDGET_SEC = 12.0  # 교차검토는 이 시간 안에 못 끝내면 건너뛴다 (답이 늦어지지 않게)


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


REVIEW_SYSTEM = """너는 한국 법률 절차 안내 답변을 깐깐하게 보는 교차검토자다. 번호 붙은 답변 문장을 '조문' 원문과 대조한다.
checks 에 모든 문장을 번호 순서대로 하나씩 넣는다. 문장마다:
- basis: 그 문장을 직접 뒷받침하는 조문의 [id=...] 값(예: A1). 없으면 "".
- 조문은 긴 글에서 관련 부분만 뽑은 것이다(…로 잘림). 문장이 조문 어느 항(항·호)에서든 뒷받침되면 ok 다. 조문에 적힌 예외·방법(예: 증인으로 나온 피해자가 말로 신청)도 뒷받침으로 본다.
- verdict: 아래에 하나라도 해당하면 "issue", 아니면 "ok"(error_type="none", fix="").
  no_basis: 기간·숫자·기관·권리·절차를 말하는데 basis 조문에서 확인 안 됨
  wrong_article: 조문은 있으나 대상·절차·주체가 달라 결론을 뒷받침 못 함
  missing_condition: 조문의 요건·기한·예외를 빠뜨려 오해하게 함
  outdated: 조문 원문과 다른 옛 내용(기한 숫자, 바뀐 기관 이름)
  overclaim: 처벌·피해금 회수 같은 결과를 단정·과장
  other: 그 밖에 사실과 다름
  조문 글에서 직접 찾을 수 없고 반대되는 내용이 있을 때만 issue 로 한다(확신이 없다고 모두 issue 로 하지 않는다). 단 "규정을 찾지 못했어요", "기관에 문의하세요", 공감·인사, 일반 행동 안내, 사용자가 이미 말한 사실·날짜, 일정을 확인하거나 기록을 정리하라는 할 일은 ok.
- fix: issue 일 때 고친 한 문장. 쉬운 존댓말, 조문에 있는 내용만, 결과 단정 금지.""" + KOREAN_ONLY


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


def _err_msg(r: httpx.Response) -> str:
    try:
        return str(r.json().get("error", {}).get("message", ""))[:300]
    except Exception:
        return (r.text or "")[:200]


def _retry_after(r: httpx.Response) -> float:
    try:
        return min(max(float(r.headers.get("retry-after", "")), 1.0), 60.0)
    except ValueError:
        return 20.0


def _log_http(r: httpx.Response, label: str, body: dict) -> None:
    """서버 로그에 상태코드와 오류 글(한도 숫자 등)만 남긴다. 키·사용자 글·답변은 안 남긴다."""
    size = sum(len(m.get("content", "")) for m in body.get("messages", []))
    h = r.headers
    log.warning("교차검토 HTTP %s [%s] 보낸글자 %s, 최대출력 %s, 남은토큰 %s/%s, retry-after %s: %s",
                r.status_code, label, size, body.get("max_tokens"),
                h.get("x-ratelimit-remaining-tokens", "?"), h.get("x-ratelimit-limit-tokens", "?"),
                h.get("retry-after", "?"), redact(_err_msg(r))[0].replace("\n", " "))


class OpenAICompatReviewer:
    """OpenAI 호환 /chat/completions (Groq, OpenAI 등). SDK 없이 httpx 로 부른다."""

    def __init__(self, provider: str, api_key: str, model: str, base_url: str, extra: dict | None = None,
                 timeout: float = 25.0) -> None:
        self.name = f"{provider} {model}"
        self._key, self._model, self._url = api_key, model, base_url.rstrip("/") + "/chat/completions"
        self._extra = extra or {}
        self._timeout = timeout
        self._works_from: int | None = None
        self._cool_until = 0.0  # 429 를 받으면 이 시각까지는 부르지 않는다(한도를 더 깎아 먹지 않게)

    async def review(self, question: str, sentences: list[str], auths: list[Authority]) -> _ReviewOut:
        wait = self._cool_until - time.monotonic()
        if wait > 0:
            raise ReviewUnavailable(f"검토 AI 무료 사용량이 잠시 꽉 찼어요 ({int(wait) + 1}초쯤 뒤에 다시 돼요)")
        user = _review_input(question, sentences, auths)
        alias = _alias(auths)
        base = {
            "model": self._model,
            "messages": [{"role": "system", "content": REVIEW_SYSTEM}, {"role": "user", "content": user}],
            "max_tokens": MAX_OUT_TOKENS,
        }
        strict = {"type": "json_schema", "json_schema": {"name": "review_checks", "strict": True, "schema": _schema()}}
        loose = {"type": "json_schema", "json_schema": {"name": "review_checks", "strict": False, "schema": _schema()}}
        # 400(요청 모양 거절)이면 한 단계씩 단순하게 다시 시도한다. 한 번 통한 단계는 기억해서 다음부터 바로 쓴다.
        # 12/3 폰 재테스트: Groq 가 400 을 줘서 매번 실패 → 원인 모를 때를 대비한 사다리.
        ladder: list[tuple[str, dict]] = [
            ("strict+옵션", {**base, "temperature": 0, "response_format": strict, **self._extra}),
            ("strict", {**base, "temperature": 0, "response_format": strict}),
            ("느슨한 스키마", {**base, "temperature": 0, "response_format": loose}),
            ("JSON 모드", {**base, "messages": [
                {"role": "system", "content": REVIEW_SYSTEM + "\n\n" + _JSON_SHAPE}, base["messages"][1]],
                "temperature": 0, "response_format": {"type": "json_object"}}),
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
                    _log_http(r, label, body)
        except httpx.HTTPError:
            raise ReviewUnavailable("검토 AI 에 연결하지 못했어요") from None
        assert r is not None
        if r.status_code != 200:
            _log_http(r, "최종", base)
        if r.status_code == 429:
            msg = _err_msg(r)
            secs = _retry_after(r)
            self._cool_until = time.monotonic() + secs
            if "per day" in msg or "TPD" in msg or "RPD" in msg:
                raise ReviewUnavailable("검토 AI 하루 무료 사용량을 다 썼어요. 내일 다시 돼요")
            raise ReviewUnavailable(f"검토 AI 무료 사용량이 잠시 꽉 찼어요 ({int(secs) + 1}초쯤 뒤에 다시 돼요)")
        if r.status_code in (401, 403):
            raise ReviewUnavailable("검토 AI 키를 확인해 주세요")
        if r.status_code != 200:
            raise ReviewUnavailable(f"검토 AI 응답 오류 ({r.status_code})")
        try:
            content = r.json()["choices"][0]["message"]["content"] or ""
            content = _THINK.sub("", content).strip()
            if content.startswith("```"):
                content = content.strip("`").removeprefix("json").strip()
            parsed = _CheckOut.model_validate_json(content)
            out = parsed.to_review()
            # 문장을 다 판정하지 않았는데 지적도 없으면 "통과"가 아니다
            if not out.issues and {c.n for c in parsed.checks} < set(range(1, len(sentences) + 1)):
                raise ValueError("incomplete")
            for it in out.issues:  # A1 → 진짜 조문 id
                it.article_id = alias.get(it.article_id.strip(), it.article_id)
            return out
        except Exception:
            log.warning("교차검토 응답 모양 불일치 (%s자)", len(r.text or ""))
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


class OutOfTime:
    """상담 마감이 다 돼 갈 때. 검토 AI 를 부르지 않고 '검토 보류'로 답을 내보낸다."""

    def __init__(self, inner) -> None:
        self.name = getattr(inner, "name", "")
        self._off = isinstance(inner, NoReviewer) or inner is None

    async def review(self, question, sentences, auths):
        raise ReviewUnavailable("답변 시간이 길어져 이번에는 검토를 건너뛰었어요")


class _MissingKey:
    """키를 아직 안 넣었을 때. 답은 그대로 나가고 '검토 보류'만 뜬다."""

    def __init__(self, name: str) -> None:
        self.name = name

    async def review(self, question, sentences, auths):
        raise ReviewUnavailable("검토 AI 키가 아직 없어요")


# ---- 문장 나누기·입력 만들기 ----

_SPLIT = re.compile(r"(?<=[.!?。])\s+|\n+")


def split_sentences(reply: str, todo: list[str] | None = None, *, limit: bool = True) -> list[str]:
    out = [s.strip() for s in _SPLIT.split(reply) if s and s.strip()]
    out += [t.strip() for t in (todo or []) if t.strip()]
    return out[:MAX_SENTENCES] if limit else out


def _excerpt(text: str, sentences: list[str], limit: int) -> str:
    """조문이 길면 앞부분만 자르지 않고, 답변 문장과 겹치는 낱말이 가장 많은 구간을 보낸다.
    (12/13: 소촉법 제26조의 '말로 신청' 부분이 잘려 검토 AI 가 '근거 없음'으로 표시함)"""
    t = " ".join(text.split())
    if len(t) <= limit:
        return t
    words = {w for s in sentences for w in re.findall(r"[가-힣]{2,}", s)}
    best, best_i = -1, 0
    for i in range(0, len(t) - limit + 1, 40):
        score = sum(1 for w in words if w in t[i:i + limit])
        if score > best:
            best, best_i = score, i
    return ("…" if best_i else "") + t[best_i:best_i + limit] + ("…" if best_i + limit < len(t) else "")


def pick_articles(auths: list[Authority], cited_ids: list[str]) -> list[Authority]:
    """인용된 조문 먼저, 나머지는 남는 자리만큼"""
    by = {a.id: a for a in auths}
    first = [by[i] for i in dict.fromkeys(cited_ids) if i in by]
    rest = [a for a in auths if a.id not in cited_ids]
    return (first + rest)[:MAX_ARTICLES]


def _alias(auths: list[Authority]) -> dict[str, str]:
    """긴 조문 id(law:전기통신금융사기 피해 방지 …:제3조)를 A1, A2 로 줄여 보낸다(보내는 글·받는 글이 짧아짐)."""
    return {f"A{i}": a.id for i, a in enumerate(auths, 1)}


def _review_input(question: str, sentences: list[str], auths: list[Authority]) -> str:
    arts = "\n".join(f"[id=A{i}] {a.title}: {_excerpt(a.text, sentences, ARTICLE_CHARS)}"
                     for i, a in enumerate(auths, 1)) or "(조문 없음)"
    lines = "\n".join(f"{i}. {redact(s)[0][:220]}" for i, s in enumerate(sentences, 1))
    return f"사용자 질문: {redact(question)[0][:200]}\n\n답변 문장:\n{lines}\n\n조문:\n{arts}"


# 생략은 전체 문장이 단순 안내일 때만 허용한다. 모호한 문장은 검토한다.
_ROUTINE = re.compile(
    r"안녕하세요|감사합니다|많이 놀라셨겠어요|통지서를 받으셨군요|"
    r"(?:추가 )?(?:증거|자료|대화 내용|이체 내역|송금 내역)(?:를|을)? "
    r"(?:정리하기|보관하기|저장하기|캡처하기)|"
    r"통지서의 불송치 이유 확인하기|이의신청서를 낼 곳 확인하기"
)
_PRIORITY = re.compile(
    r"\d|기한|기간|까지|이내|시효|기일|송달|통지|제출|신청|고소|신고|정지|환급|"
    r"민사|형사|피해구제|항고|불송치|기소|배상|법원|경찰|검찰|공소청|불가|반드시|의무"
)
_LATIN_WORD = re.compile(r"[A-Za-z]{4,}")


def is_legal_claim(sentence: str) -> bool:
    t = sentence.strip().rstrip(".! ")
    return bool(t) and not _ROUTINE.fullmatch(t)


def _strip_unknown_refs(text: str, auths: list[Authority]) -> str:
    titles = [_norm(a.title) for a in auths]

    def repl(m: re.Match[str]) -> str:
        ref = _norm(m.group(0))
        return m.group(0) if any(t.startswith(ref) or ref in t for t in titles) else "관련 법령"

    return _ARTICLE_REF.sub(repl, text)


def mark_incomplete(r: ReviewResult) -> ReviewResult:
    """답에서 글을 뺐으면 남은 글만 본 "통과"를 통과로 보이지 않는다."""
    if r.status not in ("passed", "partial", "skipped"):
        return r
    return ReviewResult(status="pending", reviewer=r.reviewer, reason="외국어가 섞여 뺀 글이 있어 전체를 확인하지 못했어요")


async def run_review(reviewer, question: str, sentences: list[str], auths: list[Authority], *,
                     cited_ids: tuple[str, ...] = ()) -> ReviewResult:
    """검토 AI 를 부르고, 받은 지적을 서버가 다시 대조한다. 절대 예외를 밖으로 던지지 않는다."""
    if isinstance(reviewer, NoReviewer) or reviewer is None:
        return ReviewResult(status="off")
    sentences = list(dict.fromkeys(x.strip() for x in sentences if is_legal_claim(x)))
    if not sentences:
        return ReviewResult(status="skipped", reason="검토할 법률 문장이 없어요")
    omitted = len(sentences) > MAX_SENTENCES or bool(set(cited_ids) - {a.id for a in auths})
    if len(sentences) > MAX_SENTENCES:
        sentences.sort(key=lambda x: not _PRIORITY.search(x))
        sentences = sentences[:MAX_SENTENCES]
    if any(len(redact(x)[0]) > 220 for x in sentences):
        omitted = True
    if not auths:  # 대조할 조문이 없으면 "문제 없음"이라고 할 수 없다
        return ReviewResult(status="pending", reviewer=reviewer.name,
                            reason="법제처에서 대조할 조문을 찾지 못해 검토하지 않았어요")
    try:
        left = time_left()
        budget = REVIEW_BUDGET_SEC if left is None else min(REVIEW_BUDGET_SEC, max(0.5, left - 1.0))
        out = await asyncio.wait_for(reviewer.review(question, sentences, auths), budget)
    except asyncio.TimeoutError:
        log.warning("교차검토 보류: 시간 초과")
        return ReviewResult(status="pending", reviewer=reviewer.name,
                            reason="검토가 오래 걸려 이번에는 건너뛰었어요. 답은 그대로 쓸 수 있어요")
    except ReviewUnavailable as e:
        log.warning("교차검토 보류: %s", e)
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
        # 엉뚱한 외국어·시스템 이름이 섞인 고친 문장은 버린다 (지적 자체는 남긴다)
        if _LATIN_WORD.search(fix) or is_mixed(fix, " ".join([sentences[it.n - 1], *(a.text + a.title for a in auths)])):
            fix = ""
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
        if out.issues:  # 지적은 왔는데 어느 문장인지 알 수 없으면 "통과"로 하지 않는다
            return ReviewResult(status="pending", reviewer=reviewer.name, reason="검토 AI 응답 모양이 맞지 않았어요")
        if omitted:
            return ReviewResult(status="partial", reviewer=reviewer.name, reason="일부 문장 또는 인용 조문만 검토했어요")
        return ReviewResult(status="passed", reviewer=reviewer.name)
    return ReviewResult(status="flagged", reviewer=reviewer.name, notes=notes)


def step_text(r: ReviewResult) -> tuple[str, str]:
    """상담 '어떻게 만들었나' 줄에 넣을 말"""
    if r.status in ("partial", "skipped"):
        return r.reason, "skipped"
    if r.status == "passed":
        return f"다른 AI({r.reviewer})가 조문과 대조, 문제 없음", "done"
    if r.status == "flagged":
        p = sum(1 for n in r.notes if n.status == "pending")
        return f"다른 AI({r.reviewer})가 문장 {len(r.notes)}개 확인 필요로 표시" + (f" (그중 {p}개는 근거 확인 안 됨)" if p else ""), "done"
    return f"검토 보류: {r.reason}", "skipped"


__all__ = ["ReviewResult", "ReviewNote", "make_reviewer", "run_review", "split_sentences", "pick_articles",
           "NoReviewer", "ReviewUnavailable", "step_text", "json"]
