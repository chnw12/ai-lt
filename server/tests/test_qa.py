"""일반 법률 질문. 가짜 AI·가상 조문만 사용."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import qa_router
from counsel.law_source import Authority, StaticLawSource
from counsel.qa import AnswerOut, PlanOut
from counsel.router import get_law_source, get_llm

A = Authority(id="law:소송촉진 등에 관한 특례법:제25조", title="소송촉진 등에 관한 특례법 제25조(배상명령)",
              text="법원은 피해자의 신청에 의하여 피고인에게 배상을 명할 수 있다.")


class FakeLLM:
    def __init__(self, scope="general", answer=None):
        self.scope, self.answer, self.seen = scope, answer, []

    async def ask(self, system, user, schema, max_tokens=4000):
        self.seen.append(user)
        if schema is PlanOut:
            return PlanOut(scope=self.scope, search_queries=["소송촉진 등에 관한 특례법 제25조", "010-1111-2222"])
        return self.answer or AnswerOut(
            answer="배상명령은 형사재판에서 피해금도 함께 돌려 달라고 하는 제도예요. 형법 제999조도 있어요.",
            citations=[{"id": A.id, "quote": "피고인에게 배상을 명할 수 있다"}, {"id": "law:x:제1조", "quote": "x"}],
            suggestions=["언제 신청해요?", "비용이 드나요?", "셋", "넷"],
        )


def make(llm):
    app = FastAPI()
    app.include_router(qa_router)
    app.dependency_overrides[get_llm] = lambda: llm
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([A])
    return TestClient(app)


def test_general_answer_checked():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "배상명령이 뭐예요? 제 번호 010-3333-4444"}).json()
    assert body["scope"] == "general"
    assert [c["id"] for c in body["citations"]] == [A.id]
    assert "제999조" not in body["answer"] and body["removed_claims"] >= 2
    assert len(body["suggestions"]) == 3
    assert all("4444" not in u for u in llm.seen)


def test_off_topic_skips_second_ai_call():
    llm = FakeLLM(scope="off_topic")
    body = make(llm).post("/ask", json={"question": "오늘 날씨 어때요"}).json()
    assert body["scope"] == "off_topic" and len(llm.seen) == 1


def test_my_case_points_to_counsel():
    body = make(FakeLLM(scope="my_case")).post("/ask", json={"question": "제 사건 이길 수 있어요?"}).json()
    assert "상담 시작하기" in body["answer"]


def test_limits():
    c = make(FakeLLM())
    assert c.post("/ask", json={"question": ""}).status_code == 422
    assert c.post("/ask", json={"question": "a" * 1001}).status_code == 422
