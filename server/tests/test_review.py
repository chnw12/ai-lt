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


CLAIMS = GOOD.model_copy(update={"todo": [
    "이의신청은 통지를 받은 날부터 10일 이내에 할 수 있어요.", "신청서는 경찰서에 낼 수 있어요.", "결과는 보장되지 않아요.", "넷째 할 일"]})


def test_non_claim_sentences_are_not_reviewed():
    rv = FakeReviewer()
    client(rv).post("/counsel", json=REQ)
    seen = rv.seen[0][1]
    assert not any(x.endswith("확인하기") or x.endswith("정리하기") for x in seen)  # 할 일 한 줄은 뺀다
    assert not any("받으셨군요" in x for x in seen)  # 공감 문장도 뺀다


def test_flagged_and_server_rechecks_article_ids():
    rv = FakeReviewer(issues=[
        _Issue(n=2, error_type="missing_condition", article_id=A1.id, fix="통지를 받은 날부터 10일 이내에 신청해야 해요."),
        _Issue(n=1, error_type="wrong_article", article_id="law:없는법:제1조", fix="형법 제999조를 보세요."),
        _Issue(n=99, error_type="other", article_id="", fix="없는 문장"),
        _Issue(n=3, error_type="overclaim", article_id="", fix="결과는 단정할 수 없어요."),
    ])
    body = client(rv, llm=FakeLLM(CLAIMS)).post("/counsel", json=REQ).json()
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


_REAL_CLIENT = httpx.AsyncClient


def _mock(monkeypatch, handler):
    real = _REAL_CLIENT  # 한 테스트에서 두 번 바꿔도 처음 것이 덮어쓰지 않게 진짜 클래스를 따로 잡아 둔다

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


def test_request_stays_small_for_groq_free_tpm(monkeypatch):
    """Groq 무료는 분당 8천 토큰. 긴 답·긴 조문 8개를 줘도 보내는 글이 3500자 안쪽이고 최대 출력도 작다."""
    from counsel.law_source import Authority

    sent = []

    def handler(req):
        sent.append(json.loads(req.content))
        ok = [{"n": i, "basis": "", "verdict": "ok", "error_type": "none", "fix": ""} for i in range(1, 9)]
        return httpx.Response(200, json={"choices": [{"message": {"content": json.dumps({"checks": ok})}}]})

    _mock(monkeypatch, handler)
    long_auths = [Authority(id=f"law:{'긴법령이름' * 8}:제{i}조", title=f"긴법령이름 제{i}조(제목)", text="조문 내용입니다. " * 200)
                  for i in range(8)]
    sentences = ["이것은 아주 긴 문장입니다. " * 30] * 20
    rv = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1")
    asyncio.run(rv.review("질문" * 400, review.split_sentences(" ".join(sentences))[:20], review.pick_articles(long_auths, [])))
    b = sent[0]
    total = sum(len(m["content"]) for m in b["messages"])
    assert total < 3500, total
    assert b["max_tokens"] <= 700


def test_429_cooldown_and_short_ids(monkeypatch):
    calls = []

    def handler(req):
        calls.append(1)
        return httpx.Response(429, headers={"retry-after": "12"},
                              json={"error": {"message": "Rate limit reached ... tokens per minute (TPM): Limit 8000"}})

    _mock(monkeypatch, handler)
    rv = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1")
    with pytest.raises(ReviewUnavailable, match="12초|13초"):
        asyncio.run(rv.review("q", ["s"], [A1]))
    with pytest.raises(ReviewUnavailable, match="꽉 찼"):  # 쿨다운 중에는 부르지 않는다
        asyncio.run(rv.review("q", ["s"], [A1]))
    assert len(calls) == 1

    # 짧은 id(A1) 로 온 근거는 진짜 조문 id 로 되돌린다
    def ok(req):
        body = json.loads(req.content)
        assert "[id=A1]" in body["messages"][1]["content"] and A1.id not in body["messages"][1]["content"]
        c = '{"checks":[{"n":1,"basis":"A1","verdict":"issue","error_type":"missing_condition","fix":"고침"}]}'
        return httpx.Response(200, json={"choices": [{"message": {"content": c}}]})

    _mock(monkeypatch, ok)
    rv2 = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1")
    res = asyncio.run(review.run_review(rv2, "q", ["문장 하나"], [A1]))
    assert res.notes[0].article_id == A1.id and res.notes[0].status == "confirmed"


def test_daily_limit_message(monkeypatch):
    _mock(monkeypatch, lambda req: httpx.Response(429, json={"error": {"message": "tokens per day (TPD): Limit 200000"}}))
    rv = OpenAICompatReviewer("groq", "k", "m", "https://x.test/v1")
    with pytest.raises(ReviewUnavailable, match="하루"):
        asyncio.run(rv.review("q", ["s"], [A1]))


def test_long_article_excerpt_keeps_relevant_part():
    from counsel.review import _excerpt
    text = "가나다 " * 300 + "증인으로 출석한 피해자는 말로 배상을 신청할 수 있다." + " 라마바" * 50
    out = _excerpt(text, ["증인으로 출석하면 말로 배상 신청 가능해요."], 300)
    assert "말로 배상을 신청" in out


def test_normalize_query_alias():
    from counsel.law_source import TELECOM_LAW, normalize_query
    old = "전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법 제3조"
    assert normalize_query(old) == f"{TELECOM_LAW} 제3조"
    assert normalize_query("소촉법 제26조") == "소송촉진 등에 관한 특례법 제26조"
