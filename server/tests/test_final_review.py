"""최종 검수 (12/16): 15개 유형 가상 사건, 개인정보 가림, 서류 기능 표시. 가상 자료만, AI·법령 서버는 가짜.
실제 AI 호출 테스트가 아니다 — 배선(유형·단계·안내·기한 출처·가림)만 본다."""
import re
from pathlib import Path

import pytest

from counsel import rules
from counsel.fraud_types import DOC_SUPPORT, TYPES, help_for, normalize
from counsel.redact import MASK, redact
from tests.test_counsel import GOOD, make_client

ROOT = Path(__file__).resolve().parents[2]
PII = "연락처 010-1234-5678, 계좌 110-123-456789, 인증번호는 482913입니다, 서울특별시 강남구 테헤란로 123 4층 502호, 피해자: 홍길동, 2026고단1234"
CASES = {  # 유형: (가상 사건 글, 단계)
    "secondhand": ("중고나라에서 노트북을 샀는데 입금하고 연락이 끊겼어요", "beforeReport"),
    "shopping": ("가짜 쇼핑몰에서 카드로 결제했는데 사이트가 사라졌어요", "beforeReport"),
    "phishing": ("검찰 수사관이라며 안전계좌로 돈을 옮기라고 해서 보이스피싱 당했어요", "beforeReport"),
    "account_takeover": ("카톡 메신저로 딸을 사칭해 급하다며 송금하라고 했어요", "beforeReport"),
    "smishing": ("택배 문자 링크를 눌렀더니 앱이 깔렸어요", "beforeReport"),
    "sextortion": ("몸캠 영상을 퍼뜨리겠다고 협박해요", "police"),
    "job_scam": ("알바 구인이라며 통장과 체크카드를 보냈어요", "police"),
    "jeonse": ("전세 보증금을 못 돌려받고 집주인이 연락이 안 돼요", "police"),
    "ticket": ("콘서트 티켓을 산다고 상품권 핀번호를 보냈어요", "beforeReport"),
    "game_item": ("게임 아이템 거래를 하다 돈만 받고 잠적했어요", "police"),
    "contract": ("인테리어 업체에 계약금을 줬는데 시공을 안 해요", "police"),
    "invest": ("코인 리딩방에서 출금 수수료를 더 내라고 해요", "police"),
    "ponzi": ("원금 보장을 약속한 유사수신 다단계에 여러 명이 당했어요", "prosecution"),
    "romance": ("로맨스 스캠으로 해외 군인이라며 선물 비용을 요구했어요", "beforeReport"),
    "acquaintance_loan": ("친구에게 빌려준 돈을 안 갚아요, 차용증이 있어요", "trial"),
}


def test_fifteen_cases_cover_all_types():
    assert set(CASES) == {k for k in TYPES if k != "other"}


@pytest.mark.parametrize("key", list(CASES))
def test_case_recognized_and_guided(key):
    text, stage = CASES[key]
    assert normalize(text) == key, (key, normalize(text))  # 한글 글에서 유형 인식
    client, llm = make_client(GOOD)
    body = client.post("/counsel", json={"stage": stage, "message": f"{text}. {PII}", "fraud_type": key}).json()
    assert body["fraud_type"] == key
    if stage in ("beforeReport", "police"):  # 늦은 단계에서는 유형 안내를 보여주지 않는 게 기존 규칙
        assert body["type_tips"] and body["type_help"], key
        assert body["type_help"] == help_for(key)
    seen = " ".join(llm.seen)
    for leak in ("010-1234-5678", "110-123-456789", "482913", "테헤란로 123", "홍길동", "2026고단1234"):
        assert leak not in seen, (key, leak)  # 외부 AI 로 안 나감
    for d in body["deadlines"]:  # 기한은 조회된 조문 글에 있는 것만
        assert d["source_id"].startswith("law:")


def test_trade_types_never_get_stop_payment_advice():
    for key in rules.TRADE_TYPES:
        assert "지급정지" not in " ".join(TYPES[key].tips) or "아닐 수" in " ".join(TYPES[key].tips)


@pytest.mark.parametrize("raw,leak", [
    ("인증번호 123456", "123456"), ("OTP: 884211", "884211"), ("핀번호 1234-5678-9012-3456", "9012"),
    ("문화상품권 1234-5678-9012-123456", "123456"), ("서울특별시 강남구 테헤란로 123 4층 502호", "테헤란로"),
    ("경기도 성남시 분당구 판교로 12-3", "판교로"), ("역삼동 123-4번지", "123-4"),
    ("010-1234-5678", "5678"), ("900101-1234567", "1234567"), ("사건번호 2026형제12345", "12345"),
    ("계좌 110-123-456789", "456789"), ("예금주: 김철수", "김철수"),
])
def test_sensitive_values_are_masked(raw, leak):
    out, n = redact(raw)
    assert n >= 1 and leak not in out and MASK in out


def test_redact_does_not_eat_normal_text():
    for t in ["정도로 100원 보냈고 2026-11-02에 35만원", "3층에서 만나기로 했어요", "1번 출구 앞에서 거래"]:
        assert redact(t)[0] == t, t


def test_doc_support_matches_real_app():
    dart = (ROOT / "app/lib/docs/doc_templates.dart").read_text(encoding="utf-8")
    kinds = re.findall(r"^\s+(\w+)\('", dart.split("enum DocKind {")[1].split(";")[0], re.M)
    assert sorted(kinds) == sorted(DOC_SUPPORT["app_draft"])
    from counsel.draft import DocKind
    assert sorted(DocKind.__args__) == sorted(DOC_SUPPORT["app_draft"])
    # 앱이 만들지 않는 서류를 '작성 가능'으로 쓰지 않는다
    assert "고소장" in DOC_SUPPORT["guide_only"] and "내용증명" in DOC_SUPPORT["guide_only"]
    assert "지급명령 신청서" in DOC_SUPPORT["guide_only"]
    for name in DOC_SUPPORT["guide_only"] + DOC_SUPPORT["external"]:
        assert name not in " ".join(DOC_SUPPORT["app_draft"])


def test_new_phishing_policy_text():
    t = " ".join(TYPES["romance"].tips)
    assert "재화·용역" in t and "신청할 기한이 아니에요" in t  # 유지 기간과 신청 기한 구분
    assert "일반 개인 간 거래 사기는 해당이 안 될 수 있" in " ".join(TYPES["secondhand"].tips)


def test_smishing_split_by_situation():
    t = " ".join(TYPES["smishing"].tips)
    for w in ("문자만 받았다면", "링크를 눌렀다면", "악성 앱 설치가 의심되면", "개인정보를 입력했다면", "금융정보를 입력했다면", "돈이 빠져나갔다면"):
        assert w in t


def test_invest_vs_ponzi_and_jeonse_objection_split():
    assert "유사수신" in " ".join(TYPES["invest"].tips) and "여럿" in " ".join(TYPES["ponzi"].tips)
    assert "전세사기피해자 결정" in " ".join(TYPES["jeonse"].tips) and "형사소송법" in " ".join(TYPES["jeonse"].tips)


def test_law_name_is_current_with_old_aliases():
    from counsel.law_source import LAW_ALIASES, TELECOM_LAW
    assert TELECOM_LAW == "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"
    for old in ("통신사기피해환급법", "전기통신금융사기 피해금 환급에 관한 특별법",
                "전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법"):
        assert LAW_ALIASES[old] == TELECOM_LAW  # 약칭·구법 이름은 현행 이름으로 조회
    for k in ("phishing", "account_takeover", "smishing"):
        assert all(q.startswith(TELECOM_LAW) for q in TYPES[k].queries)
    assert not any("옛" in q or "피해금 환급" in q for t in TYPES.values() for q in t.queries)


def test_invest_does_not_apply_ponzi_law_blanket():
    assert not any("유사수신" in q for q in TYPES["invest"].queries)
    assert any("유사수신" in q for q in TYPES["ponzi"].queries)
    t = " ".join(TYPES["invest"].tips)
    assert "인가·등록 없이 불특정 다수" in t and "손실 보전" in t


def test_acquaintance_loan_is_civil_and_deadline_is_debtors():
    t = " ".join(TYPES["acquaintance_loan"].tips)
    assert "상대(채무자)" in t and "내가 지킬 기한이 아니에요" in t
    reply = "지급명령을 신청하세요. 배상명령 신청서도 내세요. 엄벌 탄원서를 쓰세요."
    out, todo, changed = rules.strip_criminal_trial_docs(reply, ["배상명령 신청", "지급명령 신청"], "친구가 돈을 안 갚아요")
    assert changed and "배상명령" not in out and "탄원서" not in out and todo == ["지급명령 신청"]
    # 형사 고소를 말했으면 그대로 둔다
    assert not rules.strip_criminal_trial_docs(reply, [], "경찰에 고소했고 재판 중이에요")[2]


def test_pipeline_removes_restitution_for_civil_loan():
    from counsel.pipeline import DraftOut
    d = DraftOut(reply="지급명령을 신청해요. 배상명령 신청서를 내세요.", todo=["배상명령 신청", "차용증 정리", "지급명령 알아보기"],
                 citations=[], deadlines=[], questions=[])
    client, _ = make_client(d)
    body = client.post("/counsel", json={"stage": "trial", "message": "친구가 빌린 돈을 안 갚아요", "fraud_type": "acquaintance_loan"}).json()
    assert "배상명령" not in body["reply"] and not any("배상명령" in t for t in body["todo"])


def test_secrets_never_reach_external_ai():
    msg = ("상품권 핀번호 1234-5678-9012-3456 보냈고 인증번호: 771920, 비밀번호는 4455667, 주민번호 900101-1234567, "
           "계좌 110-123-456789, 문화상품권 1234-5678-9012-123456")
    client, llm = make_client(GOOD)
    client.post("/counsel", json={"stage": "beforeReport", "message": msg, "case_summary": msg,
                                  "history": [{"role": "user", "text": msg}], "fraud_type": "ticket"})
    seen = " ".join(llm.seen)
    for leak in ("9012", "771920", "4455667", "1234567", "456789", "123456"):
        assert leak not in seen, leak


def test_ponzi_covers_all_statutory_types_not_only_principal_guarantee():
    t = " ".join(TYPES["ponzi"].tips) + TYPES["ponzi"].hint
    for w in ("출자금", "원금 이상 지급", "재매입", "손실 보전", "인가·등록", "불특정 다수"):
        assert w in t, w
    assert "필수 조건으로 보지 않는다" in TYPES["ponzi"].hint
    assert "단정하지 않고" in TYPES["ponzi"].hint  # 정보가 부족하면 확인 질문


def test_police_help_text_has_no_stop_payment_except_telecom():
    for k in [k for k in TYPES if k != "other"]:
        for h in help_for(k):
            if "지급정지" in h["what"]:
                assert k in rules.TELECOM_TYPES or h["name"].startswith("돈을 보낸"), (k, h)  # 112 설명에 모든 유형이 지급정지를 요청한다고 쓰지 않는다


def test_premature_objection_deadline_removed_when_no_notice():
    """12/16: 보이스피싱 경찰 단계 답에 '이의신청 3개월'이 피해자 기한처럼 나오던 문제. 통지가 없으면 빼고, 있으면 유지."""
    from counsel.pipeline import DraftOut
    from tests.test_counsel import A1
    d = DraftOut(
        reply="신고하세요. 이의신청은 통지를 받은 날부터 3개월 이내에 하세요.",
        todo=["이의신청 기한 3개월 안에 서류 내기", "증거 모으기"],
        citations=[{"id": A1.id, "quote": "10일 이내에 이의를 신청할 수 있다"}],
        deadlines=[{"name": "이의신청 기한", "value": "10일 이내", "source_id": A1.id,
                    "sentence": "고소인은 통지를 받은 날부터 10일 이내에 이의를 신청할 수 있다."}],
        questions=[])
    client, _ = make_client(d)
    body = client.post("/counsel", json={"stage": "police", "message": "보이스피싱 신고했어요", "fraud_type": "phishing"}).json()
    assert body["deadlines"] == []
    assert "3개월" not in body["reply"] and not any("이의신청" in t and "3개월" in t for t in body["todo"])
    assert "통지받은 뒤에야" in body["reply"] or "통지받은 뒤에야" in " ".join(body.get("rule_notes", []) or [body["reply"]])
    # 통지를 받았다고 누른 경우에는 기한을 그대로 보여준다
    body = client.post("/counsel", json={"stage": "police", "event": "notice", "message": "불송치 통지를 받았어요",
                                         "fraud_type": "phishing"}).json()
    assert any("이의신청" in x["name"] for x in body["deadlines"])
