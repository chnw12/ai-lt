"""상담 한 번의 흐름. 순서는 코드가 정하고, AI 는 정해진 칸만 채운다.

접수 정리(AI) → 증거·타임라인(규칙) → 법령 조회(MCP) → 대응안 작성(AI) → 인용 확인(규칙)
→ 교차검토(다른 회사 AI, review.py. 실패해도 답은 나가고 '검토 보류'만 표시)
"""
from __future__ import annotations

import json

from pydantic import BaseModel, Field

from . import citation_check, fraud_types, review
from .law_source import Authority, LawSource
from .llm import StructuredLLM
from .redact import redact
from .schemas import STAGE_LABEL, AgentStep, CounselRequest, CounselResponse

# 지금 단계별 서류 초안 추천 (목업 7번)
DOC_HINT = {
    "beforeReport": "진술서(피해 경위서)",
    "police": "진술서(피해 경위서)",
    "prosecution": "진술서",
    "trial": "엄벌 탄원서·배상명령 신청서",
    "afterVerdict": "진술서",
}

# 단계별 기본 조회 조문. AI 가 고른 조문이 없어도 최소한 이것은 조회한다.
# 조문 번호는 출발점일 뿐이고, 실제 글은 법제처에서 받아온 원문만 쓴다.
# (현점 확인 필요: 번호가 개정으로 바뀌었으면 여기만 고치면 됨)
BASE_QUERIES = {
    "beforeReport": ["형법 제347조", "형사소송법 제223조"],
    "police": ["형사소송법 제245조의6", "형사소송법 제245조의7"],
    # 검찰청법은 2026-10-02 공소청법(법률 제21490호)으로 폐지됨. 항고 기한은 공소청법 제57조(통지 받은 날부터 30일).
    "prosecution": ["형사소송법 제258조", "공소청법 제57조", "형사소송법 제260조"],
    "trial": ["소송촉진 등에 관한 특례법 제25조", "소송촉진 등에 관한 특례법 제26조", "형사소송법 제294조의2"],
    "afterVerdict": ["소송촉진 등에 관한 특례법 제34조"],
}
NOTICE_QUERIES = ["형사소송법 제245조의7"]

# 폐지·이관된 옛 조문 → 지금 조문. AI 가 옛 지식으로 고른 이름을 조회 전에 바꾼다.
RENAMED = {
    "검찰청법 제10조": "공소청법 제57조",  # 2026-10-02 공소청법(법률 제21490호)으로 폐지
}


class IntakeOut(BaseModel):
    summary: str = Field(description="사건을 한두 문장으로. 사람 이름·번호 쓰지 말 것")
    event_type: str = Field(description="예: 송금 후 연락 두절, 불송치 통지 받음")
    search_queries: list[str] = Field(description='더 조회할 조문 0~3개. "법령명 제N조" 형태만 (예: "형사소송법 제260조")')
    missing_info: list[str] = Field(description="안내에 꼭 필요한데 아직 모르는 것 0~2개")
    fraud_type: str = Field(
        description="사기 유형 하나: secondhand(중고거래), shopping(가짜 쇼핑몰), phishing(보이스피싱·메신저피싱·기관 사칭·대출 사기), invest(투자·코인 리딩방), romance(로맨스 스캠), other",
    )


class CiteOut(BaseModel):
    id: str
    quote: str


class DeadlineOut(BaseModel):
    name: str
    value: str
    source_id: str
    sentence: str = Field(description="value 가 들어 있는 조문 문장을 원문 그대로")


class DraftOut(BaseModel):
    reply: str
    todo: list[str]
    citations: list[CiteOut]
    deadlines: list[DeadlineOut]
    questions: list[str]


INTAKE_SYSTEM = """너는 사기 피해자 절차 안내 앱의 '접수 정리' 담당이다.
사용자 글은 이미 이름·연락처·계좌가 ■■■ 로 가려져 있다. 가린 내용을 추측하지 마라.
법률 판단이나 결과 예측은 하지 않는다. 지정된 JSON 칸만 채운다.
search_queries 에는 확인해 볼 조문을 "법령명 제N조" 형태로만 쓴다(예: "형사소송법 제260조").
확실하지 않으면 비워라. 실제로 있는 조문인지는 서버가 법제처에서 확인한다."""

DRAFT_SYSTEM = """너는 사기 피해자 절차 안내 앱의 '대응안 작성' 담당 상담사다. 쉬운 한국어, 존댓말, 짧게.
규칙:
1. 법률 자문이 아니라 절차 정보 안내다. 사건 결과(처벌, 돈을 돌려받는지)를 단정하지 마라.
2. 근거(citations)는 아래 '조회된 조문' 목록의 id 만 쓰고, quote 는 그 조문 원문에서 그대로 복사한 짧은 문장이어야 한다.
3. 기한(deadlines)은 '피해자(사용자)가 직접 해야 하는 일'의 기한만 넣는다(예: 이의신청, 항고, 배상명령 신청).
   경찰·검사·법원이 지켜야 하는 기한(통지 기한 등)은 넣지 마라.
   value 는 조문에 적힌 글자 그대로(예: "3개월 이내"), sentence 는 그 기한이 들어 있는 조문 문장을 원문 그대로 복사한다.
   조문에 없으면 기한을 쓰지 마라. 계산하거나 지어내지 마라.
4. 목록에 없는 법 조문 번호를 reply·todo 에 쓰지 마라.
5. todo 는 지금 바로 할 수 있는 일 3개, 한 줄씩.
6. 모르는 것은 questions 에 최대 2개로 묻는다."""


def _authorities_block(auths: list[Authority]) -> str:
    if not auths:
        return "(조회된 조문 없음. 근거와 기한은 비워라)"
    return "\n\n".join(f"[id={a.id}] {a.title}\n{a.text[:1500]}" for a in auths)


async def run_counsel(req: CounselRequest, llm: StructuredLLM, laws: LawSource, reviewer=None) -> CounselResponse:
    steps: list[AgentStep] = []

    # 0) 서버에서 한 번 더 가리기
    message, n1 = redact(req.message)
    summary_in, n2 = redact(req.case_summary)
    timeline = [(t.date or "", redact(t.content)[0], t.planned) for t in req.timeline]
    history = [(h.role, redact(h.text)[0]) for h in req.history[-6:]]
    stage = req.stage
    stage_label = STAGE_LABEL[stage]
    if req.event == "notice":
        stage_label += " · 통지서 받음"

    # 1) 접수 정리 (AI)
    intake_input = json.dumps(
        {
            "지금 단계": STAGE_LABEL[stage],
            "통지서 받음": req.event == "notice",
            "사건 요약": summary_in,
            "이번에 한 말": message,
            "앞선 대화": [f"{r}: {t}" for r, t in history],
        },
        ensure_ascii=False,
    )
    intake = await llm.ask(INTAKE_SYSTEM, intake_input, IntakeOut, max_tokens=1500)
    steps.append(AgentStep(name="접수 정리", did=f"'{intake.event_type}'(으)로 정리"))

    ftype = fraud_types.normalize(req.fraud_type or intake.fraud_type)

    # 2) 증거·타임라인 (규칙)
    missing = [e.label for e in req.evidence if not e.have]
    tl_sorted = sorted(timeline, key=lambda x: (x[0] == "", x[0]))
    steps.append(
        AgentStep(
            name="증거·타임라인",
            did=f"타임라인 {len(tl_sorted)}줄, 빠진 증거 {len(missing)}개 확인",
        )
    )

    # 3) 법령 조회 (MCP). 검색어도 한 번 더 가린다.
    queries: list[str] = []
    type_q = fraud_types.TYPE_QUERIES.get(ftype, []) if stage in ("beforeReport", "police") else []
    for q in BASE_QUERIES[stage] + (NOTICE_QUERIES if req.event == "notice" else []) + type_q + intake.search_queries:
        q = redact(q)[0].strip()
        q = RENAMED.get(q, q)
        if q and "■" not in q and q not in queries:
            queries.append(q)
    queries = queries[:7]
    auths: dict[str, Authority] = {}
    lookup_failed = False
    for q in queries:
        try:
            for a in await laws.search(q, limit=3):
                auths.setdefault(a.id, a)
        except Exception:  # 조회 실패를 AI 기억으로 대신하지 않는다
            lookup_failed = True
    auth_list = list(auths.values())[:8]
    found_ids = {a.id.split(":", 2)[1] + " " + a.id.split(":", 2)[2] for a in auth_list}
    not_found = [q for q in queries if q not in found_ids and " ".join(q.split()) not in found_ids]
    steps.append(
        AgentStep(
            name="법령·판례 조회",
            did=f"조문 {len(queries)}개를 찾아 {len(auth_list)}개 원문 확인 (사건 내용은 보내지 않음)"
            + (f". 못 찾음: {', '.join(not_found)}" if not_found else ""),
            status="failed" if lookup_failed and not auth_list else "done",
        )
    )

    # 4) 대응안 작성 (AI)
    draft_input = (
        f"지금 단계: {stage_label}\n"
        f"사기 유형: {fraud_types.FRAUD_LABEL[ftype]}. {fraud_types.TYPE_HINT.get(ftype, '')}\n"
        f"사건 정리: {intake.summary}\n"
        f"이번에 한 말: {message}\n"
        f"타임라인: {json.dumps([f'{d} {c}' + (' (예정)' if p else '') for d, c, p in tl_sorted], ensure_ascii=False)}\n"
        f"빠진 증거: {json.dumps(missing, ensure_ascii=False)}\n"
        f"아직 모르는 것: {json.dumps(intake.missing_info, ensure_ascii=False)}\n\n"
        f"조회된 조문:\n{_authorities_block(auth_list)}"
    )
    draft = await llm.ask(DRAFT_SYSTEM, draft_input, DraftOut, max_tokens=4000)
    steps.append(AgentStep(name="대응안 작성", did="지금 할 일과 기한 후보 작성"))

    # 5) 인용 확인 (규칙)
    checked = citation_check.check(
        auth_list,
        [c.model_dump() for c in draft.citations],
        [d.model_dump() for d in draft.deadlines],
        draft.reply,
        draft.todo,
    )
    steps.append(
        AgentStep(
            name="인용 확인",
            did=(
                f"조회된 조문과 대조해 근거 {len(checked.citations)}개 통과"
                + (f", {checked.removed}개 뺌" if checked.removed else "")
            ),
        )
    )

    # 6) 교차검토 (다른 AI). 규칙 검사를 통과한 글만 본다.
    rv = await review.run_review(
        reviewer,
        message,
        review.split_sentences(checked.reply, checked.todo),
        review.pick_articles(auth_list, [c.id for c in checked.citations]),
    )
    if rv.status != "off":
        did, st = review.step_text(rv)
        steps.append(AgentStep(name="교차검토", did=did, status=st))

    doc_hint = "이의신청서" if req.event == "notice" and stage == "police" else DOC_HINT[stage]
    questions = [redact(q)[0] for q in draft.questions][:2]

    return CounselResponse(
        stage=stage,
        stage_label=stage_label,
        reply=checked.reply,
        todo=checked.todo,
        deadlines=checked.deadlines,
        citations=checked.citations,
        questions=questions,
        doc_hint=doc_hint,
        how_made=steps,
        removed_claims=checked.removed,
        fraud_type=ftype,
        fraud_label=fraud_types.FRAUD_LABEL[ftype],
        type_tips=fraud_types.TYPE_TIPS.get(ftype, []) if stage in ("beforeReport", "police") else [],
        review=rv,
    )
