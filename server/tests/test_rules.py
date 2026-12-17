"""유형별 지급정지, 불송치 규칙, 인용 대조 (12/13). 가상 조문·가짜 AI."""
from __future__ import annotations

import pytest

from counsel import citation_check, pipeline, qa_router, rules
from counsel.law_source import Authority, StaticLawSource
from counsel.review import _Issue
from tests.test_counsel import A1, A2, GOOD, FakeLLM
from tests.test_qa import FakeLLM as QaLLM
from tests.test_review import FakeReviewer, client

OBJ = Authority(id="law:형사소송법:제245조의7", title="형사소송법 제245조의7(고소인등의 이의신청)",
                text="① 통지를 받은 고소인등은 해당 사법경찰관의 소속 관서의 장에게 이의를 신청할 수 있다. <개정 2026.8.4> "
                     "③ 제1항의 신청은 통지를 받은 날부터 3개월 이내에 하여야 한다. 다만 정당한 사유가 있으면 연장할 수 있다.")
R25 = Authority(id="law:소송촉진 등에 관한 특례법:제25조", title="소촉법 제25조(배상명령)",
                text="① 법원은 유죄판결을 선고할 경우 피해자의 신청에 의하여 직접적인 물적(物的) 피해, 치료비 손해 및 위자료의 배상을 명할 수 있다. <개정 2012.1.17>")
STOP = "먼저 은행에 연락해 지급정지를 신청해 주세요."
BASE = GOOD.model_copy(update={"reply": STOP + " 대화를 캡처해 두세요.", "todo": ["은행에 지급정지 신청하기", "대화 캡처하기"],
                               "citations": [], "deadlines": []})


def counsel(body, llm=None, arts=(A1, A2), reviewer=None):
    llm = llm or FakeLLM(BASE.model_copy())
    return client(reviewer or FakeReviewer(), llm=llm, arts=arts).post("/counsel", json=body).json()


def typed(ftype, stage="beforeReport", msg="가상 사건"):
    return {"stage": stage, "fraud_type": ftype, "message": msg}


@pytest.mark.parametrize("ftype", ["secondhand", "shopping", "ticket", "game_item"])
def test_goods_fraud_never_told_to_stop_payment(ftype):
    d = counsel(typed(ftype))
    assert "지급정지를 신청" not in d["reply"] and all("지급정지" not in t for t in d["todo"])
    assert rules.TRADE_STOP_NOTE in d["reply"]


@pytest.mark.parametrize("ftype", ["phishing", "account_takeover"])
def test_telecom_fraud_keeps_stop_payment(ftype):
    d = counsel(typed(ftype, msg="검사를 사칭한 전화를 받고 보냈어요 (가상)"))
    assert STOP in d["reply"] and rules.TRADE_STOP_NOTE not in d["reply"]


def test_unclear_type_asks_first():
    llm = FakeLLM(BASE.model_copy())
    real = llm.ask

    async def ask(system, user, schema, max_tokens=4000):
        out = await real(system, user, schema, max_tokens)
        return out.model_copy(update={"fraud_type": "other"}) if schema is pipeline.IntakeOut else out

    llm.ask = ask
    d = counsel({"stage": "beforeReport", "message": "돈을 보냈어요 (가상)"}, llm)
    assert "지급정지를 신청" not in d["reply"] and d["questions"][0] == rules.TYPE_QUESTION


def test_objection_office_and_period_come_from_the_article():
    wrong = BASE.model_copy(update={"reply": "이의신청을 할 수 있어요. 경찰서에 이의신청서를 내시면 됩니다. 30일 안에 이의신청하세요.",
                                    "todo": ["경찰서에 이의신청서 제출하기"]})
    d = counsel({"stage": "police", "event": "notice", "message": "불송치 통지를 받았어요 (가상)"}, FakeLLM(wrong), (OBJ,))
    assert "소속 관서의 장" in d["reply"] and "경찰서에 이의신청서" not in d["reply"] and "30일" not in d["reply"]
    assert "3개월 이내" in d["reply"] and "2026년 10월 2일" in d["reply"]
    assert d["deadlines"] == [{"name": "이의신청", "value": "3개월 이내", "source_id": OBJ.id}]
    assert d["todo"] == ["사법경찰관의 소속 관서의 장에게 이의신청서 내기"]
    assert [c["id"] for c in d["citations"]] == [OBJ.id]


def test_objection_without_article_states_nothing():
    d = counsel({"stage": "police", "event": "notice", "message": "불송치 (가상)"}, arts=(A1,))
    assert "3개월" not in d["reply"] and "확인하지 못해" in d["reply"]


def test_prosecutor_non_indictment_is_not_objection():
    assert not rules.is_objection_case("notice", "police", "검찰 불기소 처분에 항고하고 싶어요")


def test_quote_with_omitted_hanja_and_amendment_mark_matches():
    res = citation_check.check([R25], [{"id": R25.id, "quote": "직접적인 물적 피해, 치료비 손해 및 위자료의 배상을 명할 수 있다"}], [], "", [])
    assert len(res.citations) == 1


def test_source_match_only_when_answer_agrees():
    good = citation_check.match_from_source("배상명령은 유죄판결을 선고할 때 치료비 손해와 위자료 배상을 함께 명하는 제도예요", [R25])
    assert good and citation_check._norm(good[0].quote) in citation_check._norm(R25.text)
    assert citation_check.match_from_source("대화를 캡처해 두세요", [R25]) == []


def test_trade_question_in_chat():
    llm = QaLLM()
    real = llm.ask

    async def ask(system, user, schema, max_tokens=4000):
        out = await real(system, user, schema, max_tokens)
        return out.model_copy(update={"answer": "은행에 지급정지를 신청하세요. 경찰에 신고하세요."}) if hasattr(out, "answer") else out

    llm.ask = ask
    d = client(FakeReviewer(), router=qa_router, llm=llm).post("/ask", json={"question": "중고거래 사기를 당했어요"}).json()
    assert "지급정지를 신청하세요" not in d["answer"] and rules.TRADE_STOP_NOTE in d["answer"]


def test_flagged_sentence_is_marked():
    rv = FakeReviewer([_Issue(n=1, error_type="overclaim", article_id="", fix="고친 문장")])
    art = Authority(id="law:형법:제347조", title="형법 제347조", text="가상 조문")
    d = counsel(typed("phishing", msg="검사 사칭 (가상)"), reviewer=rv, arts=(art,))
    assert "(확인 필요)" in d["reply"] + " ".join(d["todo"]) and d["verification"]["overall"] != "done"
