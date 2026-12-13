"""결과별 후속 안내 (5주차). POST /followup

수사·재판 결과(불송치, 불기소, 기소, 판결 등)를 고르면 다음에 할 일을 알려준다.
AI 를 부르지 않는다. 설명·할 일은 이 파일에 적힌 글, 기한은 법제처에서 조회한 조문 원문에서
"N일 이내" 같은 글자를 규칙으로 찾아 그 문장과 함께 보여준다(계산·추측 없음).
이 파일을 빼려면: __init__.py 에서 followup_router 를 지우면 된다.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel

from .citation_check import _AGENCY_SUBJECT
from .law_source import Authority, LawSource
from .router import get_law_source
from .schemas import DISCLAIMER, Citation, Deadline, Stage

Outcome = Literal[
    "police_no_referral", "police_suspended", "police_referred",
    "prosecution_no_indict", "indicted", "verdict", "enforcement",
]


@dataclass(frozen=True)
class OutcomeInfo:
    label: str
    stage: Stage  # 이 결과를 받는 단계
    means: str  # 쉬운 말로 무슨 뜻인지
    todo: list[str]
    queries: list[str] = field(default_factory=list)
    deadline_names: dict[str, str] = field(default_factory=dict)  # 조문 → 기한 이름
    docs: list[str] = field(default_factory=list)  # 앱 DocKind 이름
    next_stage: Stage | None = None
    note: str = ""


OUTCOMES: dict[str, OutcomeInfo] = {
    "police_no_referral": OutcomeInfo(
        label="불송치 결정",
        stage="police",
        means="경찰이 사건을 검사에게 넘기지 않고 여기서 끝내기로 했다는 뜻이에요. "
        "고소한 사람은 이의신청을 할 수 있고, 이의신청을 하면 사건이 검사에게 넘어가 다시 살펴봐요.",
        todo=[
            "통지서에 적힌 불송치 이유를 먼저 읽어 보세요.",
            "이유를 반박할 자료(대화 캡처, 입금 내역 등)를 모아 두세요.",
            "이의신청서는 불송치 결정을 한 사법경찰관의 소속 관서의 장에게 내세요(보통 통지서를 보낸 경찰서예요).",
        ],
        queries=["형사소송법 제245조의7"],
        deadline_names={"형사소송법 제245조의7": "이의신청"},
        docs=["objection"],
        next_stage="prosecution",
        note="이의신청 기한이 법에 숫자로 적혀 있지 않으면 표시하지 않아요. 늦기 전에 내는 것이 좋아요.",
    ),
    "police_suspended": OutcomeInfo(
        label="수사중지 결정",
        stage="police",
        means="상대방을 찾지 못하는 등의 이유로 경찰이 수사를 잠시 멈췄다는 뜻이에요. 사건이 끝난 것은 아니에요.",
        todo=[
            "상대방의 새 연락처·계좌 등 단서가 생기면 담당 수사관에게 알려 주세요.",
            "통지서에 적힌 이의제기 방법과 담당 부서를 확인해 두세요.",
            "증거 원본은 계속 지우지 말고 보관하세요.",
        ],
        docs=["statement"],
    ),
    "police_referred": OutcomeInfo(
        label="송치 결정 (검사에게 넘어감)",
        stage="police",
        means="경찰이 수사를 마치고 사건을 검사에게 넘겼다는 뜻이에요. 이제 검사가 재판에 넘길지(기소) 정해요.",
        todo=[
            "통지서에 적힌 사건번호와 담당 검찰(공소청)을 적어 두세요.",
            "더 낼 증거가 있으면 담당 검사실에 진술서와 함께 낼 수 있어요.",
            "처분 결과 통지를 기다리면서 피해 내역을 정리해 두세요.",
        ],
        docs=["statement"],
        next_stage="prosecution",
    ),
    "prosecution_no_indict": OutcomeInfo(
        label="불기소 처분",
        stage="prosecution",
        means="검사가 사건을 재판에 넘기지 않기로 했다는 뜻이에요. 고소한 사람은 항고를 할 수 있고, "
        "항고가 받아들여지지 않으면 법원에 재정신청을 할 수 있어요.",
        todo=[
            "불기소 이유를 알고 싶으면 처분한 곳에 이유를 알려 달라고 청구할 수 있어요.",
            "항고장을 쓸 준비를 하세요. 어디에 내는지는 통지서에 적혀 있어요.",
            "혼자 쓰기 어렵다면 대한법률구조공단(132)에 무료 상담을 받아 보세요.",
        ],
        queries=["공소청법 제57조", "형사소송법 제260조", "형사소송법 제259조"],
        deadline_names={"공소청법 제57조": "항고", "형사소송법 제260조": "재정신청"},
        docs=["statement"],
    ),
    "indicted": OutcomeInfo(
        label="기소 (재판 시작)",
        stage="prosecution",
        means="검사가 상대방을 재판에 넘겼다는 뜻이에요. 피해자는 재판에서 피해금을 함께 돌려 달라고 "
        "배상명령을 신청할 수 있고, 판사에게 탄원서를 낼 수 있어요.",
        todo=[
            "대한민국 법원 '나의 사건검색'에서 사건번호로 재판 날짜를 확인하세요.",
            "배상명령 신청서를 써서 내세요(추천). 앱의 '서류 작성'에서 초안을 만들 수 있고, 신청할 수 있는 때가 정해져 있어요.",
            "피해와 마음을 적은 탄원서를 준비할 수 있어요.",
        ],
        queries=["소송촉진 등에 관한 특례법 제26조", "소송촉진 등에 관한 특례법 제25조", "형사소송법 제294조의2"],
        deadline_names={"소송촉진 등에 관한 특례법 제26조": "배상명령 신청"},
        docs=["restitution", "plea"],
        next_stage="trial",
    ),
    "verdict": OutcomeInfo(
        label="판결 선고",
        stage="trial",
        means="1심 재판에서 판결이 나왔다는 뜻이에요. 피해자는 직접 항소할 수 없지만, "
        "결과가 납득되지 않으면 검사에게 항소해 달라고 의견을 낼 수 있어요.",
        todo=[
            "판결문을 받아 배상명령이 받아들여졌는지 확인하세요.",
            "배상명령이 나왔다면 그 판결로 강제집행을 신청할 수 있는지 알아보세요.",
            "배상명령이 안 됐거나 일부만 됐다면 민사소송을 따로 할 수 있어요. 대한법률구조공단(132)에 물어보세요.",
        ],
        queries=["소송촉진 등에 관한 특례법 제34조", "형사소송법 제358조"],
        deadline_names={"형사소송법 제358조": "항소 기간 (검사·피고인이 내는 기간, 참고)"},
        next_stage="afterVerdict",
    ),
    "enforcement": OutcomeInfo(
        label="상대가 돈을 안 줄 때 (강제집행)",
        stage="afterVerdict",
        means="판결이나 배상명령이 나왔는데도 상대가 돈을 안 줄 때, 법원을 통해 상대 재산에서 직접 받아 내는 절차예요. "
        "변호사 없이 본인이 신청할 수 있고, 단계마다 법원이 정한 서류를 내요.",
        todo=[
            "첫째, 집행 서류 준비: 배상명령이 붙은 유죄판결이 확정되면, 재판을 한 법원에서 판결 정본과 확정증명원·송달증명원을 받고 집행문 부여를 신청하세요.",
            "둘째, 상대 재산 찾기: 상대 재산을 모르면 법원에 재산명시(재산 목록 내게 하기)와 재산조회를 신청하세요.",
            "셋째, 압류 신청: 예금·월급 같은 채권은 채권압류·추심명령을, 부동산은 강제경매를 신청하세요.",
        ],
        queries=[
            "소송촉진 등에 관한 특례법 제34조",
            "민사집행법 제28조",
            "민사집행법 제61조",
            "민사집행법 제74조",
            "민사집행법 제223조",
            "민사집행법 제78조",
        ],
        note="서류·수수료·서식은 법원 민원실(집행관사무소)에서 확인하세요. 아래 근거 조문이 안 나온 단계는 조문을 붙이지 못한 것이니 민원실에 물어보세요.",
    ),
}

_SENT_SPLIT = re.compile(r"(?<=다\.)\s+|\n+")
_PERIOD = re.compile(r"\d+\s*(?:일|개월|월|년)\s*(?:이내|내|안에|이 지나|을 경과|로 한다)?")


# 기한 이름 → 그 문장에 꼭 있어야 하는 말. 같은 조문 안의 다른 기간(예: 다른 절차의 6개월)을 섞지 않으려고.
_ACTION_WORD = {"이의신청": "이의신청", "항고": "항고", "재정신청": "재정신청", "배상명령 신청": "배상", "항소": "항소"}


def find_deadlines(a: Authority, name: str) -> list[tuple[str, str]]:
    """조문 원문에서 그 절차(name)의 기간이 든 문장 하나를 찾는다. 기관이 지킬 기한 문장은 뺀다. (value, 문장)
    "이내"가 붙은 기간을 먼저 고른다(예: "3개월 이내에 하여야 한다")."""
    word = _ACTION_WORD.get(name.split(" (")[0], name.split()[0])
    found: list[tuple[str, str]] = []
    for sent in _SENT_SPLIT.split(a.text):
        sent = sent.strip()
        if not sent or _AGENCY_SUBJECT.search(sent) or word not in sent.replace(" ", ""):
            continue
        m = _PERIOD.search(sent)
        if m and re.search(r"(?:일|개월|년)", m.group(0)):
            found.append((m.group(0).strip(), sent))
    found.sort(key=lambda x: "이내" not in x[0])
    return found[:1]


class FollowupRequest(BaseModel):
    outcome: Outcome


class FollowupResponse(BaseModel):
    outcome: Outcome
    label: str
    means: str
    todo: list[str]
    deadlines: list[Deadline]
    citations: list[Citation]
    docs: list[str]
    next_stage: Stage | None
    note: str
    lookup_failed: bool
    disclaimer: str = DISCLAIMER


router = APIRouter(tags=["followup"])


@router.post("/followup", response_model=FollowupResponse)
async def followup(req: FollowupRequest, laws: LawSource = Depends(get_law_source)) -> FollowupResponse:
    return await build_followup(req.outcome, laws)


async def build_followup(outcome: str, laws: LawSource) -> FollowupResponse:
    info = OUTCOMES[outcome]
    deadlines: list[Deadline] = []
    citations: list[Citation] = []
    failed = False
    for q in info.queries:
        try:
            found = await laws.search(q, limit=1)
        except Exception:  # 조회 실패는 숨기지 않고 알린다
            failed = True
            continue
        for a in found[:1]:
            name = info.deadline_names.get(q)
            quote = ""
            if name:
                for value, sent in find_deadlines(a, name):
                    deadlines.append(Deadline(name=name, value=value, source_id=a.id))
                    quote = quote or sent
            if not quote:
                quote = _SENT_SPLIT.split(a.text.strip())[0][:200]
            citations.append(Citation(id=a.id, title=a.title, quote=quote, url=a.url))
    return FollowupResponse(
        outcome=outcome,
        label=info.label,
        means=info.means,
        todo=info.todo,
        deadlines=deadlines,
        citations=citations,
        docs=info.docs,
        next_stage=info.next_stage,
        note=info.note,
        lookup_failed=failed,
    )
