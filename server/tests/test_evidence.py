"""증거 사진 글 분류. 가짜 AI·가상 글만 사용."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import evidence_router
from counsel.evidence import ReadOut
from counsel.router import get_llm


class FakeLLM:
    def __init__(self, out=None):
        self.out, self.seen = out or ReadOut(kind="transfer", note="12월 3일 35만원 이체 010-1234-5678"), []

    async def ask(self, system, user, schema, max_tokens=4000):
        self.seen.append(user)
        return self.out


def make(llm):
    app = FastAPI()
    app.include_router(evidence_router)
    app.dependency_overrides[get_llm] = lambda: llm
    return TestClient(app)


def test_transfer_text_is_classified_and_masked():
    llm = FakeLLM()
    b = make(llm).post("/evidence/read", json={"text": "12월 3일 이체 350,000원 홍길동 110-1234-567890 계좌로 보냈어요"}).json()
    assert b["kind"] == "transfer" and b["usable"] is True
    assert "5678" not in b["note"]
    assert all("567890" not in u for u in llm.seen)


def test_empty_or_unrelated_text_skips_ai():
    llm = FakeLLM()
    c = make(llm)
    for t in ["", "ㅋㅋ", "오늘 하늘이 정말 맑고 예쁘네요 산책하기 좋은 날씨"]:
        b = c.post("/evidence/read", json={"text": t}).json()
        assert b["usable"] is False and b["kind"] == "unrelated"
    assert llm.seen == []


def test_ai_can_mark_unrelated():
    llm = FakeLLM(ReadOut(kind="unrelated", note="밈 사진"))
    b = make(llm).post("/evidence/read", json={"text": "송금 이라는 글자가 있지만 밈 사진입니다 ㅋㅋㅋㅋ"}).json()
    assert b["usable"] is False
