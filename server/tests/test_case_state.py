"""12/16 운영 통합 테스트에서 나온 오류 3건의 회귀 테스트. 예시 문장 하나가 아니라 같은 부류의 표현들을 함께 본다. 가상 사건·가짜 AI."""
from __future__ import annotations

import pytest

from counsel import case_state as cs, consistency
from counsel.law_source import Authority
from counsel.pipeline import DraftOut
from counsel.schemas import Deadline, Verification
from tests.test_counsel import FakeLLM
from tests.test_review import FakeReviewer, client
from tests.test_rules import OBJ, R25

# ---------------------------------------------------------------- 1. 불송치 통지 여부

NOTICE_CASES = [
    ("불송치 통지도 받은 적 없어요", "not_received"),
    ("아직 불송치 통지를 못 받았어요", "not_received"),
    ("불송치 결정이 나온 건 아니에요", "not_received"),
    ("불송치될까 봐 걱정돼요", "not_received"),
    ("불송치되면 어떻게 하나요?", "not_received"),
    ("불송치 통지를 받을 예정이에요", "not_received"),
    ("불송치 결정 통지서를 어제 받았어요", "received"),
    ("처음에는 불송치 통지를 못 받았는데 오늘 받았어요", "received"),
    ("처음에는 못 받았는데 오늘 받았어요", "unknown"),  # 무엇을 받았는지 없음 → 먼저 묻는다
    ("다른 사건에서는 불송치 통지를 받았어요", "unknown"),
    # 같은 부류의 다른 표현
    ("경찰에서 불송치 통보는 안 왔어요", "not_received"),
    ("불송치 통지서는 받지 않았습니다", "not_received"),
    ("만약 불송치 결정이 나오면 뭘 해야 해요?", "not_received"),
    ("곧 불송치 통지가 올 것 같대요", "not_received"),
    ("불송치 통지를 받은 건지 모르겠어요", "unknown"),
    ("지난번 사건은 불송치 통지를 받았었어요", "unknown"),
    ("경찰서에서 불송치 결정문이 왔어요", "received"),
    ("지난주에 불송치됐어요", "received"),
    ("사기를 당해 고소했고 수사 중이에요", "not_received"),
]


@pytest.mark.parametrize("text,expected", NOTICE_CASES)
def test_notice_status(text, expected):
    assert cs.notice_status([text]) == expected


def test_context_from_earlier_turn():
    assert cs.notice_status(["불송치 통지를 기다리고 있었어요", "처음에는 못 받았는데 오늘 받았어요"]) == "received"
    assert cs.notice_status(["불송치 통지를 받았어요", "아직 이의신청서는 안 썼어요"]) == "received"


def test_button_and_ai_only_make_it_more_careful():
    assert cs.notice_status(["어떻게 하나요"], event="notice") == "received"
    assert cs.notice_status(["송치 결정 통지서예요"], event="notice") != "received"
    assert cs.notice_status(["불송치 통지를 받았어요"], ai="not_received") == "unknown"
    assert cs.notice_status(["불송치 통지를 못 받았어요"], ai="received") == "not_received"


def counsel(body, draft, arts, reviewer=None):
    return client(reviewer or FakeReviewer(), llm=FakeLLM(draft), arts=arts).post("/counsel", json=body).json()


OBJ_DRAFT = DraftOut(
    reply="담당 수사관에게 확인해 보세요. 이의신청은 통지를 받은 날부터 3개월 이내에 하세요.",
    todo=["3개월 이내에 이의신청하기", "증거 정리하기"], questions=[],
    citations=[{"id": OBJ.id, "quote": "통지를 받은 날부터 3개월 이내에 하여야 한다"}],
    deadlines=[{"name": "이의신청", "value": "3개월 이내", "source_id": OBJ.id,
                "sentence": "제1항의 신청은 통지를 받은 날부터 3개월 이내에 하여야 한다."}])


@pytest.mark.parametrize("text,expected", NOTICE_CASES)
def test_deadline_only_when_received(text, expected):
    d = counsel({"stage": "police", "fraud_type": "phishing", "message": text}, OBJ_DRAFT.model_copy(deep=True), (OBJ,))
    assert d["notice_status"] == expected
    if expected == "received":
        assert [x["value"] for x in d["deadlines"]] == ["3개월 이내"] and d["doc"]["kinds"] == ["objection"]
    else:
        assert d["deadlines"] == [] and "objection" not in d["doc"]["kinds"]
        assert not any(consistency.states_deadline_for_objection(t) for t in d["todo"])
        assert "3개월 이내에 하세요" not in d["reply"]


@pytest.mark.parametrize("text", ["처음에는 못 받았는데 오늘 받았어요", "다른 사건에서는 불송치 통지를 받았어요"])
def test_unknown_asks_first(text):
    d = counsel({"stage": "police", "message": text}, OBJ_DRAFT.model_copy(deep=True), (OBJ,))
    assert d["questions"][0] == cs.NOTICE_QUESTION


# ---------------------------------------------------------------- 2. 배상명령

CIVIL_CASES = [
    ("사기 사건 형사재판이 진행 중이에요", "none", False),
    ("친구에게 빌려준 돈으로 민사 손해배상 소송만 진행 중이에요", "unclear", True),
    ("형사재판 중이고 같은 피해에 대해 민사 손해배상 소송도 진행 중이에요", "same_pending", True),
    ("형사재판 중이에요. 사기당한 돈 돌려 달라고 민사소송을 걸어 둔 상태예요", "same_pending", True),
    ("상대는 기소됐고, 저는 그 돈으로 지급명령을 신청했어요", "same_pending", True),
    ("상대가 기소돼서 재판 중이에요. 저는 그 돈으로 지급명령을 신청해 둔 상태예요", "same_pending", True),
    ("형사재판 중이에요. 같은 돈으로 소액심판 접수해 놨어요", "same_pending", True),
    ("형사재판 중이에요. 피해금 반환 소송을 넣어 뒀어요", "same_pending", True),
    ("형사재판 중이에요. 그 돈 때문에 손해배상 청구해 놓은 게 있어요", "same_pending", True),
    ("형사재판 중이에요. 그 돈으로 지급명령을 신청해야 하나요?", "not_filed", False),
    ("형사재판 중이에요. 다른 사건으로 민사소송을 하고 있어요", "other_pending", False),
    ("형사재판 중이에요. 이혼 민사소송이 진행 중이에요", "other_pending", False),
    ("형사재판 중이고 민사소송은 준비 중이에요", "not_filed", False),
    ("형사재판 중이에요. 민사소송은 아직 안 했어요", "not_filed", False),
    ("형사재판 중이에요. 민사로 소송할까 고민이에요", "not_filed", False),
    ("형사재판 중이에요. 민사소송이 들어갔는지 모르겠어요", "unclear", True),
    ("형사재판 중이에요. 민사소송도 하고 있어요", "unclear", True),
]


@pytest.mark.parametrize("text,expected,blocked", CIVIL_CASES)
def test_civil_status(text, expected, blocked):
    assert cs.civil_status([text]) == expected
    assert (cs.restitution_block(expected) is not None) == blocked


def test_word_civil_alone_does_not_block():
    assert cs.civil_status(["민사와 형사는 뭐가 달라요?"]) == "none"


def test_ai_can_only_add_caution():
    assert cs.civil_status(["형사재판 중이에요"], ai="same_pending") == "unclear"
    assert cs.civil_status(["같은 피해로 민사소송 진행 중이에요"], ai="none") == "same_pending"


REST_DRAFT = DraftOut(
    reply="배상명령 신청서를 써서 법원에 내는 방법을 추천해요. 앱에서 배상명령 신청서 초안을 만들 수 있어요. 재판 날짜를 확인해 두세요.",
    todo=["배상명령 신청서 초안 작성하기", "법원에 배상명령 신청하기", "피해자 진술 준비하기"], questions=[],
    citations=[{"id": R25.id, "quote": "치료비 손해 및 위자료의 배상을 명할 수 있다"}],
    deadlines=[{"name": "배상명령 신청", "value": "2012.1.17", "source_id": R25.id, "sentence": "없음"}])


@pytest.mark.parametrize("text,expected,blocked", CIVIL_CASES)
def test_every_output_area_agrees(text, expected, blocked):
    d = counsel({"stage": "trial", "fraud_type": "phishing", "procedure": "criminal", "message": text},
                REST_DRAFT.model_copy(deep=True), (R25,))
    areas = [d["reply"], *d["todo"], *d["type_tips"]]
    recommends = any(consistency.recommends_restitution(s) for a in areas for s in a.split(". "))
    if blocked:
        assert not recommends
        assert "restitution" not in d["doc"]["kinds"] and "restitution" in d["doc"]["blocked"]
        assert "배상" not in (d["doc_hint"] or "") and not any("배상" in x["name"] for x in d["deadlines"])
    else:
        assert recommends and "restitution" in d["doc"]["kinds"] and d["doc"]["blocked"] == {}


def test_unclear_asks_whether_same_damage():
    d = counsel({"stage": "trial", "fraud_type": "phishing", "procedure": "criminal", "message": "민사소송도 하고 있어요"},
                REST_DRAFT.model_copy(deep=True), (R25,))
    assert d["questions"][0] == cs.SAME_DAMAGE_QUESTION


def test_history_counts():
    d = counsel({"stage": "trial", "fraud_type": "phishing", "procedure": "criminal", "message": "이제 뭘 하면 돼요?",
                 "history": [{"role": "user", "text": "같은 피해로 민사 손해배상 소송도 진행 중이에요"}]},
                REST_DRAFT.model_copy(deep=True), (R25,))
    assert "restitution" in d["doc"]["blocked"]


def test_follow_up_question_chat_uses_same_judgement():
    from counsel import qa_router
    from tests.test_qa import FakeLLM as QaLLM
    llm = QaLLM()
    real = llm.ask

    async def ask(system, user, schema, max_tokens=4000):
        out = await real(system, user, schema, max_tokens)
        return out.model_copy(update={"answer": "배상명령 신청서를 작성해서 내세요. 재판 날짜를 확인하세요."}) if hasattr(out, "answer") else out

    llm.ask = ask
    d = client(FakeReviewer(), router=qa_router, llm=llm).post(
        "/ask", json={"question": "형사재판 중이고 같은 피해로 민사 손해배상 소송도 진행 중인데 배상명령 되나요?"}).json()
    assert "작성해서 내세요" not in d["answer"] and cs.RESTITUTION_SAME in d["answer"]


# ---------------------------------------------------------------- 3. 서류 버튼 상태

@pytest.mark.parametrize("body,state", [
    ({"stage": "beforeReport", "fraud_type": "secondhand", "message": "가상"}, "recommend"),
    ({"stage": "trial", "fraud_type": "acquaintance_loan", "message": "가상"}, "hold"),
    ({"stage": "trial", "fraud_type": "acquaintance_loan", "message": "민사재판 진행 중이에요"}, "unavailable"),
    ({"stage": "trial", "fraud_type": "acquaintance_loan", "message": "민사재판 중이에요. 형사 고소는 하지 않았어요"}, "unavailable"),
    ({"stage": "trial", "message": "사기 사건 형사재판 중이에요"}, "recommend"),
    ({"stage": "police", "fraud_type": "phishing", "message": "불송치 통지서를 받았어요"}, "recommend"),
])
def test_doc_name_and_message_are_separate(body, state):
    d = counsel(body, OBJ_DRAFT.model_copy(deep=True), (OBJ,))
    assert d["doc"]["state"] == state
    if state == "recommend":
        assert d["doc_hint"] and all(w not in d["doc_hint"] for w in ("보류", "확인", "해요", "한다"))
    else:
        assert d["doc_hint"] is None and d["doc"]["note"]


# ---------------------------------------------------------------- 4. 최종 일관성 검사

def run(reply, todo, deadlines=(), v=None, **kw):
    args = dict(stage="trial", ftype="phishing", notice="not_received", civil="none", procedure="criminal", said="", verification=v)
    args.update(kw)
    return consistency.enforce(reply, list(todo), list(deadlines), [], [], **args)


def test_says_impossible_but_recommends():
    v = Verification(law="done", law_count=2, citation="done", review="done", overall="done")
    r = run("민사 소송이 계속 중일 때는 배상신청을 할 수 없어요.", ["배상명령 신청서 초안 작성하기", "재판 날짜 확인하기"], v=v)
    assert r.todo == ["재판 날짜 확인하기"] and v.overall == "partial"


def test_no_notice_but_deadline():
    r = run("기다려 보세요.", ["이의신청 기한 3개월 챙기기"], [Deadline(name="이의신청", value="3개월 이내", source_id=OBJ.id)], stage="police")
    assert r.deadlines == [] and r.todo == [consistency.FALLBACK_TODO]


def test_civil_case_with_criminal_docs():
    r = run("엄벌 탄원서를 준비하세요. 판결문을 확인하세요.", ["배상명령 신청하기"], procedure="civil")
    assert "탄원서" not in r.reply and r.todo == [consistency.FALLBACK_TODO]


def test_unclear_stop_payment():
    r = run("은행에 지급정지를 신청하세요. 증거를 모으세요.", ["지급정지 요청하기"], stage="beforeReport", ftype="other")
    assert "지급정지를 신청하세요" not in r.reply and "지급정지 요청하기" not in r.todo
    ok = run("은행에 지급정지를 신청하세요.", ["지급정지 요청하기"], stage="beforeReport", ftype="phishing")
    assert ok.found == []


@pytest.mark.parametrize("kw", [dict(law="partial", citation="done"), dict(law="done", citation="partial"), dict(law="none", citation="none")])
def test_done_without_full_evidence_is_held(kw):
    v = Verification(overall="done", review="done", **kw)
    run("안내예요.", ["증거 모으기"], v=v)
    assert v.overall == "held"


def test_civil_only_shows_civil_note_not_restitution_note():
    d = counsel({"stage": "trial", "fraud_type": "acquaintance_loan", "message": "민사재판 진행 중이에요. 형사 고소는 하지 않았어요"},
                OBJ_DRAFT.model_copy(deep=True), (OBJ,))
    assert d["doc"]["state"] == "unavailable" and d["doc"]["note"] == cs.CIVIL_NOTE
    assert cs.RESTITUTION_SAME not in d["reply"] and cs.RESTITUTION_UNCLEAR not in d["reply"]
