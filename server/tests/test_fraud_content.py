"""유형별 안내 내용 검수 (12/16). 가상 자료만. 숫자 기한은 코드 글에 쓰지 않는다."""
import re
from pathlib import Path

from counsel import rules
from counsel.fraud_types import TYPES, help_for

ROOT = Path(__file__).resolve().parents[2]
REAL = [k for k in TYPES if k != "other"]
# 확인된 번호·주소만. 새로 넣을 땐 공식 사이트에서 확인한 뒤 여기에도 적는다.
KNOWN_CONTACTS = {
    "112", "1394", "1332", "132", "118", "1350", "1372", "02-735-8994", "1577-1295",
    "ecrm.police.go.kr", "thecheat.co.kr", "msafer.or.kr", "khug.or.kr", "ecfs.scourt.go.kr",
    "lawhomedoctor.moj.go.kr",
}
GENERIC = ("고객센터", "부서", "메뉴")  # 기관마다 달라 번호를 적지 않은 곳


def _all_text(k):
    t = TYPES[k]
    return " ".join([*t.tips, t.hint, *(f"{n} {c} {w}" for n, c, w in t.help)])


def test_every_type_has_tips_help_hint_and_no_lawyer_dodge():
    assert len(REAL) == 15
    for k in REAL:
        t = TYPES[k]
        assert 2 <= len(t.tips) <= (6 if k == "smishing" else 4) and t.help and t.hint, k
        assert "변호사와 상담" not in " ".join(TYPES[k].tips), k  # 절차를 직접 안내한다


def test_agency_contacts_are_known():
    for k in REAL:
        for h in help_for(k):
            assert h["contact"] in KNOWN_CONTACTS or any(g in h["contact"] for g in GENERIC), (k, h)
            assert h["what"], (k, h)


def test_stop_payment_only_for_telecom_fraud():
    for k in REAL:
        tips = " ".join(TYPES[k].tips)
        if k in rules.TELECOM_TYPES:
            continue
        for s in re.split(r"(?<=[.])\s+", tips):
            if "지급정지" in s:
                assert "아닐 수" in s, (k, s)  # 물품·투자 등에는 권하지 않고 '아닐 수 있다'로만


def test_phishing_separates_agencies_and_remedies():
    t = " ".join(TYPES["phishing"].tips)
    assert "112" in t and "1394" in t and "1332" in t
    assert "지급정지" in t and "환급" in t
    names = [h["contact"] for h in help_for("phishing")]
    assert {"112", "1394", "1332"} <= set(names)
    assert any("금융회사" in h["contact"] for h in help_for("phishing"))


def test_new_phishing_note_is_not_stop_payment():
    for k in ("romance", "invest", "shopping"):
        tips = " ".join(TYPES[k].tips)
        assert "임시 거래정지" in tips, k
        assert "지급정지" not in tips, k  # 지급정지·임시 거래정지 혼동 방지
    assert "임시 거래정지" not in " ".join(TYPES["phishing"].tips)


def test_acquaintance_loan_civil_vs_criminal_and_procedure():
    t = TYPES["acquaintance_loan"]
    txt = " ".join(t.tips)
    for w in ("변제기", "차용증", "사기가 되지는", "지급명령", "이의", "소액", "강제집행", "주소"):
        assert w in txt, w
    assert "민사소송법 제462조" in t.queries and "민사소송법 제474조" in t.queries
    assert not re.search(r"\d+\s*(일|개월|주)", txt)  # 기한은 조문에서 읽는다
    assert "형사" in t.hint and "변호사와 상담하세요" in t.hint  # 힌트가 금지 문구를 명시
    contacts = [h["contact"] for h in help_for("acquaintance_loan")]
    assert {"132", "ecfs.scourt.go.kr", "lawhomedoctor.moj.go.kr"} <= set(contacts)


def test_gap_types_have_extra_agencies():
    assert "118" in [h["contact"] for h in help_for("sextortion")]
    assert any("전세피해지원센터" in h["name"] for h in help_for("jeonse"))
    g = [h["name"] for h in help_for("game_item")]
    assert any("게임사" in n for n in g) and any("중개" in n for n in g)


def test_ai_reply_cannot_override_fixed_stop_payment_rule():
    reply = "중고거래 사기라서 은행에 지급정지를 요청하세요. 경찰에 신고하세요."
    out, todo, changed = rules.strip_stop_payment(reply, ["은행에 지급정지 요청"])
    assert changed and "지급정지" not in out and todo == []


def test_server_and_app_contacts_agree():
    src = (ROOT / "app/lib/guide/help_agencies.dart").read_text(encoding="utf-8")
    for num in ("112", "1394", "1332", "132"):
        assert f"'{num}'" in src, num
    picker = (ROOT / "app/lib/guide/fraud_type_picker.dart").read_text(encoding="utf-8")
    keys = set(re.findall(r"\('([a-z_]+)',", picker))
    assert set(REAL) <= keys
