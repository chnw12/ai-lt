"""서류 초안 AI 다듬기. 가짜 AI 만 사용."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import draft_router
from counsel.draft import DraftOut, guard
from counsel.router import get_llm


class FakeLLM:
    def __init__(self, paras):
        self.paras, self.seen = paras, []

    async def ask(self, system, user, schema, max_tokens=4000):
        self.seen.append(user)
        return DraftOut(paragraphs=self.paras)


def make(llm):
    app = FastAPI()
    app.include_router(draft_router)
    app.dependency_overrides[get_llm] = lambda: llm
    return TestClient(app)


def test_made_up_numbers_and_articles_are_fixed():
    llm = FakeLLM([
        "저는 2026년 11월 2일 중고거래로 350,000원을 보냈습니다.",
        "상대방은 500만원을 더 요구했고 형법 제347조에 따라 무조건 처벌받아야 합니다.",
    ])
    r = make(llm).post("/draft", json={
        "kind": "plea", "amount": 350000,
        "facts": ["2026-11-02 중고거래로 돈을 보냄", "연락처 010-1234-5678 로 연락이 끊김"],
    })
    body = r.json()
    assert r.status_code == 200
    p = " ".join(body["paragraphs"])
    assert "350,000원" in p and "2026년 11월 2일" in p
    assert "500" not in p and "[확인 필요]" in p
    assert "제347조" not in p and "무조건" not in p
    assert body["fixed"] >= 3 and body["notes"]
    assert all("5678" not in u for u in llm.seen)


def test_guard_keeps_allowed():
    out, n = guard(["35만원을 11월 2일에 보냈습니다."], "35만원 11월 2일")
    assert n == 0 and out == ["35만원을 11월 2일에 보냈습니다."]


def test_input_limits():
    c = make(FakeLLM(["a"]))
    assert c.post("/draft", json={"kind": "plea", "facts": []}).status_code == 422
    assert c.post("/draft", json={"kind": "complaint", "facts": ["a"]}).status_code == 422
