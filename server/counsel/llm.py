"""AI 호출 부분. 제공사를 env 하나로 바꿔 끼운다: AI_PROVIDER=gemini | claude

어느 쪽이든 정해진 JSON 모양(pydantic 모델)으로만 답을 받는다.
새 제공사를 넣으려면 ask() 하나만 같은 모양으로 만든 클래스를 추가하고 make_llm 에 등록하면 된다.
"""
from __future__ import annotations

import asyncio
import os
from typing import Protocol, TypeVar

from pydantic import BaseModel

T = TypeVar("T", bound=BaseModel)


class LLMRefused(RuntimeError):
    pass


class LLMBusy(RuntimeError):
    """AI 사용량 한도(429)나 일시 과부하(5xx). 잠시 뒤 다시 하면 되는 오류."""


RETRY_WAITS = (2.0, 2.0, 4.0)  # 세 번까지 다시 시도 (앞 두 번은 주 모델, 그 뒤는 대체 모델)


class StructuredLLM(Protocol):
    async def ask(self, system: str, user: str, schema: type[T], max_tokens: int = 4000) -> T: ...


class GeminiLLM:
    """Google Gemini (google-genai SDK). 키: GEMINI_API_KEY, 모델: GEMINI_MODEL"""

    def __init__(self, model: str | None = None) -> None:
        from google import genai

        self._client = genai.Client(api_key=os.environ["GEMINI_API_KEY"])
        self._model = model or os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
        # 주 모델이 몰려서(503) 계속 안 되면 쓰는 대체 모델. 끄려면 GEMINI_FALLBACK_MODEL= (빈 값)
        self._fallback = os.getenv("GEMINI_FALLBACK_MODEL", "gemini-2.5-flash")

    async def ask(self, system: str, user: str, schema: type[T], max_tokens: int = 4000) -> T:
        from google.genai import errors, types

        config = types.GenerateContentConfig(
            system_instruction=system,
            response_mime_type="application/json",
            response_schema=schema,
            max_output_tokens=max_tokens,
        )
        for attempt in range(len(RETRY_WAITS) + 1):
            try:
                model = self._fallback if (attempt >= 2 and self._fallback) else self._model
                resp = await self._client.aio.models.generate_content(
                    model=model, contents=user, config=config
                )
                break
            except errors.APIError as e:
                busy = e.code == 429 or (e.code or 0) >= 500
                print(f"Gemini 오류 {e.code} (시도 {attempt + 1}, 모델 {model}): {getattr(e, 'status', '')}", flush=True)
                if not busy:
                    raise
                if attempt == len(RETRY_WAITS):
                    raise LLMBusy(f"AI 서버 응답 {e.code}") from None
                await asyncio.sleep(RETRY_WAITS[attempt])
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
