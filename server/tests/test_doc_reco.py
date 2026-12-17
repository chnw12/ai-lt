"""서류 추천 (12/16): 15개 유형 × 5개 단계 × 통지 × 민사·형사 조합. 규칙 기반 자동 테스트이고 실제 AI 호출은 없다.
골든 파일 doc_reco_cases.json 은 앱 테스트(app/test/doc_reco_test.dart)도 읽는다 → 앱과 서버의 추천이 같다는 증거.
다시 만들 때: python3 -m tests.test_doc_reco  (파일이 바뀌면 앱 recommendedDocs 도 같이 고칠 것)"""
import json
from pathlib import Path

import pytest

from counsel.doc_reco import CIVIL_POSSIBLE, STAGES, recommend
from counsel.fraud_types import TYPES
from tests.test_counsel import GOOD, make_client

GOLDEN = Path(__file__).with_name("doc_reco_cases.json")
REAL = [k for k in TYPES if k != "other"]
PROCS = [None, "civil", "criminal"]


def _all_cases():
    for t in [*REAL, None]:
        for st in STAGES:
            for notice in (False, True):
                for proc in PROCS:
                    docs, ask = recommend(t, st, notice, proc)
                    yield {"type": t, "stage": st, "notice": notice, "procedure": proc, "docs": docs, "ask": ask}


def test_golden_matches_rules():
    assert json.loads(GOLDEN.read_text(encoding="utf-8")) == list(_all_cases())


def test_75_type_stage_combinations_have_a_decision():
    n = 0
    for t in REAL:
        for st in STAGES:
            docs, ask = recommend(t, st)
            assert docs or ask, (t, st)  # 서류가 없으면 반드시 되묻는다(조용히 비우지 않는다)
            n += 1
    assert n == 75


def test_simple_loan_civil_never_gets_restitution_or_plea():
    for st in STAGES:
        assert recommend("acquaintance_loan", st, procedure="civil") == ([], False)
        docs, ask = recommend("acquaintance_loan", st)  # 절차 불명확
        if st in ("police", "prosecution"):
            assert docs == ["statement"]
        else:
            assert docs == [] and ask is True  # 추천 보류 + 민사/형사 질문


def test_criminal_trial_gets_plea_and_restitution():
    for t in REAL:
        assert recommend(t, "trial", procedure="criminal") == (["plea", "restitution"], False)
    assert recommend("phishing", "trial") == (["plea", "restitution"], False)  # 민사로 안 가는 유형은 재판=형사재판


def test_notice_only_objection_and_only_in_police_stage():
    for t in REAL:
        assert recommend(t, "police", notice=True) == (["objection"], False)
        assert "objection" not in recommend(t, "trial", notice=True)[0]
        assert "objection" not in recommend(t, "police")[0]


def test_jeonse_decision_objection_is_not_the_criminal_objection_doc():
    # 전세사기피해자 결정 이의신청은 앱 서류가 아니다(외부). 통지 없는 전세 사건에 objection 이 나오면 안 된다
    assert "objection" not in recommend("jeonse", "beforeReport")[0]
    assert "objection" not in recommend("jeonse", "trial", procedure="civil")[0]


def test_unknown_type_asks_at_trial_only_for_saved_cases():
    assert recommend(None, "trial") == ([], True)  # 내 사건→기록 보기 경로(유형 없음)에서도 바로 추천하지 않는다
    assert recommend("other", "trial") == ([], True)
    assert recommend(None, "trial", procedure="criminal") == (["plea", "restitution"], False)
    assert recommend(None, "police", notice=True) == (["objection"], False)
    assert recommend(None, "beforeReport") == (["statement"], False)


@pytest.mark.parametrize("ftype,stage,proc,state,kinds", [
    ("acquaintance_loan", "trial", None, "hold", []),
    ("acquaintance_loan", "trial", "civil", "unavailable", []),
    ("acquaintance_loan", "trial", "criminal", "recommend", ["plea", "restitution"]),
    ("phishing", "trial", None, "recommend", ["plea", "restitution"]),
])
def test_server_doc_state_matches_app_rule(ftype, stage, proc, state, kinds):
    client, _ = make_client(GOOD)
    body = client.post("/counsel", json={"stage": stage, "message": "가상 사건", "fraud_type": ftype, "procedure": proc}).json()
    assert body["doc"]["state"] == state and body["doc"]["kinds"] == kinds
    assert (body["doc_hint"] is None) == (state != "recommend")


def test_ai_failure_returns_clear_error_and_fixed_rules_do_not_need_ai():
    """AI 가 실패하면 서버는 503 + 다시 시도 안내를 준다(지어낸 답을 주지 않는다).
    서류 추천·유형별 기관은 AI 없이 규칙(코드)으로 정해지므로 AI 상태와 무관하다. 앱은 기기 안 긴급 대응 화면·기관 목록을 따로 가진다."""
    from counsel.fraud_types import help_for
    from counsel.llm import LLMBusy
    from tests.test_counsel import FakeLLM
    from counsel.router import get_llm

    class Down(FakeLLM):
        async def ask(self, *a, **k):
            raise LLMBusy("429")

    client, _ = make_client(GOOD)
    client.app.dependency_overrides[get_llm] = lambda: Down(GOOD)
    r = client.post("/counsel", json={"stage": "police", "message": "가상 사건", "fraud_type": "phishing"})
    assert r.status_code == 503 and "다시 시도" in r.json()["detail"]
    for t in REAL:
        assert TYPES[t].tips and help_for(t) and (recommend(t, "police")[0] or recommend(t, "police")[1])


if __name__ == "__main__":
    GOLDEN.write_text(json.dumps(list(_all_cases()), ensure_ascii=False, indent=0), encoding="utf-8")
    print("written", GOLDEN)
