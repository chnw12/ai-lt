"""일반 법률 질문. 가짜 AI·가상 조문만 사용."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import qa_router
from counsel.law_source import Authority, StaticLawSource
from counsel.qa import AnswerOut, PlanOut
from counsel.router import get_law_source, get_llm, get_reviewer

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
    assert "새로운 사건 상담하기" in body["answer"]


def test_limits():
    c = make(FakeLLM())
    assert c.post("/ask", json={"question": ""}).status_code == 422
    assert c.post("/ask", json={"question": "a" * 1001}).status_code == 422


def test_topic_queries_and_alias_find_refund_law():
    """AI 가 조문을 못 고르거나 줄임말을 써도 보이스피싱 환급법 조문을 조회한다"""
    from counsel.law_source import parse_ref
    from counsel.qa import topic_queries

    law = "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"
    assert parse_ref("통신사기피해환급법 제3조") == (law, 3, None)
    assert parse_ref("전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법 제3조") == (law, 3, None)  # 옛 이름도 현행 이름으로
    assert parse_ref("소촉법 제25조") == ("소송촉진 등에 관한 특례법", 25, None)
    qs = topic_queries("보이스피싱 피해금 환급은 며칠 안에 신청해야 하나요")
    assert f"{law} 제3조" in qs

    refund = Authority(id=f"law:{law}:제3조", title=f"{law} 제3조(피해구제의 신청)", text="피해자는 피해구제를 신청할 수 있다.")

    class NoQueryLLM(FakeLLM):
        async def ask(self, system, user, schema, max_tokens=4000):
            self.seen.append(user)
            if schema is PlanOut:
                return PlanOut(scope="general", search_queries=[])
            return AnswerOut(answer="피해구제를 신청할 수 있어요.", citations=[{"id": refund.id, "quote": "피해구제를 신청할 수 있다"}],
                             suggestions=[])

    app = FastAPI()
    app.include_router(qa_router)
    app.dependency_overrides[get_llm] = lambda: NoQueryLLM()
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([refund])
    body = TestClient(app).post("/ask", json={"question": "보이스피싱 피해금 환급은 며칠 안에 신청해요?"}).json()
    assert [c["id"] for c in body["citations"]] == [refund.id]


def test_topic_search_when_numbers_fail():
    """번호로 못 찾아도(번호 개정·AI 오류) 그 법에서 주제로 조문을 찾는다 (12/3 폰 재테스트: 환급·경찰 신고 질문)"""
    law = "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"
    refund = Authority(id=f"law:{law}:제99조", title=f"{law} 제99조(피해금 환급)", text="피해금 환급을 신청할 수 있다.")
    police = Authority(id="law:형사소송법:제237조", title="형사소송법 제237조(고소의 방식)", text="고소는 검사 또는 사법경찰관에게 하여야 한다.")

    class L(FakeLLM):
        async def ask(self, system, user, schema, max_tokens=4000):
            if schema is PlanOut:
                return PlanOut(scope="general", search_queries=["엉터리법 제1조"])
            return AnswerOut(answer="신청할 수 있어요.", citations=[], suggestions=[])

    for q, art in [("보이스피싱 피해금 환급은요?", refund), ("경찰 신고는 어떻게 하나요?", police)]:
        app = FastAPI()
        app.include_router(qa_router)
        app.dependency_overrides[get_llm] = lambda: L()
        app.dependency_overrides[get_law_source] = lambda a=art: StaticLawSource([a])
        seen = []
        class R:
            name = "r"
            async def review(self, question, sentences, auths):
                seen.append([a.id for a in auths])
                from counsel.review import _ReviewOut
                return _ReviewOut(issues=[])
        app.dependency_overrides[get_reviewer] = lambda: R()
        body = TestClient(app).post("/ask", json={"question": q}).json()
        assert body["review"]["status"] == "passed" and seen == [[art.id]]


def test_stage_is_passed_to_answer():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "배상명령이 뭐예요?", "stage": "trial"}).json()
    assert body["scope"] == "general"
    assert any("재판 중이다" in u for u in llm.seen)


def test_unknown_stage_rejected():
    r = make(FakeLLM()).post("/ask", json={"question": "배상명령이 뭐예요?", "stage": "nope"})
    assert r.status_code == 422


# ---- 진행 상황 반영 (12/17): 신고 vs 고소, 단계 전환 ----
import pytest
from counsel import progress


@pytest.mark.parametrize("text,want", [
    ("경찰서에 고소장 냈어요", progress.COMPLAINT), ("어제 고소했는데 어떻게 돼요", progress.COMPLAINT),
    ("고소장 접수했어요", progress.COMPLAINT), ("고소장 접수됐어", progress.COMPLAINT),
    ("신고만 했어요", progress.REPORT_ONLY), ("고소는 아직 안 했어요", progress.REPORT_ONLY),
    ("경찰가서 신고했어", progress.AMBIGUOUS), ("112에 신고했어요", progress.AMBIGUOUS),
    ("고소장은 어떻게 써요", None), ("고소하려고요", None), ("신고는 어디서 해요", None), ("사기 당했어요", None),
])
def test_filing_status(text, want):
    assert progress.filing_status([text]) == want


def test_filing_status_later_wins():
    assert progress.filing_status(["경찰가서 신고했어", "고소장 접수했어요"]) == progress.COMPLAINT
    assert progress.filing_status(["경찰가서 신고했어", "신고만 했어요"]) == progress.REPORT_ONLY


def test_short_report_asks_back_without_ai():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "경찰가서 신고했어", "stage": "beforeReport"}).json()
    assert "고소장을 접수하셨나요" in body["answer"] and llm.seen == []
    assert "고소장은 어떻게 쓰나요?" not in body["suggestions"]


def test_complaint_moves_stage():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "경찰서에 고소장 냈어요", "stage": "beforeReport"}).json()
    assert body["suggested_stage"] == "police"
    assert any("사건번호" in s for s in body["suggestions"])
    assert "이미 한 신고는 다시 하라고 하지 않는다" in llm.seen[-1] and "고소장을 접수했다" in llm.seen[-1]


def test_report_only_keeps_stage_and_explains():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "신고만 했어요. 이제 어떻게 해요?", "stage": "beforeReport"}).json()
    assert body["suggested_stage"] is None and "신고와 고소는 다르다" in llm.seen[-1]


def test_no_stage_change_when_already_police():
    body = make(FakeLLM()).post("/ask", json={"question": "고소장 냈어요", "stage": "police"}).json()
    assert body["suggested_stage"] is None


def test_law_count_matches_citations():
    body = make(FakeLLM()).post("/ask", json={"question": "배상명령이 뭐예요?"}).json()
    assert body["verification"]["law_count"] <= len(body["citations"])


@pytest.mark.parametrize("text,want", [
    ("경찰에신고햇오", progress.AMBIGUOUS), ("경찰에신고했오", progress.AMBIGUOUS), ("경찰서가서신고함", progress.AMBIGUOUS),
    ("경찰가서 신고햇어", progress.AMBIGUOUS), ("경찰서 갔다왔어", progress.AMBIGUOUS), ("112신고했음", progress.AMBIGUOUS),
    ("고소장냈어", progress.COMPLAINT), ("고소장 접수햇어요", progress.COMPLAINT), ("고소했습니다", progress.COMPLAINT),
    ("고소장제출했음", progress.COMPLAINT), ("경찰서에고소장냇어요", progress.COMPLAINT),
    ("신고만햇어", progress.REPORT_ONLY), ("고소는안했어", progress.REPORT_ONLY), ("고소장은 아직요", progress.REPORT_ONLY),
    ("고소장어떻게써", None), ("신고어디서해", None), ("고소할거야", None),
])
def test_filing_status_typos_and_spacing(text, want):
    assert progress.filing_status([text]) == want


def test_typo_short_report_asks_back():
    body = make(FakeLLM()).post("/ask", json={"question": "경찰에신고햇오", "stage": "beforeReport"}).json()
    assert "고소장을 접수하셨나요" in body["answer"]


# ---- 모든 단계 전환 ----
@pytest.mark.parametrize("text,cur,stage", [
    ("검찰로넘어갔다고 연락이 왔어", "beforeReport", "prosecution"),
    ("검찰로 송치됐대요", "police", "prosecution"),
    ("사건이 검찰에 넘어갔어", None, "prosecution"),
    ("검사가 기소했어요", "prosecution", "trial"),
    ("재판에 넘겨졌대", "police", "trial"),
    ("재판이 시작됐어요", "prosecution", "trial"),
    ("불기소처분 받았어요", "prosecution", None),
    ("불기소 통지가 왔어", "police", "prosecution"),
    ("판결이 났어요", "trial", "afterVerdict"),
    ("징역 받았어요", "trial", "afterVerdict"),
    ("유죄판결 나왔어", "trial", "afterVerdict"),
])
def test_stage_events(text, cur, stage):
    d = progress.detect([text], cur)
    assert (d.stage if d else None) == stage


@pytest.mark.parametrize("text", [
    "검찰로 넘어갈까 봐 걱정이에요", "송치되면 어떻게 돼요", "검찰로 넘어갔나요?", "재판은 언제 시작해요",
    "아직 검찰에 안 넘어갔어요", "불송치가 뭐예요", "기소되면 어떻게 되나요", "검찰이라며 전화가 왔어요",
    "판결이 나면 어떻게 해요", "아직 판결 안 났어요",
])
def test_stage_events_not_triggered(text):
    d = progress.detect([text], "beforeReport")
    assert d is None or d.stage is None


def test_nonreferral_needs_actual_notice():
    assert progress.detect(["불송치 결정 통지를 받았어요"], "beforeReport").stage == "police"
    d = progress.detect(["불송치 결정이 나올까 봐 걱정돼요"], "beforeReport")
    assert d is None or d.stage is None


def test_no_backward_move():
    assert progress.detect(["경찰서에 고소장 냈어요"], "trial") is None
    assert progress.detect(["검찰로 넘어갔어"], "trial") is None


def test_skipped_stage_assumes_filed():
    d = progress.detect(["검찰로넘어갔다고 연락이 왔어"], "beforeReport")
    assert "이미 지난 것으로 본다" in d.note


def test_ask_prosecution_switches_answer_and_suggestions():
    llm = FakeLLM()
    body = make(llm).post("/ask", json={"question": "검찰로넘어갔다고 연락이 왔어", "stage": "beforeReport"}).json()
    assert body["suggested_stage"] == "prosecution"
    assert "고소장은 어떻게 쓰나요?" not in body["suggestions"] and any("검찰" in s for s in body["suggestions"])
    assert "검찰 단계다" in llm.seen[-1] and "송치" in llm.seen[-1]


def test_ask_hypothetical_keeps_stage():
    body = make(FakeLLM()).post("/ask", json={"question": "검찰로 넘어갈까 봐 걱정돼요", "stage": "police"}).json()
    assert body["suggested_stage"] is None
