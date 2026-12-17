"""사건 상태 판단 (12/16). 답변·할 일·기한·서류 추천·질문 답변이 모두 이 판단 하나를 같이 쓴다.

1) 불송치 통지: 받음 / 받지 않음 / 확인 불가.  "불송치"라는 낱말이 있는지가 아니라,
   문장을 절로 나눠 부정·가정·예정·다른 사건을 가려낸 뒤 마지막으로 분명하게 말한 것을 따른다.
2) 민사 손해배상 소송: 없음 / 준비 중 / 같은 피해로 진행 중 / 다른 피해로 진행 중 / 불명확.
   배상명령은 같은 피해의 손해배상청구가 법원에 계속 중이면 신청할 수 없다(소송촉진법 제26조).

규칙이 먼저고, 접수 AI 의 판단은 '더 조심하는 쪽'으로만 반영한다.
"""
from __future__ import annotations

import re
from dataclasses import dataclass

from . import doc_reco

# ---------------------------------------------------------------- 불송치 통지

RECEIVED, NOT_RECEIVED, UNKNOWN = "received", "not_received", "unknown"

NOTICE_QUESTION = "이 사건으로 경찰에게서 '불송치 결정' 통지를 실제로 받으셨나요? 받으셨다면 받은 날짜도 알려 주세요."

_SENTENCE = re.compile(r"(?<=[.!?。])\s+|\n+")
_CLAUSE = re.compile(r"(?<=는데)\s*|(?<=은데)\s*|(?<=지만)\s*|(?<=다가)\s*|,\s*|\s+(?:그런데|그러다|그리고|하지만)\s+")
_TOPIC = re.compile(r"불송치")
# 무엇을 받았는지 말하지 않은 "못 받았는데 오늘 받았어요" → 통지 이야기일 수 있어 확인을 청한다
_BARE_GOT = re.compile(r"(?:못|안)\s*받았는데.{0,20}받았")
_OTHER_CASE = re.compile(r"(?:다른|별개의?|지난번?|예전|이전)\s*(?:사기\s*)?(?:사건|건)|다른\s*(?:일|피해)")
_THIS_CASE = re.compile(r"이번|이\s*사건")
_UNSURE = re.compile(r"모르겠|헷갈|잘\s*모르|확실(?:하지|치)\s*않|인지|는지|은지|건지|받았나요|받은\s*(?:건가|걸까)|맞나요")
_HYPOTHETICAL = re.compile(r"될까|할까|나올까|되면|된다면|받으면|받는다면|나오면|나온다면|오면|온다면|뜨면|걱정|우려|만약|혹시|수도|같아서")
_FUTURE = re.compile(r"예정|받을|올\s*(?:거|것)|나올|될\s*(?:거|것)|기다리|곧")
_NEGATED = re.compile(
    r"(?:못|안)\s*(?:받|왔|나왔|됐|되었)|받(?:은|아\s*본)\s*(?:적|게|건|것)?(?:이|은|도)?\s*(?:없|아니)|받지(?:는|도)?\s*(?:않|못)|"
    r"오지(?:는|도)?\s*않|나오지(?:는|도)?\s*않|되지(?:는|도)?\s*않|온\s*(?:적|게|건)(?:이|은|도)?\s*(?:없|아니)|"
    r"나온\s*(?:적|게|건|것)(?:이|은|도)?\s*(?:없|아니)|(?:결과|통지|소식|연락)(?:가|는|도|를)?\s*(?:아직\s*)?없|아직|"
    r"(?:불송치|결정|통지)(?:는|은|이|가)?\s*아니|전이에요|전입니다")
_GOT = re.compile(r"받았|받은\s*상태|받아\s*(?:봤|보았)|통지받았|왔어|왔습니다|왔네|날아왔|도착했|"
                  r"나왔어|나왔습니다|나왔네|나왔대|났어|났습니다|났대|됐어|됐습니다|됐대|되었|당했|처리됐|처리되었")


def _clause_status(c: str) -> str | None:
    if _UNSURE.search(c):
        return UNKNOWN
    if _HYPOTHETICAL.search(c) or _FUTURE.search(c) or _NEGATED.search(c):
        return NOT_RECEIVED
    if _GOT.search(c):
        return RECEIVED
    return None


def notice_status(texts: list[str], event: str = "none", stage: str = "police", ai: str = "") -> str:
    """texts: 사용자가 쓴 글을 오래된 것부터. event='notice' 는 앱의 '통지서를 받았어요' 버튼."""
    status: str | None = None
    topic = False
    for text in texts:
        for sent in _SENTENCE.split(text or ""):
            if not sent.strip():
                continue
            if _OTHER_CASE.search(sent) and not _THIS_CASE.search(sent):
                if _TOPIC.search(sent) and status is None:
                    status = UNKNOWN  # 다른 사건 이야기는 이 사건의 통지가 아니다
                continue
            here = bool(_TOPIC.search(sent))
            if not here and not topic:
                continue
            topic = True
            for c in _CLAUSE.split(sent):
                s = _clause_status(c)
                # 불송치를 말하지 않는 뒤 문장의 '아직'·가정은 통지 여부를 뒤집지 않는다
                if s is None or (not here and s != RECEIVED and status == RECEIVED and not re.search(r"통지|결정", c)):
                    continue
                if not here and s == RECEIVED and re.search(r"돈|환불|답장|연락|문자|전화|접수증|송치\s*(?:됐|되)", c):
                    continue
                status = s
    if status is None:
        said = " ".join(t or "" for t in texts)
        if event == "notice" and stage == "police" and not re.search(r"(?<!불)송치|수사\s*중지|불기소", said):
            status = RECEIVED
        elif topic or (stage == "police" and _BARE_GOT.search(said)):
            status = UNKNOWN
        else:
            status = NOT_RECEIVED
    if status == RECEIVED and ai == NOT_RECEIVED and event != "notice":
        return UNKNOWN
    return status


def should_ask_notice(status: str, texts: list[str]) -> bool:
    return status == UNKNOWN and any(_TOPIC.search(t or "") or _BARE_GOT.search(t or "") for t in texts)


# ---------------------------------------------------------------- 민사 손해배상 소송

NONE, NOT_FILED, SAME, OTHER, UNCLEAR = "none", "not_filed", "same_pending", "other_pending", "unclear"

SAME_DAMAGE_QUESTION = "진행 중인 민사소송이 이 사기와 같은 피해(같은 돈)를 돌려 달라는 소송인가요?"

_SUIT = re.compile(r"민사|손해\s*배상\s*(?:청구|소송)|손배|소액\s*(?:심판|소송)|대여금|지급\s*명령|반환\s*(?:청구|소송)|소송")
_CRIMINAL_ONLY_SUIT = re.compile(r"형사\s*소송")
_SUIT_NOT_FILED = re.compile(
    r"준비|하려|할까|할\s*(?:생각|예정|거|것|수)|하고\s*싶|고민|알아보|예정|아직|하기\s*전|넣기\s*전|"
    r"(?:안|못)\s*(?:했|하|넣|걸|냈)|하지(?:는|도)?\s*않|한\s*적(?:이|은)?\s*없|건\s*없|(?:소송|민사)(?:은|는|도)?\s*없|취하|하면|해야")
_SUIT_UNSURE = re.compile(r"모르겠|헷갈|인지|는지|건지")
_SUIT_OTHER = re.compile(r"다른\s*(?:피해|사건|일|건|사람|문제|돈|소송)|별개|관계\s*없|상관\s*없|무관|이혼|교통\s*사고|층간")
_SUIT_PENDING = re.compile(r"진행|중이|중인|중에|하고\s*있|걸었|걸어|걸고|제기했|제기한|냈|낸\s*상태|계속|넣었|넣은|넣어|신청했|신청한|신청해|청구했|청구한|청구해|접수|제기해|해\s*(?:둔|뒀|두었|놓|놨)|들어가|걸려|재판\s*받|다투")
_SUIT_SAME = re.compile(r"같은|동일|이\s*(?:사기|사건|피해|돈)|그\s*(?:사기|사건|피해|돈)|그걸로|이걸로|사기당한\s*돈|피해금|피해액")
_SUIT_ENDED = re.compile(r"취하했|끝났|끝난|종결|확정됐|확정되")


def civil_status(texts: list[str], ai: str = "") -> str:
    status = NONE
    for text in texts:
        for sent in _SENTENCE.split(text or ""):
            for c in _CLAUSE.split(sent):
                if not _SUIT.search(c) or (_CRIMINAL_ONLY_SUIT.search(c) and "민사" not in c):
                    continue
                if _SUIT_UNSURE.search(c):
                    s = UNCLEAR
                elif _SUIT_OTHER.search(sent):
                    s = OTHER if not _SUIT_NOT_FILED.search(c) else NOT_FILED
                elif _SUIT_NOT_FILED.search(c) or _SUIT_ENDED.search(c):
                    s = NOT_FILED
                elif _SUIT_PENDING.search(c):
                    s = SAME if _SUIT_SAME.search(sent) else UNCLEAR
                else:
                    continue
                # '같은 피해로 진행 중'이라고 한 번 말한 뒤의 애매한 언급은 그 판단을 풀지 않는다
                if status == SAME and s == UNCLEAR:
                    continue
                status = s
    if ai == SAME:
        if status == UNCLEAR:
            return SAME
        if status in (NONE, NOT_FILED, OTHER):
            return UNCLEAR
    return status


_CIVIL_TRIAL = re.compile(r"민사")
_CRIMINAL = re.compile(r"형사|고소|기소|공소|피고인|검사|검찰|경찰")
_CRIMINAL_DENIED = re.compile(
    r"(?:형사\s*)?(?:고소|신고|형사(?:\s*(?:재판|절차|사건))?)(?:는|은|도|를)?\s*(?:따로\s*)?(?:안\s*했|하지(?:는|도)?\s*않|한\s*적(?:이|은)?\s*없|없|아니)|"
    r"민사(?:만|뿐)")


def infer_procedure(texts: list[str], given: str | None, civil: str) -> str | None:
    """앱이 알려 준 절차가 없을 때, 사용자가 분명히 말한 절차. 민사라는 낱말만으로 정하지 않는다."""
    if given:
        return given
    said = " ".join(t or "" for t in texts)
    rest = _CRIMINAL_DENIED.sub(" ", said)
    if _CRIMINAL.search(rest):
        return "criminal"
    if _CIVIL_TRIAL.search(said) and civil in (SAME, UNCLEAR, OTHER):
        return "civil"
    return None


# ---------------------------------------------------------------- 서류 추천 상태

RECOMMEND, HOLD, UNAVAILABLE = "recommend", "hold", "unavailable"

DOC_NAMES = {"plea": "엄벌 탄원서", "restitution": "배상명령 신청서", "statement": "진술서(피해 경위서)", "objection": "이의신청서"}
RESTITUTION_SAME = ("같은 피해로 민사 손해배상 소송이 법원에 진행 중이면 배상명령은 신청할 수 없어요. "
                    "진행 중인 민사소송에서 배상을 구하시고, 자세한 것은 법원 민원실이나 대한법률구조공단(132)에 확인하세요.")
RESTITUTION_UNCLEAR = ("같은 피해로 민사 손해배상 소송이 진행 중이면 배상명령은 신청할 수 없어요. "
                       "진행 중인 소송이 같은 피해에 대한 것인지 먼저 확인해 주세요.")
HOLD_NOTE = "민사(돈 돌려받는 소송)인지 형사(고소·형사재판)인지에 따라 필요한 서류가 달라요. 진행 절차를 먼저 확인해 주세요."
CIVIL_NOTE = ("민사 절차에는 이 앱이 만드는 서류 초안이 없어요. 진행 중인 법원의 안내를 따르고, "
              "대한법률구조공단(132)에서 무료 상담을 받을 수 있어요.")


@dataclass(frozen=True)
class DocDecision:
    state: str
    kinds: list[str]
    note: str
    procedure: str | None
    blocked: dict[str, str]

    @property
    def hint(self) -> str | None:
        """서류 이름만. 추천할 때가 아니면 비운다 (설명 문장은 note 로 따로 간다)."""
        return "·".join(DOC_NAMES[k] for k in self.kinds) if self.state == RECOMMEND else None


def restitution_block(civil: str) -> str | None:
    return {SAME: RESTITUTION_SAME, UNCLEAR: RESTITUTION_UNCLEAR}.get(civil)


def decide_docs(ftype: str | None, stage: str, notice: str, procedure: str | None, civil: str) -> DocDecision:
    blocked: dict[str, str] = {}
    why = restitution_block(civil)
    if why:
        blocked["restitution"] = why
    kinds, ask = doc_reco.recommend(ftype, stage, notice == RECEIVED, procedure)
    if ask:
        return DocDecision(HOLD, [], HOLD_NOTE, procedure, blocked)
    kept = [k for k in kinds if k not in blocked]
    if not kept:
        # 민사만 진행 중이면 배상명령 이야기 대신 민사 안내를 보여준다
        return DocDecision(UNAVAILABLE, [], CIVIL_NOTE if procedure == "civil" else (why or CIVIL_NOTE), procedure, blocked)
    return DocDecision(RECOMMEND, kept, why if why and "restitution" in kinds else "", procedure, blocked)
