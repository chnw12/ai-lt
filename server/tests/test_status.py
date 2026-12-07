"""사건 조회 화면 읽기. 가짜 AI·가상 조문만 사용."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import status_router
from counsel.law_source import Authority, StaticLawSource
from counsel.router import get_law_source, get_llm
from counsel.status import StatusPick, find_dates, rule_outcomes

APPEAL = Authority(id="law:공소청법:제57조", title="공소청법 제57조(항고)",
                   text="① 고소인은 처분 통지를 받은 날부터 30일 이내에 항고할 수 있다.")


class FakeLLM:
    def __init__(self, pick=None, boom=False):
        self.pick, self.calls, self.seen = pick, 0, []
        self.boom = boom

    async def ask(self, system, user, schema, max_tokens=4000):
        self.calls += 1
        self.seen.append(user)
        return self.pick


def make(llm):
    app = FastAPI()
    app.include_router(status_router)
    app.dependency_overrides[get_llm] = lambda: llm
    app.dependency_overrides[get_law_source] = lambda: StaticLawSource([APPEAL])
    return TestClient(app)


def test_rule_finds_without_ai_and_masks():
    llm = FakeLLM()
    text = "사건번호 2026형제12345 서울강남경찰서\n처분결과: 불기소(혐의없음)\n처분일 2026.12.01 고소인 연락처 010-1234-5678"
    body = make(llm).post("/status", json={"text": text}).json()
    assert llm.calls == 0 and body["method"] == "rule" and body["outcome"] == "prosecution_no_indict"
    assert body["agency"] == "서울강남경찰서" and body["redacted_count"] >= 2
    assert body["dates"][0]["text"] == "2026.12.01" and "처분" in body["dates"][0]["context"]
    assert [(d["name"], d["value"]) for d in body["followup"]["deadlines"]] == [("항고", "30일 이내")]


def test_no_referral_not_confused_with_referral():
    assert [k for k, _ in rule_outcomes("결과: 불송치(혐의없음)")] == ["police_no_referral"]
    assert [k for k, _ in rule_outcomes("기소유예 처분")] == ["prosecution_no_indict"]
    assert [k for k, _ in rule_outcomes("검찰 송치")] == ["police_referred"]


def test_ambiguous_uses_ai_once_and_checks_quote():
    text = "수사결과 송치 후 검찰에서 공판기일 지정"
    llm = FakeLLM(StatusPick(outcome="indicted", quote="공판기일 지정"))
    body = make(llm).post("/status", json={"text": text}).json()
    assert llm.calls == 1 and body["method"] == "ai" and body["outcome"] == "indicted"


def test_ai_made_up_quote_is_dropped():
    llm = FakeLLM(StatusPick(outcome="verdict", quote="입력에 없는 말"))
    body = make(llm).post("/status", json={"text": "접수되었습니다"}).json()
    assert body["recognized"] is False and body["followup"] is None and body["method"] == "none"


def test_unknown_not_guessed():
    llm = FakeLLM(StatusPick(outcome="unknown", quote=""))
    body = make(llm).post("/status", json={"text": "처리 중입니다"}).json()
    assert body["recognized"] is False


def test_ai_input_is_masked():
    llm = FakeLLM(StatusPick(outcome="unknown", quote=""))
    make(llm).post("/status", json={"text": "홍길동 010-1111-2222 확인중"})
    assert all("2222" not in u for u in llm.seen)


def test_dates():
    assert [d.text for d in find_dates("접수 2026-11-02, 처분 2026년 12월 1일")] == ["2026-11-02", "2026년 12월 1일"]
