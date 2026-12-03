"""교차검토. 가짜 검토 AI·가상 조문만 사용 (실제 Groq·OpenRouter 를 부르지 않는다)."""
from __future__ import annotations

import asyncio
import json

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import counsel_router, qa_router, review
from counsel.law_source import StaticLawSource
from counsel.review import OpenAICompatReviewer, ReviewUnavailable, _Issue, _ReviewOut, make_reviewer
from counsel.router import get_law_source, get_llm, get_reviewer
from tests.test_counsel import A1, A2, GOOD, FakeLLM
from tests.test_qa import A as QA_ART
from tests.test_qa import FakeLLM as QaLLM


class FakeReviewer:
    name = "fake reviewer"

    def __init__(self, issues=None, fail: Exception | None = None):
        self.issues, self.fail, self.seen = issues or [], fail, []

    async def review(self, question, sentences, auths):
        self.seen.append((question, sentences, [a.id for a in auths]))
        if self.fail:
            raise self.fail
        return _ReviewOut(issues=self.issues)


def client(reviewer, router=counsel_router, llm=None, arts=(A1, A2)):
    app = FastAPI()
    app.include_router(router)
    app.dependency_overrides[get_llm] = lambda: llm or FakeLLM(GOOD)
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource(list(arts))
    if reviewer is not None:
        app.dependency_overrides[get_reviewer] = lambda: reviewer
    return TestClient(app)


REQ = {"stage": "police", "event": "notice", "message": "불송치 통지서 받았어요. 제 번호 010-9999-8888"}


def test_no_reviewer_is_off_and_answer_unchanged():
    body = client(None).post("/counsel", json=REQ).json()
    assert body["review"]["status"] == "off"
    assert all(s["name"] != "교차검토" for s in body["how_made"])


def test_passed_when_no_issues():
    rv = FakeReviewer()
    body = client(rv).post("/counsel", json=REQ).json()
    assert body["review"]["status"] == "passed"
    step = [s for s in body["how_made"] if s["name"] == "교차검토"][0]
    assert "문제 없음" in step["did"]
    q, sentences, ids = rv.seen[0]
    assert "8888" not in q  # 가린 글만 보냄
    assert ids[0] == A1.id  # 인용된 조문을 먼저 보냄
    assert any("이의신청" in s for s in sentences)


def test_flagged_and_server_rechecks_article_ids():
    rv = FakeReviewer(issues=[
        _Issue(n=2, error_type="missing_condition", article_id=A1.id, fix="통지를 받은 날부터 10일 이내에 신청해야 해요."),
        _Issue(n=1, error_type="wrong_article", article_id="law:없는법:제1조", fix="형법 제999조를 보세요."),
        _Issue(n=99, error_type="other", article_id="", fix="없는 문장"),
        _Issue(n=3, error_type="overclaim", article_id="", fix="결과는 단정할 수 없어요."),
    ])
    body = client(rv).post("/counsel", json=REQ).json()
    r = body["review"]
    assert r["status"] == "flagged"
    notes = {n["error_type"]: n for n in r["notes"]}
    assert len(r["notes"]) == 3  # 없는 문장 번호는 버림
    assert notes["missing_condition"]["status"] == "confirmed"
    assert notes["missing_condition"]["article_title"].startswith("형사소송법")
    assert notes["wrong_article"]["status"] == "pending"  # 없는 조문 id → 검토 보류
    assert "제999조" not in notes["wrong_article"]["fix"]  # 조회 안 된 조문 번호는 지움
    assert notes["overclaim"]["status"] == "confirmed"  # 과장은 조문 없이도 지적 가능
    assert notes["missing_condition"]["type_label"] == "요건·예외 빠짐"
    # 답은 막지 않는다
    assert body["reply"] and body["citations"]


@pytest.mark.parametrize("err", [ReviewUnavailable("검토 AI 키가 아직 없어요"), RuntimeError("boom")])
def test_reviewer_failure_marks_pending_not_error(err):
    r = client(FakeReviewer(fail=err)).post("/counsel", json=REQ)
    assert r.status_code == 200
    body = r.json()
    assert body["review"]["status"] == "pending" and body["review"]["reason"]
    step = [s for s in body["how_made"] if s["name"] == "교차검토"][0]
    assert step["status"] == "skipped" and "검토 보류" in step["did"]


def test_qa_review():
    rv = FakeReviewer(issues=[_Issue(n=1, error_type="no_basis", article_id="", fix="고친 문장")])
    c = client(rv, router=qa_router, llm=QaLLM(), arts=(QA_ART,))
    body = c.post("/ask", json={"question": "배상명령이 뭐예요?"}).json()
    assert body["review"]["status"] == "flagged"
    assert body["review"]["notes"][0]["fix"] == "고친 문장"


def test_qa_off_topic_has_no_review_call():
    rv = FakeReviewer()
    c = client(rv, router=qa_router, llm=QaLLM(scope="off_topic"), arts=(QA_ART,))
    c.post("/ask", json={"question": "날씨"})
    assert rv.seen == []


def test_make_reviewer_env(monkeypatch):
    for k in ("REVIEW_PROVIDER", "GROQ_API_KEY", "OPENROUTER_API_KEY", "REVIEW_MODEL", "REVIEW_API_KEY", "REVIEW_BASE_URL"):
        monkeypatch.delenv(k, raising=False)
    r = make_reviewer()  # 키 없음 → 검토 보류용
    with pytest.raises(ReviewUnavailable):
        asyncio.run(r.review("q", ["a"], []))
    monkeypatch.setenv("OPENROUTER_API_KEY", "k")
    assert make_reviewer().name == "openrouter nvidia/nemotron-3.5-super-vl:free"
    monkeypatch.setenv("GROQ_API_KEY", "k")
    assert make_reviewer().name == "groq qwen/qwen3.8-27b"
    monkeypatch.setenv("REVIEW_PROVIDER", "openai")
    monkeypatch.setenv("REVIEW_API_KEY", "k")
    monkeypatch.setenv("REVIEW_MODEL", "gpt-6-luna")
    assert make_reviewer().name == "openai gpt-6-luna"
    monkeypatch.setenv("REVIEW_PROVIDER", "none")
    assert isinstance(make_reviewer(), review.NoReviewer)


def _mock(monkeypatch, handler):
    real = httpx.AsyncClient

    def factory(*a, **kw):
        kw["transport"] = httpx.MockTransport(handler)
        return real(*a, **kw)

    monkeypatch.setattr(review.httpx, "AsyncClient", factory)


def test_http_reviewer_sends_strict_schema_and_parses(monkeypatch):
    sent = []

    def handler(req: httpx.Request):
        sent.append(json.loads(req.content))
        content = ('<think>음</think>{"checks":[{"n":1,"basis":"","verdict":"issue","error_type":"overclaim","fix":"f"},'
                   '{"n":2,"basis":"law:형사소송법:제245조의7","verdict":"ok","error_type":"none","fix":""}]}')
        return httpx.Response(200, json={"choices": [{"message": {"content": content}}]})

    _mock(monkeypatch, handler)
    rv = OpenAICompatReviewer("groq", "k", "qwen/qwen3.8-27b", "https://x.test/v1", {"reasoning_effort": "none"})
    out = asyncio.run(rv.review("질문 010-1234-5678", ["문장", "둘째"], [A1]))
    assert [i.n for i in out.issues] == [1] and out.issues[0].error_type == "overclaim"  # ok 판정은 버림
    b = sent[0]
    assert b["response_format"]["json_schema"]["strict"] is True
    assert b["reasoning_effort"] == "none"
    assert "5678" not in b["messages"][1]["content"]


def test_http_reviewer_retries_without_extra_on_400_and_maps_429(monkeypatch):
    calls = []

    def handler(req):
        b = json.loads(req.content)
        calls.append("reasoning_effort" in b)
        return httpx.Response(400) if "reasoning_effort" in b else httpx.Response(429)

    _mock(monkeypatch, handler)
    rv = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1", {"reasoning_effort": "none"})
    with pytest.raises(ReviewUnavailable, match="꽉 찼"):
        asyncio.run(rv.review("q", ["s"], []))
    assert calls == [True, False]


def test_http_reviewer_bad_json(monkeypatch):
    _mock(monkeypatch, lambda req: httpx.Response(200, json={"choices": [{"message": {"content": "모르겠어요"}}]}))
    rv = OpenAICompatReviewer("openrouter", "k", "m", "https://x.test/v1")
    with pytest.raises(ReviewUnavailable, match="모양"):
        asyncio.run(rv.review("q", ["s"], []))


def test_split_sentences():
    s = review.split_sentences("첫 문장이에요. 둘째예요!\n셋째", ["할 일 하나", " "])
    assert s == ["첫 문장이에요.", "둘째예요!", "셋째", "할 일 하나"]


def test_no_articles_means_pending_not_passed():
    """12/3 폰 테스트: 조문을 하나도 못 찾았는데 '고칠 문장이 없었어요'로 나옴 → 검토 보류"""
    rv = FakeReviewer()
    c = client(rv, router=qa_router, llm=QaLLM(), arts=())
    body = c.post("/ask", json={"question": "배상명령이 뭐예요?"}).json()
    assert body["review"]["status"] == "pending" and "조문" in body["review"]["reason"]
    assert rv.seen == []  # 검토 AI 를 부르지도 않음


def test_http_reviewer_ladder_falls_back_on_400_and_remembers(monkeypatch):
    """12/3 폰 재테스트: Groq 400 → strict+옵션 → strict → 느슨한 스키마 → JSON 모드 순으로 단순하게 다시 시도"""
    seen = []

    def handler(req):
        b = json.loads(req.content)
        rf = b["response_format"]
        seen.append("json_object" if rf["type"] == "json_object" else ("strict" if rf["json_schema"]["strict"] else "loose"))
        if rf["type"] != "json_object":
            return httpx.Response(400, json={"error": {"message": "nope"}})
        ok = '{"checks":[{"n":1,"basis":"","verdict":"ok","error_type":"none","fix":""}]}'
        return httpx.Response(200, json={"choices": [{"message": {"content": ok}}]})

    _mock(monkeypatch, handler)
    rv = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1", {"reasoning_effort": "none"})
    out = asyncio.run(rv.review("q", ["문장"], [A1]))
    assert out.issues == []
    assert seen == ["strict", "strict", "loose", "json_object"]
    seen.clear()
    asyncio.run(rv.review("q", ["문장"], [A1]))
    assert seen == ["json_object"]  # 통한 단계를 기억
