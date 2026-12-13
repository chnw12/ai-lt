"""법령 조회 재시도·캐시와 검증 상태 (12/13). 가짜 법제처 응답·가상 조문만."""
from __future__ import annotations

import asyncio

import httpx
import pytest

from counsel import law_source, pipeline, qa_router, verify
from counsel.law_source import Authority, LawGoKrSource, LawLookupError, StaticLawSource
from counsel.review import ReviewUnavailable
from tests.test_counsel import A1, A2, GOOD, FakeLLM
from tests.test_qa import A as QA_ART
from tests.test_qa import FakeLLM as QaLLM
from tests.test_review import REQ, FakeReviewer, client

LIST = {"LawSearch": {"law": [{"법령명한글": "형법", "법령일련번호": "1", "현행연혁코드": "현행"}]}}
BODY = {"법령": {"조문": {"조문단위": [{"조문번호": "347", "조문여부": "조문", "조문제목": "사기", "조문내용": "가상 조문"}]}}}


@pytest.fixture(autouse=True)
def no_wait(monkeypatch):
    monkeypatch.setattr(law_source, "RETRY_WAITS", (0, 0))


def source(*first):
    """first 에 적은 실패를 차례로 낸 뒤 정상 응답"""
    calls, queue = [], list(first)

    def handler(req):
        calls.append(req.url.path)
        if queue:
            f = queue.pop(0)
            if isinstance(f, Exception):
                raise f
            return f
        return httpx.Response(200, json=LIST if "lawSearch" in req.url.path else BODY)

    return LawGoKrSource("k", httpx.AsyncClient(transport=httpx.MockTransport(handler))), calls


def find(src, q="형법 제347조"):
    return asyncio.run(src.search(q))


@pytest.mark.parametrize("fail", [
    httpx.ReadTimeout("t"), httpx.ConnectError("c"), httpx.Response(429), httpx.Response(503),
    httpx.Response(200, text="<html>점검</html>"),
])
def test_first_failure_then_success(fail):
    src, calls = source(fail)
    assert find(src)[0].title == "형법 제347조(사기)"
    assert len(calls) == 3  # 실패 1 + 검색 + 본문


@pytest.mark.parametrize("fail,kind", [(httpx.ReadTimeout("t"), "timeout"), (httpx.Response(429), "rate_limit")])
def test_all_retries_fail_and_nothing_cached(fail, kind):
    src, calls = source(fail, fail, fail)
    with pytest.raises(LawLookupError) as e:
        find(src)
    assert e.value.kind == kind and len(calls) == 3
    assert find(src)  # 실패를 기억하지 않는다


def test_client_error_is_not_retried():
    src, calls = source(httpx.Response(403))
    with pytest.raises(LawLookupError):
        find(src)
    assert len(calls) == 1


def test_empty_body_is_failure_not_missing_article():
    src, _ = source(httpx.Response(200, json=LIST), httpx.Response(200, json={"법령": {}}))
    with pytest.raises(LawLookupError):
        find(src)
    assert find(src)


def test_wrong_article_number_is_empty_and_success_is_cached(monkeypatch):
    src, calls = source()
    assert find(src, "형법 제999조") == []
    assert find(src) and len(calls) == 2
    monkeypatch.setattr(law_source, "_today", lambda: "2999-01-01")  # 날짜가 바뀌면 다시 받는다
    assert find(src) and len(calls) == 4


class Flaky(StaticLawSource):
    def __init__(self, arts, bad):
        super().__init__(arts)
        self.bad = bad

    async def search(self, query, limit=3):
        if self.bad(query):
            raise LawLookupError("timeout")
        return await super().search(query, limit)


def counsel(laws, llm=None, reviewer=None):
    from counsel.router import get_law_source

    c = client(reviewer or FakeReviewer(), llm=llm)
    c.app.dependency_overrides[get_law_source] = lambda: laws
    return c.post("/counsel", json=REQ).json()


def test_review_ok_but_law_lookup_failed_is_held():
    llm = FakeLLM(GOOD.model_copy(update={"reply": "통지를 받은 날부터 10일 이내에 하세요. 증거를 모아 두세요."}))
    body = counsel(Flaky([], lambda q: True), llm)
    v = body["verification"]
    assert (v["law"], v["citation"], v["overall"]) == ("failed", "held", "held")
    assert "10일" not in body["reply"] and body["deadlines"] == []
    step = next(s for s in body["how_made"] if s["name"] == "교차검토")
    assert "문제 없음" not in step["did"]
    assert "연결 실패" in next(s for s in body["how_made"] if s["name"] == "법령·판례 조회")["did"]


def test_partial_lookup():
    v = counsel(Flaky([A1, A2], lambda q: "246" in q or "245조의6" in q))["verification"]
    assert v["law"] == "partial" and v["overall"] != "done"


def test_law_ok_but_review_fails():
    v = counsel(StaticLawSource([A1, A2]), reviewer=FakeReviewer(fail=ReviewUnavailable("x")))["verification"]
    assert v["review"] == "held" and v["citation"] in ("done", "partial") and v["overall"] == "held"


def test_zero_citations_is_never_done():
    llm = FakeLLM(GOOD.model_copy(update={"citations": [], "deadlines": []}))
    v = counsel(StaticLawSource([A1, A2]), llm)["verification"]
    assert v["citation"] == "failed" and v["overall"] == "held"


def test_made_up_article_is_not_counted():
    from counsel.schemas import Verification

    llm = FakeLLM(GOOD.model_copy(update={"citations": [pipeline.CiteOut(id="law:없는법:제1조", quote="없음")], "deadlines": []}))
    body = counsel(StaticLawSource([A1, A2]), llm)
    assert body["citations"] == [] and body["verification"]["overall"] == "held"


def test_general_question_without_law_is_not_applicable():
    llm = QaLLM()
    real = llm.ask

    async def ask(system, user, schema, max_tokens=4000):
        out = await real(system, user, schema, max_tokens)
        if hasattr(out, "search_queries"):
            out = out.model_copy(update={"search_queries": [], "scope": "general"})
        else:
            out = out.model_copy(update={"citations": [], "answer": "증거는 날짜순으로 모아 두면 좋아요."})
        return out

    llm.ask = ask
    body = client(FakeReviewer(), router=qa_router, llm=llm, arts=(QA_ART,)).post("/ask", json={"question": "자료 정리 요령"}).json()
    assert body["verification"]["law"] == "none" and body["verification"]["overall"] == "none"
    assert body["review"]["status"] == "off"


def test_deadline_sentences_kept_only_when_in_source():
    art = Authority(id="law:가상법:제1조", title="가상법 제1조", text="통지받은 날부터 30일 이내에 신청한다.")
    out = verify.drop_unbacked_deadlines("30일 이내에 하세요. 3일 안에 하세요. 증거를 모으세요.", [art])
    assert out == "30일 이내에 하세요. 증거를 모으세요."
