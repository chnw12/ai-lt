"""틀리면 안 되는 안내는 AI 에 맡기지 않고 여기 규칙으로 정한다 (12/13 가상 사건 점검).

1) 지급정지: 전기통신금융사기(보이스피싱·사칭 등)일 때의 절차다. 물건을 사고파는 사기에는 일괄 권하지 않는다.
2) 불송치 이의신청: 제출처·기간은 법제처에서 받은 형사소송법 제245조의7 글에 있을 때만, 그 글대로 안내한다.
"""
from __future__ import annotations

import re

from .law_source import Authority

TRADE_TYPES = {"secondhand", "shopping", "ticket", "game_item", "contract"}
TELECOM_TYPES = {"phishing", "account_takeover", "smishing"}
TRADE_STOP_NOTE = ("물건을 사려다 속은 경우는 은행 지급정지 대상이 아닐 수 있어요. "
                   "경찰에 먼저 신고하고, 지급정지가 되는지는 은행에 확인하세요.")
TYPE_QUESTION = "물건을 거래하다 속은 건가요, 아니면 전화·문자·메신저로 누군가를 사칭해 돈을 보내게 한 건가요?"
_TRADE_WORDS = re.compile(r"중고|쇼핑몰|티켓|게임|아이템|물품|직거래|물건")
_TELECOM_WORDS = re.compile(r"보이스|피싱|사칭|검사|수사관|대출|스미싱")
_SPLIT = re.compile(r"(?<=[.!?])\s+|\n+")


def is_trade_text(text: str) -> bool:
    return bool(_TRADE_WORDS.search(text)) and not _TELECOM_WORDS.search(text)


def _sentences(text: str) -> list[str]:
    return [s.strip() for s in _SPLIT.split(text) if s.strip()]


def strip_stop_payment(reply: str, todo: list[str]) -> tuple[str, list[str], bool]:
    """지급정지를 하라는 문장·할 일을 뺀다. 뺐으면 True."""
    def bad(s: str) -> bool:
        return "지급정지" in s and "아닐 수" not in s

    kept = [s for s in _sentences(reply) if not bad(s)]
    kept_todo = [t for t in todo if not bad(t)]
    changed = len(kept) != len(_sentences(reply)) or len(kept_todo) != len(todo)
    return (" ".join(kept) if changed else reply), kept_todo, changed


# ---- 민사 전용 유형(지인 차용)에는 형사재판 절차인 배상명령·탄원서를 권하지 않는다 ----
CIVIL_ONLY_TYPES = {"acquaintance_loan"}
_CRIMINAL_TRIAL = re.compile(r"배상명령|탄원서")
_CRIMINAL_SAID = re.compile(r"고소|형사|기소|공소|검찰|경찰")


def strip_criminal_trial_docs(reply: str, todo: list[str], said: str) -> tuple[str, list[str], bool]:
    """사용자가 형사 절차(고소·기소 등)를 말하지 않았으면 배상명령·탄원서 문장·할 일을 뺀다."""
    if _CRIMINAL_SAID.search(said):
        return reply, todo, False
    kept = [s for s in _sentences(reply) if not _CRIMINAL_TRIAL.search(s)]
    kept_todo = [t for t in todo if not _CRIMINAL_TRIAL.search(t)]
    changed = len(kept) != len(_sentences(reply)) or len(kept_todo) != len(todo)
    return (" ".join(kept) if changed else reply), kept_todo, changed


# ---- 불송치 이의신청 ----

OBJECTION_ID_SUFFIX = ":형사소송법:제245조의7"
_OBJECTION = re.compile(r"이의\s*(?:를\s*)?(?:신청|제기)")
_PROSECUTOR = re.compile(r"불기소|항고|재정신청")
_RISKY = re.compile(r"경찰서|관서|제출|접수|\d+\s*(?:일|개월)|기한|기간|까지")


def is_objection_case(event: str, stage: str, text: str) -> bool:
    if _PROSECUTOR.search(text):
        return False
    return "불송치" in text or (event == "notice" and stage == "police")


def objection_facts(auths: list[Authority]) -> tuple[list[str], str | None, Authority | None]:
    """(안내 문장, 기한 값, 근거 조문). 조문을 못 받았으면 빈 목록 — 지어내지 않는다."""
    art = next((a for a in auths if a.id.endswith(OBJECTION_ID_SUFFIX)), None)
    if art is None:
        return [], None, None
    text = " ".join(art.text.split())
    out: list[str] = []
    value = None
    if "소속 관서의 장" in text:
        out.append("이의신청은 불송치 결정을 한 사법경찰관의 소속 관서의 장에게 해요.")
    m = re.search(r"통지를 받은 날부터\s*(\d+개월)\s*이내", text)
    if m:
        value = f"{m.group(1)} 이내"
        out.append(f"지금 조문은 불송치 통지를 받은 날부터 {value}에 신청하도록 정하고 있어요"
                   + (" (정당한 사유가 있으면 연장될 수 있어요)." if "연장" in text else "."))
        out.append("이 기간은 2026년 10월 2일 시행된 개정에서 생겼어요. 그 전에 통지를 받았다면 적용이 다를 수 있으니 확인하세요.")
    return out, value, art


def strip_objection_claims(reply: str, todo: list[str]) -> tuple[str, list[str]]:
    """AI 가 쓴 제출처·기간 문장은 빼고(규칙 문장으로 대신), 할 일은 규칙 문구로 바꾼다."""
    kept = [s for s in _sentences(reply) if not (_OBJECTION.search(s) and _RISKY.search(s))]
    fixed = ["사법경찰관의 소속 관서의 장에게 이의신청서 내기" if _OBJECTION.search(t) and _RISKY.search(t) else t
             for t in todo]
    return " ".join(kept), list(dict.fromkeys(fixed))


PREMATURE_OBJECTION_NOTE = ("불송치 결정을 통지받은 뒤에야 이의신청을 할 수 있어요. 아직 결정이 나지 않았다면 지금 지킬 이의신청 기한은 없어요. "
                            "통지를 받으면 그날부터 기한을 따로 확인하세요.")


def strip_premature_objection(reply: str, todo: list[str]) -> tuple[str, list[str], bool]:
    """불송치 통지를 받지 않은 사건(경찰 단계)에서 AI 가 쓴 이의신청 기간·제출처 문장과 할 일을 뺀다.
    조회 조문에 245조의7 이 들어 있어서 AI 가 '이의신청 3개월'을 피해자 기한처럼 쓰는 일이 있었다(12/16 노트북 확인)."""
    kept = [s for s in _sentences(reply) if not (_OBJECTION.search(s) and _RISKY.search(s))]
    kept_todo = [t for t in todo if not (_OBJECTION.search(t) and _RISKY.search(t))]
    changed = len(kept) != len(_sentences(reply)) or len(kept_todo) != len(todo)
    return (" ".join(kept) if changed else reply), kept_todo, changed


def mark_unconfirmed(text: str, sentences: list[str]) -> str:
    """교차검토가 지적했고 규칙으로 고치지 못한 문장에는 표시를 남긴다."""
    for s in sentences:
        if s and s in text and f"{s} (확인 필요)" not in text:
            text = text.replace(s, f"{s} (확인 필요)")
    return text


PROMPT = ("\n\n반드시 지킬 것: 지급정지는 전화·문자·메신저로 속여 송금하게 한 전기통신금융사기의 절차다. "
          "중고거래·쇼핑몰·티켓 같은 물품·용역 거래 사기에는 지급정지를 하라고 쓰지 않는다. "
          "불송치 이의신청의 제출처와 기간은 조회된 형사소송법 제245조의7 글 그대로만 쓰고, 검사의 불기소 처분에 대한 항고와 섞지 않는다.")
