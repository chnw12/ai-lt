"""상담 한 번의 흐름. 순서는 코드가 정하고, AI 는 정해진 칸만 채운다.

접수 정리(AI) → 증거·타임라인(규칙) → 법령 조회(MCP) → 대응안 작성(AI) → 인용 확인(규칙)
→ 교차검토(다른 회사 AI, review.py. 실패해도 답은 나가고 '검토 보류'만 표시)
"""
from __future__ import annotations

import asyncio
import json
import logging
import re

from pydantic import BaseModel, Field

from . import case_state, citation_check, consistency, fraud_types, korean, review, rules, verify
from .korean import KOREAN_ONLY
from .law_source import Authority, LawSource, normalize_query
from . import llm as llm_time
from .llm import StructuredLLM
from .redact import redact
from .schemas import STAGE_LABEL, AgentStep, CounselRequest, CounselResponse, Deadline, DocAdvice

log = logging.getLogger("counsel.pipeline")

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

# 진행 단계별로 답의 초점을 다르게 한다 (12/11). 사실이 아니라 '무엇을 먼저 안내할지'만 정한다.
STAGE_GUIDE = {
    "beforeReport": "아직 신고·고소 전이다. 급한 것(증거 보존, 신고. 전화·사칭 사기라면 지급정지)을 먼저, 그다음 고소장·신고 방법을 안내한다.",
    "police": "경찰 수사 중이다. 수사에 협조하는 방법(추가 증거 내기, 진행 확인)과 결정이 나왔을 때 다음 선택(이의신청 등)을 안내한다. 이미 한 신고는 다시 하라고 하지 않는다.",
    "prosecution": "검찰 단계다. 검사의 처분(기소·불기소)에 따라 갈리는 다음 절차(항고, 재정신청, 재판 준비)를 안내하고, 기한이 짧은 것을 먼저 말한다.",
    "trial": "재판 중이다. 피해자가 재판에서 할 수 있는 일(배상명령 신청, 피해자 진술, 탄원서)을 먼저 안내한다. 배상명령은 '배상명령 신청서를 써서 내는 것'을 추천 방법으로 먼저 설명하고(앱의 서류 작성에서 신청서 초안을 만들 수 있다고 알려 준다), 증인 등으로 법정에 나갔을 때 말로 신청하는 방법은 조문에 있을 때만 부가 설명으로 한 문장 덧붙인다. 이미 끝난 수사 절차는 되풀이하지 않는다.",
    "afterVerdict": "판결이 난 뒤다. 판결문 확인, 상대가 돈을 안 줄 때(강제집행) 같은 이후 절차를 직접 단계별로 안내한다. 수사·고소 절차는 꺼내지 않는다.",
}

# 폐지·이관된 옛 조문 → 지금 조문. AI 가 옛 지식으로 고른 이름을 조회 전에 바꾼다.
RENAMED = {
    "검찰청법 제10조": "공소청법 제57조",  # 2026-10-02 공소청법(법률 제21490호)으로 폐지
}


class IntakeOut(BaseModel):
    summary: str = Field(description="사건을 한두 문장으로. 사람 이름·번호 쓰지 말 것")
    event_type: str = Field(description="예: 송금 후 연락 두절, 불송치 통지 받음")
    search_queries: list[str] = Field(description='더 조회할 조문 0~3개. "법령명 제N조" 형태만 (예: "형사소송법 제260조")')
    missing_info: list[str] = Field(description="안내에 꼭 필요한데 아직 모르는 것 0~2개")
    fraud_type: str = Field(description="사기 유형 키 하나 (목록은 입력에 있음). 어디에도 안 맞으면 other")
    sub_label: str = Field(description="other 일 때만: 세부 유형 이름 (예: 명의도용 대출). 아니면 빈 글")
    sub_tips: list[str] = Field(description="other 일 때만: 그 유형에서 피해자가 먼저 할 일 2~3개, 한 줄씩. 기한 숫자·조문 번호 쓰지 말 것. 아니면 빈 목록")
    notice_status: str = Field(default="", description="이 사건의 경찰 불송치 통지: received(실제로 받았다고 말함) / not_received(받지 않음·예정·걱정·가정) / unknown(알 수 없음, 다른 사건 이야기)")
    civil_suit: str = Field(default="", description="민사 손해배상 소송: none(언급 없음) / not_filed(준비 중·아직 안 함) / same_pending(이 사기와 같은 피해로 법원에 진행 중) / other_pending(다른 피해로 진행 중) / unclear(진행 여부나 같은 피해인지 모름)")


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
fraud_type 은 입력의 '유형 목록' 키 중 하나. 어디에도 안 맞으면 other 로 하고 sub_label·sub_tips 를 채운다.
summary 에는 '앞선 대화'에서 사용자가 이미 한 일(예: 배상명령 신청함)과 사용자가 묻는 것(예: 상대가 돈을 안 주면)을 꼭 적는다.
사용자가 돈을 안 주는 상대에 대한 다음 절차를 물으면 search_queries 에 "소송촉진 등에 관한 특례법 제34조", "민사집행법 제24조"를 포함한다.
확실하지 않으면 비워라. 실제로 있는 조문인지는 서버가 법제처에서 확인한다.""" + KOREAN_ONLY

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
6. 모르는 것은 questions 에 최대 2개로 묻는다.
7. 사용자가 질문하면(예: 상대가 돈을 안 주면 어떻게 하나) reply 첫머리에 그 질문의 답이 되는 절차를 쓴다. 조회된 조문에 없는 절차는 단정하지 말고 "법원 민원실에 확인하세요"로 안내한다.
   상대가 돈을 안 줄 때(강제집행)는 reply 에 "화면의 '상대가 돈을 안 줄 때' 안내 버튼에서 단계별 절차와 조문을 볼 수 있어요"라고 덧붙인다.
8. 사용자가 이미 아는 날짜·일정을 '확인하기'로 todo 에 넣지 마라. 이미 했다고 한 일은 todo 에 다시 넣지 말고 그 다음 단계를 쓴다.
9. '앞선 대화'에 이미 안내한 할 일이 있고 사용자가 그걸 했다고 말하면, 같은 할 일을 다시 쓰지 말고
   "했다고 하신 것"을 짧게 인정한 뒤 그 다음 단계 3개를 쓴다. 사용자가 한 일의 결과는 단정하지 않는다.""" + KOREAN_ONLY


LOOKUP_BUDGET_SEC = 15.0  # 법령 조회 전체(재시도 대기 포함)에 쓰는 시간
# 상담 전체 마감이 있을 때의 시간 배분: 뒤 단계 몫을 남겨 둔다
DRAFT_RESERVE_SEC = 10.0  # 접수가 쓰고 남겨야 하는 시간
LOOKUP_RESERVE_SEC = 8.0  # 법령 조회가 쓰고 남겨야 하는 시간
MIN_REVIEW_SEC = 2.0


class _Prefetched:
    """AI 없이 정해지는 조문을 접수와 동시에 받아 둔다. 같은 검색어는 한 번만 조회한다."""

    def __init__(self, laws: LawSource, queries: list[str], limit: int) -> None:
        self._laws = laws
        self._tasks = {q: asyncio.create_task(laws.search(q, limit=limit)) for q in queries}

    async def search(self, query: str, limit: int = 3) -> list[Authority]:
        task = self._tasks.get(query)
        if task is not None:
            return await task
        return await self._laws.search(query, limit=limit)

    async def close(self) -> None:
        for t in self._tasks.values():
            if not t.done():
                t.cancel()
        await asyncio.gather(*self._tasks.values(), return_exceptions=True)


def _clean_queries(raw: list[str]) -> list[str]:
    out: list[str] = []
    for q in raw:
        q = redact(q)[0].strip()
        q = normalize_query(RENAMED.get(q, q))
        if q and "■" not in q and q not in out:
            out.append(q)
    return out


def predetermined_queries(req: CounselRequest) -> list[str]:
    """요청만 보고 정해지는 조문: 단계 기본 + (통지를 받은 글이면) 통지 조문 + (유형을 골랐으면) 유형 조문."""
    texts = [req.case_summary, *(h.text for h in req.history[-6:] if h.role == "user"), req.message]
    notice = case_state.notice_status(texts, req.event, req.stage)
    qs = BASE_QUERIES[req.stage] + (NOTICE_QUERIES if notice == case_state.RECEIVED else [])
    if req.fraud_type and req.stage in ("beforeReport", "police"):
        qs += fraud_types.TYPE_QUERIES.get(fraud_types.normalize(req.fraud_type), [])
    return _clean_queries(qs)[:7]


async def lookup(laws, queries: list[str], limit: int) -> tuple[dict[str, Authority], list[str]]:
    """조문을 동시에 조회한다 → (받은 조문(검색어 순서), 조회에 실패한 검색어).

    하나가 실패하거나 늦어도 다른 것은 그대로 받는다. 전체 제한이 되면 받은 것만 쓰고 남은 조회는 취소한다.
    조문이 없는 것은 실패로 치지 않는다. 조회 실패를 AI 기억으로 대신하지 않는다."""
    tasks = {q: asyncio.create_task(laws.search(q, limit=limit)) for q in dict.fromkeys(queries)}
    try:
        if tasks:
            left = llm_time.remaining()
            budget = LOOKUP_BUDGET_SEC if left is None else min(LOOKUP_BUDGET_SEC, max(2.0, left - LOOKUP_RESERVE_SEC))
            await asyncio.wait(tasks.values(), timeout=budget)
    finally:  # 시간이 다 됐거나 요청이 취소돼도 남은 조회를 정리한다
        for t in tasks.values():
            if not t.done():
                t.cancel()
        await asyncio.gather(*tasks.values(), return_exceptions=True)
    auths: dict[str, Authority] = {}
    failed: list[str] = []
    for q, t in tasks.items():
        e = None if t.cancelled() else t.exception()
        if t.cancelled() or e is not None:
            failed.append(q)
            log.warning("상담 조회 오류: %s → %s %s", q,
                        "전체 시간 제한" if e is None else type(e).__name__, getattr(e, "kind", ""))
            continue
        for a in t.result():
            auths.setdefault(a.id, a)
    return auths, failed


def _authorities_block(auths: list[Authority]) -> str:
    if not auths:
        return "(조회된 조문 없음. 근거와 기한은 비워라)"
    return "\n\n".join(f"[id={a.id}] {a.title}\n{a.text[:1500]}" for a in auths)


async def run_counsel(req: CounselRequest, llm: StructuredLLM, laws: LawSource, reviewer=None) -> CounselResponse:
    pre = _Prefetched(laws, predetermined_queries(req), limit=3)
    try:
        return await _run(req, llm, pre, reviewer)
    finally:  # 접수가 실패하거나 시간이 다 돼도 남은 조회를 정리한다
        await pre.close()


async def _run(req: CounselRequest, llm: StructuredLLM, laws: _Prefetched, reviewer) -> CounselResponse:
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
            "유형 목록": fraud_types.TYPE_MENU,
            "사용자가 고른 유형": req.fraud_type or "모름",
            "통지서 받음": req.event == "notice",
            "사건 요약": summary_in,
            "이번에 한 말": message,
            "앞선 대화": [f"{r}: {t}" for r, t in history],
        },
        ensure_ascii=False,
    )
    left = llm_time.remaining()
    if left is None:
        intake = await llm.ask(INTAKE_SYSTEM, intake_input, IntakeOut, max_tokens=1500)
    else:  # 대응안을 쓸 시간을 남긴다
        with llm_time.deadline(max(llm_time.MIN_ATTEMPT, left - DRAFT_RESERVE_SEC)):
            intake = await llm.ask(INTAKE_SYSTEM, intake_input, IntakeOut, max_tokens=1500)
    said = " ".join([message, summary_in, *(t for _, t in history)])  # 사용자가 쓴 외국 글자는 허용
    if korean.is_mixed(intake.event_type, said):
        intake.event_type = "말씀하신 상황"
    if korean.is_mixed(intake.sub_label, said):
        intake.sub_label = ""
    tips_cut = korean.is_mixed(" ".join(intake.sub_tips), said)
    intake.sub_tips = korean.keep_clean(intake.sub_tips, said)
    steps.append(AgentStep(name="접수 정리", did=f"'{intake.event_type}'(으)로 정리"))

    ftype = fraud_types.normalize(req.fraud_type or intake.fraud_type)
    early = stage in ("beforeReport", "police")
    # 15개 유형에 안 맞으면 같은 호출에서 AI 가 낸 세부 유형·할 일을 쓴다 (규칙 확인 안 됨 → 앱에 "AI가 정리한 안내")
    tips_by_ai = ftype == "other" and early and bool(intake.sub_tips)
    fraud_label = fraud_types.FRAUD_LABEL[ftype]
    if ftype == "other" and intake.sub_label.strip():
        fraud_label = redact(intake.sub_label.strip())[0][:30]

    # 사건 상태 (규칙 + 접수 AI 는 조심하는 쪽으로만). 답변·기한·서류가 모두 이 값을 같이 쓴다.
    user_texts = [summary_in, *(t for r, t in history if r == "user"), message]
    notice = case_state.notice_status(user_texts, req.event, stage, intake.notice_status)
    civil = case_state.civil_status(user_texts, intake.civil_suit)
    procedure = case_state.infer_procedure(user_texts, req.procedure, civil)
    restitution_why = case_state.restitution_block(civil)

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
    type_q = fraud_types.TYPE_QUERIES.get(ftype, []) if early else []
    for q in BASE_QUERIES[stage] + (NOTICE_QUERIES if notice == case_state.RECEIVED else []) + type_q + intake.search_queries:
        q = redact(q)[0].strip()
        q = normalize_query(RENAMED.get(q, q))
        if q and "■" not in q and q not in queries:
            queries.append(q)
    queries = queries[:7]
    auths, failed = await lookup(laws, queries, limit=3)
    auth_list = list(auths.values())[:8]
    found_ids = {a.id.split(":", 2)[1] + " " + a.id.split(":", 2)[2] for a in auth_list}
    not_found = [q for q in queries if q not in failed and q not in found_ids and " ".join(q.split()) not in found_ids]
    steps.append(
        AgentStep(
            name="법령·판례 조회",
            did=f"조문 {len(queries)}개를 찾아 {len(auth_list)}개 원문 확인 (사건 내용은 보내지 않음)"
            + (f". 못 찾음: {', '.join(not_found)}" if not_found else "")
            + (f". 연결 실패: {', '.join(failed)}" if failed else ""),
            status="failed" if not auth_list and (failed or not_found) else "done",
        )
    )

    # 4) 대응안 작성 (AI)
    draft_input = (
        f"지금 단계: {stage_label}\n"
        f"이 단계의 답변 방향: {STAGE_GUIDE[stage]}\n"
        + (f"이 사건에서 지킬 것: {restitution_why} 배상명령 신청을 reply·todo 에서 권하지 마라.\n" if restitution_why else "")
        + ("이 사건에서 지킬 것: 민사 절차다. 배상명령·탄원서(형사재판 서류)를 권하지 마라.\n" if procedure == "civil" else "")
        + ("이 사건에서 지킬 것: 불송치 통지를 받았다고 확인되지 않았다. 이의신청 기한을 이 사람의 기한으로 쓰지 마라.\n"
           if stage == "police" and notice != case_state.RECEIVED else "") +
        f"사기 유형: {fraud_label}. {fraud_types.TYPE_HINT.get(ftype, '')}\n"
        f"사건 정리: {intake.summary}\n"
        f"앞선 대화: {json.dumps([f'{r}: {t}' for r, t in history], ensure_ascii=False)}\n"
        f"이번에 한 말: {message}\n"
        f"타임라인: {json.dumps([f'{d} {c}' + (' (예정)' if p else '') for d, c, p in tl_sorted], ensure_ascii=False)}\n"
        f"빠진 증거: {json.dumps(missing, ensure_ascii=False)}\n"
        f"아직 모르는 것: {json.dumps(intake.missing_info, ensure_ascii=False)}\n\n"
        f"조회된 조문:\n{_authorities_block(auth_list)}"
    )
    draft = await llm.ask(DRAFT_SYSTEM + rules.PROMPT, draft_input, DraftOut, max_tokens=4000)
    steps.append(AgentStep(name="대응안 작성", did="지금 할 일과 기한 후보 작성"))

    # 외국어가 섞인 문장은 뺀다 (다시 부르지 않는다). 조문 원문 인용은 건드리지 않는다.
    allowed = " ".join([said, *(a.title + " " + a.text for a in auth_list)])
    cut = tips_cut or korean.is_mixed(" ".join([draft.reply, *draft.todo, *draft.questions]), allowed)
    draft.reply = korean.drop_mixed_sentences(draft.reply, allowed) or \
        "답변 글을 제대로 만들지 못했어요. 아래 할 일과 도움받을 곳을 먼저 확인해 주세요."
    draft.todo = korean.keep_clean(draft.todo, allowed)
    draft.questions = korean.keep_clean(draft.questions, allowed)
    for d in draft.deadlines:
        if korean.is_mixed(d.name, allowed):
            d.name = "기한"

    # 틀리면 안 되는 안내는 규칙으로 (AI 문장은 빼고 뒤에서 규칙 문장을 붙인다)
    telecom_said = rules.is_trade_text(said) is False and ftype in rules.TELECOM_TYPES
    ruled: list[str] = []
    if ftype in rules.TRADE_TYPES and not telecom_said:
        draft.reply, draft.todo, removed_stop = rules.strip_stop_payment(draft.reply, draft.todo)
        if removed_stop:
            ruled.append(rules.TRADE_STOP_NOTE)
    elif ftype == "other" and early and "지급정지" in draft.reply + " ".join(draft.todo):
        draft.reply, draft.todo, _ = rules.strip_stop_payment(draft.reply, draft.todo)
        draft.questions = [rules.TYPE_QUESTION, *draft.questions]
    if ftype in rules.CIVIL_ONLY_TYPES:  # 민사 유형에는 배상명령·탄원서(형사재판)를 권하지 않는다
        draft.reply, draft.todo, _ = rules.strip_criminal_trial_docs(draft.reply, draft.todo, f"{said} {summary_in}")
    objection = notice == case_state.RECEIVED and stage in ("beforeReport", "police", "prosecution") \
        and rules.is_objection_case("notice", "police", f"{message} {summary_in}")
    obj_lines, obj_value, obj_art = rules.objection_facts(auth_list) if objection else ([], None, None)
    if objection:
        draft.reply, draft.todo = rules.strip_objection_claims(draft.reply, draft.todo)
        ruled += obj_lines or ["이의신청의 제출처와 기간은 조문을 확인하지 못해 안내하지 않아요. 통지서를 보고 확인하세요."]
    elif stage == "police":  # 통지를 받지 않았는데 이의신청 기간이 피해자 기한처럼 나오지 않게 한다
        draft.reply, draft.todo, premature = rules.strip_premature_objection(draft.reply, draft.todo)
        if premature:
            ruled.append(rules.PREMATURE_OBJECTION_NOTE)

    # 5) 인용 확인 (규칙)
    checked = citation_check.check(
        auth_list,
        [c.model_dump() for c in draft.citations],
        [d.model_dump() for d in draft.deadlines],
        draft.reply,
        draft.todo,
    )
    if not objection:  # 통지 없는 사건: 245조의7 에서 나온 이의신청 기한은 피해자 기한이 아니다
        checked.deadlines = [d for d in checked.deadlines
                             if not (d.source_id.endswith(rules.OBJECTION_ID_SUFFIX) or (stage == "police" and "이의신청" in d.name))]
    if obj_art is not None:
        if not any(c.id == obj_art.id for c in checked.citations):
            checked.citations += citation_check.match_from_source(" ".join(obj_lines), [obj_art], 1)
        if obj_value:
            checked.deadlines = [d for d in checked.deadlines if d.source_id != obj_art.id]
            checked.deadlines.insert(0, Deadline(name="이의신청", value=obj_value, source_id=obj_art.id))
    if not checked.citations:
        checked.citations = citation_check.match_from_source(checked.reply, auth_list)
    steps.append(
        AgentStep(
            name="인용 확인",
            did=(
                f"조회된 조문과 대조해 근거 {len(checked.citations)}개 통과"
                + (f", {checked.removed}개 뺌" if checked.removed else "")
            ),
        )
    )

    # AI 가 낸 할 일도 인용 확인과 같은 규칙으로 거른다 (조회 안 된 조문 번호·단정 표현 제거, 숫자 기한 금지)
    ai_tips: list[str] = []
    if tips_by_ai:
        tip_chk = citation_check.check(auth_list, [], [], "", [redact(t)[0] for t in intake.sub_tips][:3])
        ai_tips = [t for t in tip_chk.todo if not re.search(r"\d+\s*(?:일|개월|년)\s*(?:이내|안에|내)", t)]
        tips_by_ai = bool(ai_tips)

    # 6) 교차검토 (다른 AI). 규칙 검사를 통과한 글만 본다. 실패해도 답은 나가고 '검토 보류'만 표시.
    left = llm_time.remaining()
    rv = await review.run_review(
        reviewer if left is None or left >= MIN_REVIEW_SEC + 1 or reviewer is None or isinstance(reviewer, review.NoReviewer)
        else review.OutOfTime(reviewer),
        message,
        review.split_sentences(checked.reply, checked.todo, limit=False),
        review.pick_articles(auth_list, [c.id for c in checked.citations]),
        cited_ids=tuple(c.id for c in checked.citations),
    )
    v = verify.verify(len(queries), len(auth_list), len(failed) + len(not_found),
                      len(checked.citations), checked.removed, rv)
    v.failed_queries = failed
    # 교차검토가 지적한 문장은 표시를 남긴다. 규칙 문장은 그 뒤에 붙인다
    flagged = [n.sentence for n in rv.notes]
    checked.reply = rules.mark_unconfirmed(checked.reply, flagged)
    checked.todo = [rules.mark_unconfirmed(t, flagged) for t in checked.todo]
    checked.reply = verify.drop_unbacked_deadlines(checked.reply, auth_list) or checked.reply
    if v.law != "done":  # 원문을 다 못 받았으면 확인 안 된 기한을 말하지 않는다
        checked.reply = verify.drop_unbacked_deadlines(checked.reply, auth_list) or "법령 확인이 끝나지 않아 기한은 안내하지 않아요."
        checked.todo = [t for t in checked.todo if verify.drop_unbacked_deadlines(t, auth_list)]
    checked.reply = " ".join(x for x in [checked.reply, *ruled] if x)
    if cut:
        checked.reply = f"{checked.reply}\n{korean.INCOMPLETE}".strip()
        rv = review.mark_incomplete(rv)
    if rv.status != "off":
        did, st = review.step_text(rv)
        if rv.status == "passed" and v.overall == "held":
            did, st = f"다른 AI({rv.reviewer})가 살폈지만 확인된 법령 근거가 없어 검증 보류", "skipped"
        if cut:
            v.review, v.overall = "held", "held"
        steps.append(AgentStep(name="교차검토", did=did, status=st))

    questions = [redact(q)[0] for q in draft.questions]
    if stage in ("beforeReport", "police") and case_state.should_ask_notice(notice, user_texts):
        questions = [case_state.NOTICE_QUESTION, *questions]
    tips = ai_tips if tips_by_ai else (fraud_types.TYPE_TIPS.get(ftype, []) if early else [])

    # 7) 최종 일관성 검사 (규칙). 교차검토 뒤, 나가기 직전
    final = consistency.enforce(checked.reply, checked.todo, checked.deadlines, list(tips), questions,
                                stage=stage, ftype=ftype, notice=notice, civil=civil, procedure=procedure,
                                said=said, verification=v)
    if final.found:
        steps.append(AgentStep(name="일관성 검사", did="서로 맞지 않는 안내를 뺌: " + ", ".join(dict.fromkeys(final.found))))
    decision = case_state.decide_docs(ftype, stage, notice, procedure, civil)

    return CounselResponse(
        stage=stage,
        stage_label=stage_label,
        reply=final.reply,
        todo=final.todo,
        deadlines=final.deadlines,
        citations=checked.citations,
        questions=final.questions,
        doc_hint=decision.hint,
        doc=DocAdvice(state=decision.state, kinds=decision.kinds, note=decision.note,
                      procedure=decision.procedure, blocked=decision.blocked),
        notice_status=notice,
        how_made=steps,
        removed_claims=checked.removed,
        fraud_type=ftype,
        fraud_label=fraud_label,
        type_tips=final.tips,
        type_help=fraud_types.help_for(ftype) if early else [],
        tips_by_ai=tips_by_ai,
        review=rv,
        verification=v,
    )
