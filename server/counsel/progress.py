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


# ------------------------------------------------------------------ 모든 단계 전환 (12/17)
# 사용자가 말한 소식(송치·불송치 통지·기소·불기소·재판·판결)을 읽어 새 단계를 제안한다.
# 부정·가정·질문("넘어갈까 봐", "송치되면", "불송치가 뭐예요")은 전환으로 보지 않는다.
from dataclasses import dataclass

from . import case_state

ORDER = ["beforeReport", "police", "prosecution", "trial", "afterVerdict"]

_CL = re.compile(r"[,.?!\n]|는데|지만|다가")
_NOT_EVENT = re.compile(
    r"까봐|까싶|할까|될까|올까|갈까|나올까|면|려고|려는|ㄹ거|할거|될거|올거|할것|될것|싶|아직|않|"
    r"안(?:했|됐|되|넘|나|왔|받|냈|갔)|못(?:했|받|넘|갔)|걱정|혹시|만약|예정|기다리|"
    r"나요|까요|가요|인가|는지|은지|인지|건지|뭐예요|뭔가요|무슨뜻|어떻게|언제|어디|맞나|맞아요\?")
_FRAUD_PROSECUTOR = re.compile(r"검찰(?:이라|이래|사칭|수사관이라|직원이라|이라며|이라고)|검사(?:라고|라며|이라며|사칭)")

_EVENTS: list[tuple[str, str, re.Pattern]] = [  # (kind, 새 단계, 패턴) — 뒤쪽 단계가 먼저
    ("verdict", "afterVerdict", re.compile(
        r"판결(?:이|을|문이)?(?:났|나왔|선고|받았|됐)|선고(?:됐|받았|났|를받)|"
        r"(?:유죄|무죄|실형|집행유예|징역\d*(?:년|개월)*)(?:를|이|가|판결)?(?:받았|나왔|났|선고|확정)")),
    ("trial", "trial", re.compile(
        r"재판(?:이|을|은)?(?:시작|열렸|열리고|중이|진행중|받고있|다니|날짜가?잡혔|기일(?:이)?잡혔)|재판기일(?:이|을)?(?:잡|나왔|왔)|"
        r"공판(?:기일)?(?:이|을)?(?:잡|나왔|왔|열)|첫재판")),
    ("indicted", "trial", re.compile(
        r"(?<!불)기소(?:됐|되었|됨|했|된상태|결정|처분|통지|통보)|재판에(?:넘겨|회부|넘어)|공소제기|공소장(?:이|을)?(?:왔|받)")),
    ("nonindict", "prosecution", re.compile(
        r"불기소(?:처분|결정|통지|통보)?(?:을|이|가|를)?(?:받|났|나왔|됐|되었|통지|통보|왔)|"
        r"혐의없음(?:처분|결정)?(?:을|이|를)?(?:받|났|나왔|됐|되었)|기소유예(?:처분|결정)?(?:을|이|를)?(?:받|났|나왔|됐|되었)")),
    ("prosecution", "prosecution", re.compile(
        r"(?:검찰|검사)(?:청|에게|한테|으로|로|에)[^,.?!]{0,6}?(?:넘어갔|넘겼|넘어간|넘겨졌|송치|보내졌|보냈|이송|갔다고|갔대|갔어|갔는데)|"
        r"(?<!불)송치(?:됐|되었|됨|했|된|결정|통지|통보)|사건이검찰")),
]

_NOTES = {
    "prosecution": "사용자가 사건이 경찰에서 검찰로 넘어갔다(송치)고 말했다. 고소·신고 방법은 이미 지난 일이니 다시 설명하지 않는다. "
                   "검찰 단계 안내: 검사가 조사 후 기소·불기소를 정한다는 것, 검찰 조사·출석 대응, 담당 검사·사건번호 확인, 추가 증거 제출, 결과 통지를 기다리는 것.",
    "nonreferral": "사용자가 경찰에서 불송치 결정 통지를 받았다고 확인됐다. 고소 방법은 다시 설명하지 않고, 이의신청 절차와 기한(조회된 조문에 있을 때만)을 안내한다.",
    "indicted": "사용자가 검찰이 기소해 재판에 넘겨졌다고 말했다. 고소·수사 절차는 되풀이하지 않는다. 재판에서 피해자가 할 수 있는 일(배상명령, 피해자 진술, 탄원서)을 안내한다.",
    "nonindict": "사용자가 검사에게서 불기소 처분을 받았다고 말했다. 항고(공소청법)와 재정신청 등 다음 선택을 기한과 함께 안내한다. 고소 방법은 다시 설명하지 않는다.",
    "trial": "사용자가 재판이 시작됐거나 재판 중이라고 말했다. 고소·수사 절차는 되풀이하지 않고 재판 중 피해자가 할 수 있는 일을 안내한다.",
    "verdict": "사용자가 판결이 났다고 말했다. 수사·고소 절차는 꺼내지 않고 판결문 확인, 돈을 못 받을 때의 강제집행 등 이후 절차를 단계별로 안내한다.",
}
_SUGGEST = {
    "prosecution": ["검찰 조사는 어떻게 진행되나요?", "검사가 결정을 내리면 어떻게 되나요?", "검찰에 추가 증거를 낼 수 있나요?"],
    "nonreferral": ["이의신청은 어떻게 하나요?", "이의신청 기한이 언제까지예요?", "이의신청서는 어떻게 쓰나요?"],
    "indicted": ["재판에서 피해자가 할 수 있는 일은 뭐예요?", "배상명령은 어떻게 신청하나요?", "피해자 진술은 어떻게 하나요?"],
    "nonindict": ["항고는 어떻게 하나요?", "항고 기한이 언제까지예요?", "재정신청은 뭐예요?"],
    "verdict": ["판결 후 돈을 못 받으면 어떻게 하나요?", "강제집행은 어떻게 하나요?", "판결문은 어디서 받나요?"],
}
_SUGGEST["trial"] = _SUGGEST["indicted"]
_SKIP = " 앞 단계(고소·수사)는 이미 지난 것으로 본다."


@dataclass
class Detected:
    kind: str
    stage: str | None  # 새 단계 제안 (없으면 None: 단계는 그대로)
    note: str
    suggestions: list[str]
    short_ask: bool = False  # AI 없이 되묻기만


def _event(text: str) -> tuple[str, str] | None:
    t = _norm(text)
    if "불송치" in t and case_state.notice_status([text]) == case_state.RECEIVED:
        return "nonreferral", "police"
    for clause in _CL.split(t):
        if not clause or _NOT_EVENT.search(clause) or _FRAUD_PROSECUTOR.search(clause):
            continue
        for kind, stage, pat in _EVENTS:
            if pat.search(clause):
                return kind, stage
    return None


def detect(user_texts: list[str], cur_stage: str | None) -> Detected | None:
    cur = ORDER.index(cur_stage) if cur_stage in ORDER else 0
    ev: tuple[str, str] | None = None
    for t in user_texts:
        e = _event(t)
        if e:
            ev = e
    if ev and ORDER.index(ev[1]) > cur:
        kind, stage = ev
        note = _NOTES[kind] + (_SKIP if ORDER.index(stage) - cur > 1 else "")
        return Detected(kind, stage, note, _SUGGEST[kind])
    if ev and ev[0] == "nonreferral" and cur == 1:  # 이미 경찰 단계: 단계는 그대로, 답만 이의신청 쪽으로
        return Detected(ev[0], None, _NOTES[ev[0]], _SUGGEST[ev[0]])
    if cur > 0:
        return None
    f = filing_status(user_texts)
    if f == COMPLAINT:
        return Detected(f, "police", COMPLAINT_NOTE, SUGGEST[f])
    if f == REPORT_ONLY:
        return Detected(f, None, REPORT_ONLY_NOTE, SUGGEST[f])
    if f == AMBIGUOUS:
        return Detected(f, None, AMBIGUOUS_NOTE, SUGGEST[f], short_ask=bool(user_texts) and only_ambiguous_short(user_texts[-1]))
    return None
