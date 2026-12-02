"""가상 사건 데이터만 사용. 실제 AI·법령 서버를 부르지 않는다."""
from __future__ import annotations

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import counsel_router
from counsel.citation_check import check
from counsel.law_source import Authority, StaticLawSource
from counsel.pipeline import DraftOut, IntakeOut
from counsel.redact import MASK, redact
from counsel.router import get_law_source, get_llm

# 가상 조문 (번호만 실제 형식, 글은 테스트용으로 지어낸 것)
A1 = Authority(
    id="law:형사소송법:제245조의7",
    title="형사소송법 제245조의7(고소인 등의 이의신청)",
    text="고소인은 통지를 받은 날부터 10일 이내에 이의를 신청할 수 있다.",
    url="https://example.test/1",
)
A2 = Authority(id="law:소송촉진 등에 관한 특례법:제25조", title="소송촉진 등에 관한 특례법 제25조(배상명령)",
               text="피해자는 배상명령을 신청할 수 있다.")


class FakeLLM:
    def __init__(self, draft: DraftOut):
        self.draft = draft
        self.seen: list[str] = []

    async def ask(self, system, user, schema, max_tokens=4000):
        self.seen.append(user)
        if schema is IntakeOut:
            return IntakeOut(summary="중고거래 후 연락 두절", event_type="불송치 통지 받음",
                             search_queries=["형사소송법 제999조", "010-1234-5678"], missing_info=[])
        return self.draft


def make_client(draft: DraftOut) -> tuple[TestClient, FakeLLM]:
    app = FastAPI()
    app.include_router(counsel_router)
    llm = FakeLLM(draft)
    app.dependency_overrides[get_llm] = lambda: llm
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([A1, A2])
    return TestClient(app), llm


GOOD = DraftOut(
    reply="통지서를 받으셨군요. 형사소송법 제245조의7에 따라 이의신청을 할 수 있어요.",
    todo=["통지서의 불송치 이유 확인하기", "이의신청서를 낼 곳 확인하기", "추가 증거 정리하기", "넷째 할 일"],
    citations=[{"id": A1.id, "quote": "10일 이내에 이의를 신청할 수 있다"}],
    deadlines=[{"name": "이의신청 기한", "value": "10일 이내", "source_id": A1.id}],
    questions=["통지서를 받은 날짜가 언제예요?"],
)


@pytest.mark.parametrize(
    "raw",
    ["연락처 010-1234-5678", "계좌 110-123-456789", "주민번호 900101-1234567",
     "메일 a.b@test.com", "사건번호 2026고단1234", "이름: 홍길동"],
)
def test_redact_hides_personal_info(raw):
    out, n = redact(raw)
    assert MASK in out and n >= 1


def test_redact_keeps_money_and_dates():
    out, n = redact("11/02에 35만원, 350000원 보냈어요")
    assert n == 0 and out == "11/02에 35만원, 350000원 보냈어요"


def test_counsel_happy_path():
    client, llm = make_client(GOOD)
    r = client.post("/counsel", json={
        "stage": "police", "event": "notice",
        "message": "불송치 통지서 받았어요. 제 번호는 010-9999-8888",
        "evidence": [{"label": "입금 확인증", "have": False}],
    })
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["stage_label"] == "경찰 수사 중 · 통지서 받음"
    assert body["doc_hint"] == "이의신청서"
    assert len(body["todo"]) == 3
    assert body["deadlines"][0]["value"] == "10일 이내"
    assert body["citations"][0]["id"] == A1.id
    assert "제245조의7" in body["reply"]
    assert [s["name"] for s in body["how_made"]] == ["접수 정리", "증거·타임라인", "법령·판례 조회", "대응안 작성", "인용 확인"]
    assert "교차검토" not in r.text
    # 전화번호는 AI 로 넘어가지 않았다
    assert all("9999" not in u for u in llm.seen)
    # AI 가 만든 검색어 속 번호는 조회에 쓰이지 않았다
    assert "빠진 증거" in llm.seen[1] and "입금 확인증" in llm.seen[1]


def test_made_up_citation_and_deadline_are_removed():
    bad = DraftOut(
        reply="형사소송법 제999조에 따라 무조건 돌려받을 수 있어요.",
        todo=["할 일"],
        citations=[{"id": "law:없는법:제1조", "quote": "아무 말"},
                   {"id": A2.id, "quote": "조문에 없는 문장"}],
        deadlines=[{"name": "기한", "value": "30일 이내", "source_id": A1.id},
                   {"name": "기한", "value": "7일", "source_id": "law:없는법:제1조"}],
        questions=[],
    )
    client, _ = make_client(bad)
    body = client.post("/counsel", json={"stage": "trial", "message": "재판 중이에요"}).json()
    assert body["citations"] == [] and body["deadlines"] == []
    assert "제999조" not in body["reply"] and "관련 법령" in body["reply"]
    assert "무조건" not in body["reply"]
    assert body["removed_claims"] >= 5


def test_citation_check_quote_ignores_spaces():
    res = check([A1], [{"id": A1.id, "quote": "10일  이내에 이의를"}], [], "", [])
    assert len(res.citations) == 1


def test_lookup_failure_is_reported_not_hidden():
    class Broken:
        async def search(self, q, limit=3):
            raise ConnectionError("down")

    app = FastAPI()
    app.include_router(counsel_router)
    app.dependency_overrides[get_llm] = lambda: FakeLLM(GOOD)
    app.dependency_overrides[get_law_source] = lambda: Broken()
    body = TestClient(app).post("/counsel", json={"stage": "police", "message": "질문"}).json()
    step = next(s for s in body["how_made"] if s["name"] == "법령·판례 조회")
    assert step["status"] == "failed"
    assert body["citations"] == [] and body["deadlines"] == []


def test_input_limits():
    client, _ = make_client(GOOD)
    assert client.post("/counsel", json={"stage": "police", "message": ""}).status_code == 422
    assert client.post("/counsel", json={"stage": "nowhere", "message": "a"}).status_code == 422


@pytest.mark.parametrize(
    "raw",
    ["2026년 11월 2일에 보냈어요", "2026-11-02 입금", "11/02에 35만원", "350000원"],
)
def test_redact_does_not_hide_dates_or_money(raw):
    assert redact(raw) == (raw, 0)


def test_redact_number_followed_by_korean():
    assert redact("010-1234-5678로 연락")[0] == f"{MASK}로 연락"
    assert redact("2026형제12345호")[0] == f"{MASK}호"
