"""결과별 후속 안내. 가상 조문만 사용, AI 를 부르지 않는다."""
from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from counsel import followup_router
from counsel.followup import OUTCOMES, find_deadlines
from counsel.law_source import Authority, StaticLawSource
from counsel.router import get_law_source

APPEAL = Authority(
    id="law:공소청법:제57조", title="공소청법 제57조(항고)",
    text="① 고소인은 처분 통지를 받은 날부터 30일 이내에 항고할 수 있다. ② 검사는 항고가 이유 있으면 처분을 경정하여야 한다.",
)
OBJ = Authority(id="law:형사소송법:제245조의7", title="형사소송법 제245조의7",
                text="① 고소인은 해당 사법경찰관의 소속 관서의 장에게 이의를 신청할 수 있다.")
AGENCY = Authority(id="law:형사소송법:제259조", title="형사소송법 제259조",
                   text="검사는 청구가 있으면 7일 이내에 그 이유를 서면으로 설명하여야 한다.")


def client(auths, broken=False):
    class Broken:
        async def search(self, q, limit=3):
            raise ConnectionError("down")

    app = FastAPI()
    app.include_router(followup_router)
    app.dependency_overrides[get_law_source] = (lambda: Broken()) if broken else (lambda: StaticLawSource(auths))
    return TestClient(app)


def test_no_indict_shows_lookup_deadline_only():
    body = client([APPEAL, AGENCY]).post("/followup", json={"outcome": "prosecution_no_indict"}).json()
    assert body["label"] == "불기소 처분"
    assert [(d["name"], d["value"]) for d in body["deadlines"]] == [("항고", "30일 이내")]
    # 검사가 지킬 기한(7일)은 피해자 기한으로 나오지 않는다
    assert all("7일" not in d["value"] for d in body["deadlines"])
    assert {c["id"] for c in body["citations"]} == {APPEAL.id, AGENCY.id}
    assert body["lookup_failed"] is False


def test_no_number_no_deadline():
    body = client([OBJ]).post("/followup", json={"outcome": "police_no_referral"}).json()
    assert body["deadlines"] == [] and body["docs"] == ["objection"] and body["next_stage"] == "prosecution"
    assert body["note"]


def test_lookup_failure_reported():
    body = client([], broken=True).post("/followup", json={"outcome": "indicted"}).json()
    assert body["lookup_failed"] is True and body["deadlines"] == []
    assert len(body["todo"]) == 3


def test_every_outcome_has_plain_text_without_numbers():
    import re
    for key, info in OUTCOMES.items():
        assert info.means and 1 <= len(info.todo) <= 3, key
        # 기한 숫자는 코드 글에 쓰지 않는다 (전화번호 132 는 예외)
        for t in [info.means, *info.todo]:
            assert not re.search(r"\d+\s*(일|개월)", t), (key, t)


def test_find_deadlines_skips_agency():
    assert find_deadlines(AGENCY, "x") == []
    assert find_deadlines(APPEAL, "항고")[0][0] == "30일 이내"


def test_bad_outcome_rejected():
    assert client([]).post("/followup", json={"outcome": "nope"}).status_code == 422


def test_find_deadlines_only_the_action_sentence():
    """12/3 폰 테스트: 불송치 이의신청 기한이 3개월과 근거 없는 6개월 두 개로 나옴 → 이의신청 문장 하나만"""
    a = Authority(id="law:형사소송법:제245조의7", title="형사소송법 제245조의7",
                  text="① 고소인등은 이의를 신청할 수 있다.\n② 사법경찰관은 6개월 이내에 송부하여야 한다.\n"
                       "③ 제1항의 이의신청은 통지를 받은 날부터 3개월 이내에 하여야 한다.\n④ 그 밖의 서류는 6개월간 보관한다.")
    assert find_deadlines(a, "이의신청") == [("3개월 이내", "③ 제1항의 이의신청은 통지를 받은 날부터 3개월 이내에 하여야 한다.")]
