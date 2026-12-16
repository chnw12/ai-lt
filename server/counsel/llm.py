"""AI 호출 부분. 제공사를 env 하나로 바꿔 끼운다: AI_PROVIDER=gemini | claude

어느 쪽이든 정해진 JSON 모양(pydantic 모델)으로만 답을 받는다.
새 제공사를 넣으려면 ask() 하나만 같은 모양으로 만든 클래스를 추가하고 make_llm 에 등록하면 된다.
"""
from __future__ import annotations

import asyncio
import contextlib
import contextvars
import os
import time
from typing import Iterator, Protocol, TypeVar

import httpx
from pydantic import BaseModel

T = TypeVar("T", bound=BaseModel)


class LLMRefused(RuntimeError):
    pass


class LLMBusy(RuntimeError):
    """AI 사용량 한도(429)나 일시 과부하(5xx). 잠시 뒤 다시 하면 되는 오류."""


class LLMTimeout(LLMBusy):
    """시간 제한 안에 답을 받지 못함."""


class LLMRateLimited(LLMBusy):
    """사용량 한도(429). 바로 다시 불러도 안 되는 오류."""


RETRY_WAITS = (1.0, 2.0)  # 503 등 일시 오류 뒤 대기. 시도는 최대 3번 (주 모델 2번, 그 뒤 대체 모델)


def _env_seconds(name: str, default: float) -> float:
    try:
        v = float(os.getenv(name, ""))
    except ValueError:
        return default
    return v if v > 0 else default


ATTEMPT_TIMEOUT = _env_seconds("GEMINI_ATTEMPT_TIMEOUT", 15.0)  # 한 번 부르는 데 기다리는 최대 시간
MIN_ATTEMPT = 3.0  # 남은 시간이 이보다 짧으면 새로 시도하지 않는다

# 요청 하나(상담 1건)의 마감 시각(time.monotonic). 없으면 시도별 제한만 적용한다.
_deadline: contextvars.ContextVar[float | None] = contextvars.ContextVar("llm_deadline", default=None)


@contextlib.contextmanager
def deadline(seconds: float) -> Iterator[None]:
    """이 안에서 하는 일의 마감을 정한다. 겹치면 더 이른 마감을 따른다."""
    at = time.monotonic() + seconds
    cur = _deadline.get()
    token = _deadline.set(at if cur is None else min(cur, at))
    try:
        yield
    finally:
        _deadline.reset(token)


def remaining() -> float | None:
    at = _deadline.get()
    return None if at is None else at - time.monotonic()


class StructuredLLM(Protocol):
    async def ask(self, system: str, user: str, schema: type[T], max_tokens: int = 4000) -> T: ...


class GeminiLLM:
    """Google Gemini (google-genai SDK). 키: GEMINI_API_KEY, 모델: GEMINI_MODEL"""

    def __init__(self, model: str | None = None) -> None:
        from google import genai
        from google.genai import types

        # 재시도는 아래 ask() 한 곳에서만 한다. SDK 쪽은 1번으로 못 박아 겹치지 않게 한다.
        self._client = genai.Client(api_key=os.environ["GEMINI_API_KEY"],
                                    http_options=types.HttpOptions(retry_options=types.HttpRetryOptions(attempts=1)))
        self._model = model or os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
        # 주 모델이 몰리거나(503) 한도(429)일 때 쓰는 대체 모델. 끄려면 GEMINI_FALLBACK_MODEL= (빈 값)
        self._fallback = os.getenv("GEMINI_FALLBACK_MODEL", "gemini-2.5-flash")

    async def ask(self, system: str, user: str, schema: type[T], max_tokens: int = 4000) -> T:
        from google.genai import errors, types

        config = types.GenerateContentConfig(
            system_instruction=system,
            response_mime_type="application/json",
            response_schema=schema,
            max_output_tokens=max_tokens,
        )
        plan = [self._model, self._model, self._fallback or self._model]
        i = 0
        timed_out = False
        while True:
            model = plan[i]
            left = remaining()
            if left is not None and left < MIN_ATTEMPT:
                raise LLMTimeout("남은 시간이 부족해요")
            limit = ATTEMPT_TIMEOUT if left is None else min(ATTEMPT_TIMEOUT, left)
            wait = 0.0
            try:
                resp = await asyncio.wait_for(
                    self._client.aio.models.generate_content(model=model, contents=user, config=config), limit)
                break
            except (asyncio.TimeoutError, httpx.TimeoutException):
                timed_out = True
                print(f"Gemini 시간 초과 {limit:.1f}초 (시도 {i + 1}, 모델 {model})", flush=True)
            except httpx.TransportError as e:
                timed_out = False
                print(f"Gemini 연결 오류 {type(e).__name__} (시도 {i + 1}, 모델 {model})", flush=True)
                wait = RETRY_WAITS[min(i, len(RETRY_WAITS) - 1)]
            except errors.APIError as e:
                timed_out = e.code == 504
                print(f"Gemini 오류 {e.code} (시도 {i + 1}, 모델 {model}): {getattr(e, 'status', '')}", flush=True)
                if e.code == 429:
                    # 한도는 기다려도 곧 풀리지 않는다. 한도가 따로인 대체 모델로 한 번만 넘어간다.
                    other = self._fallback
                    if other and other != model:
                        plan, i = [other], 0
                        continue
                    raise LLMRateLimited("AI 사용량 한도 (429)") from None
                if (e.code or 0) < 500:
                    raise
                wait = RETRY_WAITS[min(i, len(RETRY_WAITS) - 1)]
            i += 1
            if i >= len(plan):
                if timed_out:
                    raise LLMTimeout("AI 응답 시간 초과")
                raise LLMBusy("AI 서버가 응답하지 않아요")
            left = remaining()
            if left is not None and left - wait < MIN_ATTEMPT:  # 기다리고 나면 시도할 시간이 없다
                raise LLMTimeout("남은 시간이 부족해요")
            if wait:
                await asyncio.sleep(wait)
        parsed = resp.parsed
        if isinstance(parsed, schema):
            return parsed
        if resp.text:
            return schema.model_validate_json(resp.text)
        raise LLMRefused("AI 가 답하지 않았어요")


class ClaudeLLM:
    """Anthropic Claude. 키: ANTHROPIC_API_KEY, 모델: CLAUDE_MODEL"""

    def __init__(self, model: str | None = None) -> None:
        import anthropic

        self._client = anthropic.AsyncAnthropic()
        self._model = model or os.getenv("CLAUDE_MODEL", "claude-opus-5-5")

    async def ask(self, system: str, user: str, schema: type[T], max_tokens: int = 4000) -> T:
        resp = await self._client.messages.parse(
            model=self._model,
            max_tokens=max_tokens,
            system=system,
            messages=[{"role": "user", "content": user}],
            output_format=schema,
        )
        if resp.stop_reason == "refusal" or resp.parsed_output is None:
            raise LLMRefused(f"AI 가 답하지 않았어요 (stop_reason={resp.stop_reason})")
        return resp.parsed_output


_PROVIDERS = {"gemini": GeminiLLM, "claude": ClaudeLLM}


def make_llm(provider: str | None = None) -> StructuredLLM:
    name = (provider or os.getenv("AI_PROVIDER", "gemini")).lower()
    if name not in _PROVIDERS:
        raise ValueError(f"AI_PROVIDER 는 {list(_PROVIDERS)} 중 하나여야 해요 (지금: {name})")
    return _PROVIDERS[name]()
