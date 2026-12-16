"""12/17: Gemini 시간 제한, 429/503 구분, 전체 마감, 법령 병렬 조회, 캐시 예열. 가짜 AI·가짜 법령."""
from __future__ import annotations

import asyncio
import time

import pytest
from google.genai import errors

from counsel import llm as L, pipeline, prewarm, review, router
from counsel.law_source import LawLookupError
from counsel.pipeline import IntakeOut
from counsel.schemas import CounselRequest
from tests.test_counsel import A1, A2, GOOD, FakeLLM
from tests.test_review import FakeReviewer, client


class Resp:
    parsed = None
    text = '{"summary":"s","event_type":"e","search_queries":[],"missing_info":[],"fraud_type":"other","sub_label":"","sub_tips":[]}'


def gemini(monkeypatch, *behaviours):
    """behaviours: 'hang' | 상태코드 | 'ok' 를 시도 순서대로"""
    monkeypatch.setenv("GEMINI_API_KEY", "x")
    monkeypatch.setattr(L, "RETRY_WAITS", (0.0, 0.0))
    monkeypatch.setattr(L, "ATTEMPT_TIMEOUT", 0.1)
    monkeypatch.setattr(L, "MIN_ATTEMPT", 0.05)
    g = L.GeminiLLM()
    seen: list[str] = []

    async def fake(*, model, contents, config):
        b = behaviours[min(len(seen), len(behaviours) - 1)]
        seen.append(model)
        if b == "hang":
            await asyncio.sleep(600)
        if b == "ok":
            return Resp()
        cls = errors.ClientError if b < 500 else errors.ServerError
        raise cls(b, {"error": {"code": b, "message": "x", "status": "X"}})

    monkeypatch.setattr(g._client.aio.models, "generate_content", fake)
    return g, seen


def ask(g):
    return asyncio.run(g.ask("s", "u", IntakeOut))


def test_hanging_call_is_cut_and_retried(monkeypatch):
    g, seen = gemini(monkeypatch, "hang", "ok")
    t = time.monotonic()
    assert ask(g).summary == "s"
    assert len(seen) == 2 and time.monotonic() - t < 2


def test_all_attempts_hang_gives_timeout(monkeypatch):
    g, seen = gemini(monkeypatch, "hang")
    with pytest.raises(L.LLMTimeout):
        ask(g)
    assert len(seen) == 3


def test_503_retries_primary_then_fallback(monkeypatch):
    g, seen = gemini(monkeypatch, 503)
    with pytest.raises(L.LLMBusy) as e:
        ask(g)
    assert not isinstance(e.value, (L.LLMTimeout, L.LLMRateLimited))
    assert seen == [g._model, g._model, g._fallback]


def test_429_goes_to_fallback_once(monkeypatch):
    g, seen = gemini(monkeypatch, 429)
    with pytest.raises(L.LLMRateLimited):
        ask(g)
    assert seen == [g._model, g._fallback]


def test_429_without_fallback_fails_at_once(monkeypatch):
    monkeypatch.setenv("GEMINI_FALLBACK_MODEL", "")
    g, seen = gemini(monkeypatch, 429)
    with pytest.raises(L.LLMRateLimited):
        ask(g)
    assert len(seen) == 1


def test_no_retry_when_time_is_short(monkeypatch):
    g, seen = gemini(monkeypatch, 503)
    monkeypatch.setattr(L, "RETRY_WAITS", (5.0, 5.0))
    with L.deadline(1.0), pytest.raises(L.LLMTimeout):
        ask(g)
    assert len(seen) == 1


def test_deadline_caps_a_single_attempt(monkeypatch):
    g, seen = gemini(monkeypatch, "hang")
    monkeypatch.setattr(L, "ATTEMPT_TIMEOUT", 600.0)
    t = time.monotonic()
    with L.deadline(0.3), pytest.raises(L.LLMTimeout):
        ask(g)
    assert time.monotonic() - t < 2


def test_nested_deadline_keeps_the_earlier_one():
    with L.deadline(1.0):
        with L.deadline(100.0):
            assert L.remaining() <= 1.0
    assert L.remaining() is None


def test_sdk_retry_is_off(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "x")
    g = L.GeminiLLM()
    assert g._client._api_client._http_options.retry_options.attempts == 1


# ---- 상담 전체

BODY = {"stage": "beforeReport", "message": "가상 사건", "fraud_type": "phishing"}


@pytest.mark.parametrize("exc,status,word", [
    (L.LLMTimeout("t"), 504, "기본 안내"),
    (L.LLMRateLimited("r"), 429, "한도"),
    (L.LLMBusy("b"), 503, "몰려"),
])
def test_http_status_per_failure(exc, status, word):
    class Down(FakeLLM):
        async def ask(self, *a, **k):
            raise exc

    r = client(FakeReviewer(), llm=Down(GOOD), arts=(A1, A2)).post("/counsel", json=BODY)
    assert r.status_code == status and word in r.json()["detail"]


def test_whole_counsel_stops_at_deadline(monkeypatch):
    monkeypatch.setattr(router, "COUNSEL_DEADLINE", 0.3)

    class Hang(FakeLLM):
        async def ask(self, *a, **k):
            await asyncio.sleep(600)

    t = time.monotonic()
    r = client(FakeReviewer(), llm=Hang(GOOD), arts=(A1, A2)).post("/counsel", json=BODY)
    assert r.status_code == 504 and time.monotonic() - t < 3


def test_review_is_skipped_not_fatal_when_time_is_short():
    async def run():
        with L.deadline(10):
            return await review.run_review(review.OutOfTime(FakeReviewer()), "q", ["경찰서에 제출하세요."], [A1])

    out = asyncio.run(run())
    assert out.status == "pending" and "시간" in out.reason


# ---- 법령 병렬 조회

class Laws:
    def __init__(self, fail=()):
        self.calls: list[str] = []
        self.fail = set(fail)

    async def search(self, q, limit=3):
        self.calls.append(q)
        await asyncio.sleep(0)
        if q in self.fail:
            raise LawLookupError("timeout")
        return []


def test_predetermined_laws_start_before_intake_finishes():
    laws = Laws()
    seen_during_intake: list[str] = []

    class Slow(FakeLLM):
        async def ask(self, system, user, schema, max_tokens=4000):
            if schema is IntakeOut:
                await asyncio.sleep(0.05)
                seen_during_intake.extend(laws.calls)
            return await super().ask(system, user, schema, max_tokens)

    req = CounselRequest(**BODY)
    expected = pipeline.predetermined_queries(req)
    asyncio.run(pipeline.run_counsel(req, Slow(GOOD), laws))
    assert expected and set(expected) <= set(seen_during_intake)
    assert len(laws.calls) == len(set(laws.calls))  # 접수 뒤에는 새 조문만, 중복 없음


def test_prefetch_is_cleaned_up_when_intake_fails():
    cancelled = []

    class Stuck:
        async def search(self, q, limit=3):
            try:
                await asyncio.sleep(600)
            except asyncio.CancelledError:
                cancelled.append(q)
                raise

    class Down(FakeLLM):
        async def ask(self, *a, **k):
            await asyncio.sleep(0.05)
            raise L.LLMTimeout("t")

    req = CounselRequest(**BODY)
    with pytest.raises(L.LLMTimeout):
        asyncio.run(pipeline.run_counsel(req, Down(GOOD), Stuck()))
    assert set(cancelled) == set(pipeline.predetermined_queries(req))


def test_notice_article_is_predetermined_only_when_received():
    got = pipeline.predetermined_queries(CounselRequest(stage="beforeReport", message="불송치 통지서를 어제 받았어요"))
    no = pipeline.predetermined_queries(CounselRequest(stage="beforeReport", message="불송치 통지를 못 받았어요"))
    assert "형사소송법 제245조의7" in got and "형사소송법 제245조의7" not in no


# ---- 캐시 예열

def test_prewarm_continues_past_failures():
    qs = prewarm.queries()
    laws = Laws(fail={qs[0]})
    ok, failed = asyncio.run(prewarm.warm_once(laws))
    assert failed == 1 and ok == len(qs) - 1


def test_startup_does_not_wait_for_prewarm(monkeypatch):
    from fastapi.testclient import TestClient

    import main
    from counsel.law_source import LawGoKrSource

    monkeypatch.setenv("GEMINI_API_KEY", "x")
    monkeypatch.setenv("LAW_OC", "x")

    async def never(self, q, limit=3):
        await asyncio.sleep(600)

    monkeypatch.setattr(LawGoKrSource, "search", never)
    monkeypatch.setattr(main, "make_law_source", lambda: LawGoKrSource())
    t = time.monotonic()
    saved = dict(main.app.dependency_overrides)
    try:
        with TestClient(main.app) as c:
            assert c.get("/health").json()["ok"] is True
    finally:
        main.app.dependency_overrides.clear()
        main.app.dependency_overrides.update(saved)
    assert time.monotonic() - t < 5
