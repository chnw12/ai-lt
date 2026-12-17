"""사용자가 말한 진행 상황(경찰에 신고했다·고소장을 냈다)을 읽는다. 질문 채팅(/ask)용.

신고(진정)와 고소는 다르다. 고소장을 냈다고 분명히 말하면 '경찰 수사 중'으로 보고,
그냥 "신고했어"라면 어느 쪽인지 먼저 되묻는다. 규칙만 쓰고 AI 는 쓰지 않는다.
"""
from __future__ import annotations

import re

COMPLAINT = "complaint"      # 고소장 접수함
REPORT_ONLY = "report_only"  # 신고(진정)만 함, 고소는 아직
AMBIGUOUS = "ambiguous"      # 경찰에 알렸다는데 신고인지 고소인지 모름

# 띄어쓰기를 모두 지운 글로 읽는다(붙여 쓴 말·오타 대응). 햇→했, 냇→냈 등은 먼저 고친다.
_DONE = r"(?:했|냈|접수|제출|넣었|넣은|됐|되었|완료|한상태|하고왔|해놨|해뒀|함$|함[.!~]*$|ㅎㅐㅆ)"
_NEG = r"(?:안|못|아직|않|없|전에|하려|할거|할까|하고싶|하면|하는법|어떻게|어디)"

_COMPLAINT = re.compile(r"고소(?:장|를|는|도|까지)?[^.?!,\n]{0,5}?" + _DONE)
_COMPLAINT_NEG = re.compile(_NEG + r"[^.?!\n]{0,4}고소|고소(?:장|를|는|도)?[^.?!\n]{0,4}?(?:안(?:했|냈|함)|못(?:했|냈)|아직|않)")
_REPORT = re.compile(r"(?:신고|진정)(?:를|는|도|만|까지)?[^.?!,\n]{0,5}?" + _DONE)
_REPORT_NEG = re.compile(_NEG + r"[^.?!\n]{0,4}(?:신고|진정)|(?:신고|진정)(?:를|는|도)?[^.?!\n]{0,4}?(?:안(?:했|함)|못했|아직)")
_REPORT_ONLY = re.compile(r"(?:신고|진정|112)만|단순신고|고소(?:장|는|까지는?)?(?:은|는)?(?:안|못|아직)|고소장(?:은|는)?(?:안|못|아직)")
_POLICE_WENT = re.compile(r"(?:경찰|파출소|지구대|경찰서)[^.?!\n]{0,8}(?:가서|갔|다녀|찾아|감$)")
_FIX = (("햇", "했"), ("냇", "냈"), ("됏", "됐"), ("넣엇", "넣었"), ("갓", "갔"), ("왓", "왔"), ("접수햇", "접수했"))


def _norm(text: str) -> str:
    t = "".join(text.split())
    for a, b in _FIX:
        t = t.replace(a, b)
    return t


def _read(text: str) -> str | None:
    t = _norm(text)
    if _REPORT_ONLY.search(t):
        return REPORT_ONLY
    if _COMPLAINT.search(t) and not _COMPLAINT_NEG.search(t):
        return COMPLAINT
    if (_REPORT.search(t) and not _REPORT_NEG.search(t)) or (_POLICE_WENT.search(t) and "고소" not in t):
        return AMBIGUOUS
    return None


def filing_status(user_texts: list[str]) -> str | None:
    """오래된 말부터 읽어 가장 나중에 분명해진 상태를 돌려준다. 말한 적 없으면 None."""
    state: str | None = None
    for t in user_texts:
        s = _read(t)
        if s is not None:
            state = s
    return state


COMPLAINT_NOTE = (
    "사용자가 이미 경찰에 고소장을 접수했다고 말했다. 고소하는 방법·고소장 쓰는 법은 다시 설명하지 마라. "
    "접수한 뒤 할 일을 안내한다: 접수증·사건번호 확인, 담당 수사관 확인, 수사 진행 상황 문의·조회, 추가 증거 제출, "
    "결정(송치·불송치) 통지를 기다리는 것. 신고(진정)와 달리 고소는 접수되면 수사기관이 처리해야 한다는 점을 한 문장으로 덧붙인다."
)
REPORT_ONLY_NOTE = (
    "사용자는 경찰에 신고(진정)만 했고 고소장은 아직 내지 않았다. 신고와 고소는 다르다는 점을 먼저 한두 문장으로 설명한다"
    "(고소는 처벌을 원한다는 뜻을 밝혀 수사를 요구하는 것이고, 고소장을 접수해야 사건번호가 생긴다). 그다음 고소장 접수를 안내한다."
)
AMBIGUOUS_NOTE = (
    "사용자가 경찰에 갔거나 신고했다고 했지만 고소장을 냈는지는 모른다. 단정하지 말고, 답 첫머리에서 "
    "'고소장을 접수했는지, 신고만 했는지'를 물어본다."
)

AMBIGUOUS_ANSWER = (
    "경찰에 다녀오셨군요. 먼저 확인할 게 있어요. 경찰에 알리는 ‘신고(진정)’와 처벌을 요구하며 서면으로 내는 ‘고소’는 다른 절차예요. "
    "고소장을 접수하셨나요, 아니면 신고만 하셨나요? 접수증이나 사건번호를 받으셨다면 고소장을 접수하신 거예요."
)

SUGGEST = {
    COMPLAINT: ["사건번호와 담당 수사관은 어떻게 확인하나요?", "수사 진행 상황은 어떻게 알아보나요?", "추가 증거는 어떻게 내나요?"],
    REPORT_ONLY: ["신고와 고소는 뭐가 달라요?", "고소장은 어떻게 쓰나요?", "고소장은 어디에 내나요?"],
    AMBIGUOUS: ["고소장을 접수했어요", "신고만 했어요"],
}


def only_ambiguous_short(question: str) -> bool:
    """짧게 '경찰 가서 신고했어'만 말한 경우(되물으면 되는 경우)"""
    return len(question.strip()) <= 30 and "?" not in question and not re.search(r"어떻게|어디|언제|뭐|방법|알려", question)
