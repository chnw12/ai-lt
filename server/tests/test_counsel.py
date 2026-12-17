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
                             search_queries=["형사소송법 제999조", "010-1234-5678"], missing_info=[],
                             fraud_type="secondhand", sub_label="", sub_tips=[])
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
    deadlines=[{"name": "이의신청 기한", "value": "10일 이내", "source_id": A1.id,
                "sentence": "고소인은 통지를 받은 날부터 10일 이내에 이의를 신청할 수 있다."}],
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
        deadlines=[{"name": "기한", "value": "30일 이내", "source_id": A1.id, "sentence": "30일 이내"},
                   {"name": "기한", "value": "7일", "source_id": "law:없는법:제1조", "sentence": "7일"},
                   {"name": "기한", "value": "10일 이내", "source_id": A1.id, "sentence": ""}],
        questions=[],
    )
    client, _ = make_client(bad)
    body = client.post("/counsel", json={"stage": "trial", "message": "재판 중이에요"}).json()
    assert body["citations"] == [] and body["deadlines"] == []
    assert "제999조" not in body["reply"] and "관련 법령에 따라" in body["reply"]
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


A3 = Authority(
    id="law:형사소송법:제245조의6",
    title="형사소송법 제245조의6(고소인등에 대한 송부통지)",
    text="사법경찰관은 송부한 날부터 7일 이내에 서면으로 고소인등에게 그 이유를 통지하여야 한다.",
)


def test_agency_deadline_is_not_shown_as_user_deadline():
    res = check([A3, A1], [], [
        {"name": "송부통지 기한", "value": "7일 이내", "source_id": A3.id,
         "sentence": "사법경찰관은 송부한 날부터 7일 이내에 서면으로 고소인등에게 그 이유를 통지하여야 한다."},
        {"name": "이의신청 기한", "value": "10일 이내", "source_id": A1.id,
         "sentence": "고소인은 통지를 받은 날부터 10일 이내에 이의를 신청할 수 있다."},
    ], "", [])
    assert [d.value for d in res.deadlines] == ["10일 이내"]
    assert res.removed == 1


def test_unknown_article_particle_is_fixed():
    res = check([], [], [], "형법 제999조는 없어요. 민법 제1조를 보세요.", [])
    assert res.reply == "관련 법령은 없어요. 관련 법령을 보세요."


def test_not_found_articles_are_listed():
    client, _ = make_client(GOOD)
    body = client.post("/counsel", json={"stage": "police", "message": "질문"}).json()
    step = next(s for s in body["how_made"] if s["name"] == "법령·판례 조회")
    assert "못 찾음: 형사소송법 제245조의6" in step["did"]


def test_busy_ai_returns_503(monkeypatch):
    from counsel.llm import LLMBusy

    class Busy:
        async def ask(self, *a, **k):
            raise LLMBusy("429")

    app = FastAPI()
    app.include_router(counsel_router)
    app.dependency_overrides[get_llm] = lambda: Busy()
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([])
    r = TestClient(app).post("/counsel", json={"stage": "police", "message": "질문"})
    assert r.status_code == 503 and "다시 시도" in r.json()["detail"]


A4 = Authority(
    id="law:공소청법:제57조",
    title="공소청법 제57조(항고 및 재항고)",
    text="① 검사의 불기소처분에 불복하는 고소인이나 고발인은 「형사소송법」 제258조제1항에 따른 통지를 받은 날부터 30일 이내에 그 검사가 속한 지방공소청 또는 지청을 거쳐 서면으로 항고할 수 있다.",
)


def test_gongsocheong_appeal_deadline_is_kept():
    """'검사의 불기소처분에 불복하는 고소인은 …30일 이내' 는 고소인이 할 일이라 남아야 한다."""
    res = check([A4], [], [
        {"name": "항고 기한", "value": "30일 이내", "source_id": A4.id,
         "sentence": "검사의 불기소처분에 불복하는 고소인이나 고발인은 「형사소송법」 제258조제1항에 따른 통지를 받은 날부터 30일 이내에"},
    ], "", [])
    assert [d.value for d in res.deadlines] == ["30일 이내"]


def test_repealed_article_from_ai_is_renamed():
    """AI 가 폐지된 '검찰청법 제10조' 를 골라도 공소청법 제57조로 바꿔 조회한다."""
    class OldLawLLM(FakeLLM):
        async def ask(self, system, user, schema, max_tokens=4000):
            if schema is IntakeOut:
                return IntakeOut(summary="불기소 통지", event_type="불기소 통지 받음",
                                 search_queries=["검찰청법 제10조"], missing_info=[], fraud_type="other", sub_label="", sub_tips=[])
            return self.draft

    app = FastAPI()
    app.include_router(counsel_router)
    app.dependency_overrides[get_llm] = lambda: OldLawLLM(GOOD)
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([A4])
    body = TestClient(app).post("/counsel", json={"stage": "prosecution", "message": "질문"}).json()
    step = next(s for s in body["how_made"] if s["name"] == "법령·판례 조회")
    assert "검찰청법" not in step["did"]


def test_fraud_type_adds_tips_and_queries():
    client, llm = make_client(GOOD)
    body = client.post("/counsel", json={
        "stage": "beforeReport", "message": "검찰이라며 돈을 보내라 했어요", "fraud_type": "phishing",
    }).json()
    assert body["fraud_type"] == "phishing" and body["fraud_label"].startswith("보이스피싱")
    assert any("지급정지" in t for t in body["type_tips"])
    assert "보이스피싱" in llm.seen[1]


def test_fraud_type_normalize_and_late_stage():
    from counsel.fraud_types import normalize
    assert normalize(None) == "other" and normalize("모름") == "other"
    assert normalize("중고거래") == "secondhand" and normalize("INVEST") == "invest"
    from counsel.fraud_types import TYPE_TIPS
    assert any("더치트" in t for t in TYPE_TIPS["secondhand"])
    client, _ = make_client(GOOD)
    body = client.post("/counsel", json={"stage": "trial", "message": "재판 중"}).json()
    # 재판 단계에서는 유형별 "먼저 챙길 것"을 보여주지 않는다
    assert body["fraud_type"] == "secondhand" and body["type_tips"] == []


def test_fraud_type_help_list():
    client, _ = make_client(GOOD)
    body = client.post("/counsel", json={"stage": "police", "message": "전세 보증금", "fraud_type": "jeonse"}).json()
    assert body["fraud_type"] == "jeonse" and not body["tips_by_ai"]
    assert any(h["name"].startswith("대한법률구조공단") for h in body["type_help"])


def test_all_types_have_tips_and_safe_text():
    import re
    from counsel.fraud_types import TYPES, normalize
    assert len(TYPES) == 16  # 15개 + 기타
    for k, t in TYPES.items():
        assert normalize(k) == k
        if k == "other":
            continue
        assert 2 <= len(t.tips) <= (6 if k == "smishing" else 4) and t.help, k
        for tip in t.tips:  # 기한 숫자는 코드 글에 쓰지 않는다
            assert not re.search(r"\d+\s*(일|개월)\s*이내", tip), (k, tip)
    assert normalize("몸캠 협박") == "sextortion" and normalize("택배 문자 링크") == "smishing"


def test_other_type_uses_ai_tips_with_label_and_checks():
    class OtherLLM(FakeLLM):
        async def ask(self, system, user, schema, max_tokens=4000):
            self.seen.append(user)
            if schema is IntakeOut:
                return IntakeOut(summary="명의도용", event_type="명의도용 대출", search_queries=[], missing_info=[],
                                 fraud_type="other", sub_label="명의도용 대출",
                                 sub_tips=["대출 받은 금융회사에 명의도용 신고하기", "형법 제999조로 무조건 처벌돼요",
                                           "30일 이내에 이의 제기하기"])
            return self.draft

    app = FastAPI()
    app.include_router(counsel_router)
    app.dependency_overrides[get_llm] = lambda: OtherLLM(GOOD)
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([A1, A2])
    body = TestClient(app).post("/counsel", json={"stage": "beforeReport", "message": "내 이름으로 대출이"}).json()
    assert body["fraud_type"] == "other" and body["fraud_label"] == "명의도용 대출"
    assert body["tips_by_ai"] is True
    tips = " ".join(body["type_tips"])
    assert "금융회사에 명의도용 신고" in tips
    assert "제999조" not in tips and "무조건" not in tips and "30일" not in tips
