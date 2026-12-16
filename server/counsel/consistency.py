"""최종 일관성 검사 (12/16). AI 답변 생성과 교차검토가 끝난 뒤, 사용자에게 나가기 직전에 규칙으로 한 번 더 본다.

교차검토는 문장을 조문과 하나씩 대조하기 때문에 '본문은 안 된다는데 할 일은 하라는' 모순을 못 잡는다. 여기서 잡는다.
- 신청 불가(상태 판단 또는 답변 본문)인데 배상명령을 권하는 문장·할 일 → 뺀다
- 불송치 통지를 받지 않았는데 이의신청 기한 → 뺀다
- 민사 절차인데 형사재판 서류 권유 → 뺀다
- 지급정지 대상이 불명확한데 확정적으로 권함 → 뺀다
- 근거가 부족한데 '검증 완료' → 검증 보류
뺀 것이 있으면 '일부 확인'으로 내리고, 빼고도 모순이 남으면 '검증 보류'로 둔다.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

from . import case_state as cs
from . import rules
from .schemas import Deadline, Verification

_RESTITUTION = re.compile(r"배상\s*(?:명령|신청)")
_DENY = re.compile(r"수\s*없|못\s*(?:해|하|합)|불가|안\s*돼|안\s*됩|되지\s*않|어려|아닐\s*수|확인")
_DENY_STRONG = re.compile(r"배상\s*(?:명령|신청)[^.!?\n]{0,40}(?:수\s*없|불가)|(?:계속|진행)\s*중[^.!?\n]{0,50}배상[^.!?\n]{0,30}수\s*없")
_ACT = re.compile(r"작성|초안|제출|신청하|신청서|준비|써|내세요|내\s*보|추천|이용|할\s*수\s*있|접수")
_PLEA = re.compile(r"탄원서")
_OBJECTION = re.compile(r"이의\s*(?:를\s*)?(?:신청|제기)")
_PERIOD = re.compile(r"\d+\s*(?:일|주|개월|달|년)|기한|기간|까지")
_STOP = re.compile(r"지급\s*정지")
_STOP_SOFT = re.compile(r"아닐\s*수|수\s*있는지|되는지|확인|대상이\s*아")

FALLBACK_TODO = "진행 중인 절차와 다음에 할 수 있는 일을 법원 민원실이나 대한법률구조공단(132)에 확인하기"
FALLBACK_REPLY = "말씀하신 상황에 맞는 안내를 다시 정리했어요. 아래 할 일을 확인해 주세요."


def recommends_restitution(s: str) -> bool:
    return bool(_RESTITUTION.search(s) and _ACT.search(s) and not _DENY.search(s))


def states_deadline_for_objection(s: str) -> bool:
    return bool(_OBJECTION.search(s) and _PERIOD.search(s) and "없어요" not in s)


def recommends_stop_payment(s: str) -> bool:
    return bool(_STOP.search(s) and not _STOP_SOFT.search(s))


@dataclass
class Result:
    reply: str
    todo: list[str]
    deadlines: list[Deadline]
    tips: list[str]
    questions: list[str]
    found: list[str] = field(default_factory=list)


def enforce(reply: str, todo: list[str], deadlines: list[Deadline], tips: list[str], questions: list[str], *,
            stage: str, ftype: str, notice: str, civil: str, procedure: str | None,
            said: str, verification: Verification | None) -> Result:
    found: list[str] = []
    bad: list = []
    notes: list[str] = []

    why = cs.restitution_block(civil)
    if why or _DENY_STRONG.search(reply):
        bad.append(("배상명령 권유", recommends_restitution))
    if procedure == "civil":
        bad.append(("민사 사건에 형사재판 서류", lambda s: recommends_restitution(s) or bool(_PLEA.search(s) and _ACT.search(s))))
    objection_off = notice != cs.RECEIVED and stage in ("beforeReport", "police")
    if objection_off:
        bad.append(("통지 전 이의신청 기한", states_deadline_for_objection))
    stop_ok = ftype in rules.TELECOM_TYPES and not rules.is_trade_text(said)
    if not stop_ok:
        bad.append(("대상이 불명확한 지급정지 권유", recommends_stop_payment))

    def clean_text(text: str) -> str:
        out_lines = []
        for line in text.split("\n"):
            kept = []
            for s in (x.strip() for x in re.split(r"(?<=[.!?])\s+", line) if x.strip()):
                hit = next((name for name, f in bad if f(s)), None)
                if hit:
                    found.append(hit)
                else:
                    kept.append(s)
            if kept:
                out_lines.append(" ".join(kept))
        return "\n".join(out_lines)

    def clean_list(items: list[str]) -> list[str]:
        out = []
        for t in items:
            hit = next((name for name, f in bad if f(t)), None)
            if hit:
                found.append(hit)
            else:
                out.append(t)
        return out

    reply = clean_text(reply)
    had_todo = bool(todo)
    todo = clean_list(todo)
    tips = clean_list(tips)

    kept_deadlines = []
    for d in deadlines:
        if objection_off and ("이의" in d.name or d.source_id.endswith(rules.OBJECTION_ID_SUFFIX)):
            found.append("통지 전 이의신청 기한")
        elif (why or procedure == "civil") and "배상" in d.name:
            found.append("배상명령 기한")
        else:
            kept_deadlines.append(d)

    # 상태에 따라 꼭 있어야 하는 안내
    if why and procedure != "civil" and not (civil == cs.SAME and _DENY_STRONG.search(reply)):  # 본문이 이미 같은 말을 하면 겹쳐 쓰지 않는다  # 민사만 진행 중인 사건에는 배상명령 이야기를 먼저 꺼내지 않는다
        notes.append(why)
        if civil == cs.UNCLEAR:
            questions = [cs.SAME_DAMAGE_QUESTION, *[q for q in questions if q != cs.SAME_DAMAGE_QUESTION]]
    if "대상이 불명확한 지급정지 권유" in found and rules.TRADE_STOP_NOTE not in reply:
        notes.append(rules.TRADE_STOP_NOTE)

    reply = " ".join(x for x in [reply, *[n for n in notes if n not in reply]] if x) or FALLBACK_REPLY
    if had_todo and not todo:
        todo = [FALLBACK_TODO]

    if verification is not None:
        v = verification
        still = any(f(x) for _, f in bad for x in todo)
        unbacked = v.overall == "done" and (v.law != "done" or v.citation != "done")
        if still or unbacked:
            v.overall = "held"
        elif found and v.overall == "done":
            v.overall = "partial"

    return Result(reply, todo, kept_deadlines, tips, questions[:2], found)
