"""일반 법률 질문 채팅 (5주차). POST /ask

"배상명령이 뭐예요?" 같은 일반 절차 질문에 답한다. 내 사건 상담은 /counsel 이 맡는다.
흐름: 질문 정리(AI) → 법령 조회 → 답변(AI) → 인용 확인(규칙, 상담과 같은 코드) → 교차검토(다른 AI)
이 파일을 빼려면: __init__.py 와 main.py 에서 qa_router 를 지우면 된다.
"""
from __future__ import annotations

import logging
import re

from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from . import case_state, citation_check, consistency, korean, progress, review, rules, verify
from .korean import KOREAN_ONLY
from .law_source import TELECOM_LAW, Authority, LawSource, normalize_query
from .llm import LLMBusy, LLMRefused, StructuredLLM
from .pipeline import RENAMED, STAGE_GUIDE, CiteOut, _authorities_block, lookup
from .redact import redact
from .router import get_law_source, get_llm, get_reviewer
from .schemas import DISCLAIMER, Citation, ReviewResult, Stage, Verification


class QaTurn(BaseModel):
    role: Literal["user", "assistant"]
    text: str = Field(max_length=1500)


class AskRequest(BaseModel):
    question: str = Field(min_length=1, max_length=1000)
    history: list[QaTurn] = Field(default_factory=list, max_length=12)
    stage: Stage | None = None  # 사건 단계를 알면 그 단계에 맞춰 답한다 (12/11)


class AskResponse(BaseModel):
    answer: str
    citations: list[Citation]
    suggestions: list[str]  # 이어서 물어볼 만한 질문 (버튼)
    scope: Literal["general", "my_case", "off_topic"]
    removed_claims: int
    review: ReviewResult | None = None
    verification: Verification | None = None
    suggested_stage: Stage | None = None  # 말한 내용으로 보아 단계가 바뀐 것 같을 때 (앱이 화면 단계를 바꿔 보여 줌)
    disclaimer: str = DISCLAIMER


class PlanOut(BaseModel):
    scope: str = Field(description="general(일반 절차·용어 질문), my_case(자기 사건 판단·결과를 묻는 질문), off_topic(법·사기와 무관)")
    search_queries: list[str] = Field(description='답에 필요한 조문 0~3개. "법령명 제N조" 형태만')


class AnswerOut(BaseModel):
    answer: str
    citations: list[CiteOut]
    suggestions: list[str]


PLAN_SYSTEM = """너는 사기 피해자용 법률 절차 안내 앱의 '질문 정리' 담당이다.
질문을 보고 scope 를 고르고, 답에 필요한 조문을 "법령명 제N조" 형태로만 0~3개 적는다(예: "형사소송법 제223조").
법령명은 줄임말 말고 정식 이름 전체로 쓴다(예: "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법 제3조").
확실하지 않으면 비워라. 실제 조문인지는 서버가 법제처에서 확인한다."""

# 질문에 이 말이 있으면 AI 가 조문을 못 골라도 기본으로 조회한다 (번호는 출발점, 글은 법제처 원문만 씀)
_TELECOM = TELECOM_LAW
TOPIC_QUERIES: list[tuple[tuple[str, ...], list[str]]] = [
    (("환급", "지급정지", "보이스피싱", "피해구제", "사기이용계좌"),
     [f"{_TELECOM} 제3조", f"{_TELECOM} 제4조", f"{_TELECOM} 제5조", f"{_TELECOM} 제9조", f"{_TELECOM} 제10조"]),
    (("배상명령",), ["소송촉진 등에 관한 특례법 제25조", "소송촉진 등에 관한 특례법 제26조"]),
    (("불송치", "이의신청"), ["형사소송법 제245조의6", "형사소송법 제245조의7"]),
    (("불기소", "항고"), ["공소청법 제57조", "형사소송법 제258조"]),
    (("재정신청",), ["형사소송법 제260조"]),
    (("고소", "경찰", "신고"), ["형사소송법 제223조", "형사소송법 제237조"]),
    (("진술", "재판에서 말", "의견"), ["형사소송법 제294조의2"]),
]


# 번호로 못 찾을 때(번호가 바뀌었거나 AI 가 틀렸을 때) 그 법에서 제목·내용에 이 말이 든 조문을 찾는다
TOPIC_SEARCH: list[tuple[tuple[str, ...], str, list[str]]] = [
    (("환급", "지급정지", "보이스피싱", "피해구제", "사기이용계좌"), _TELECOM, ["피해구제", "환급", "지급정지", "사기이용계좌"]),
    (("경찰", "신고", "고소"), "형사소송법", ["고소"]),
    (("배상명령",), "소송촉진 등에 관한 특례법", ["배상명령"]),
]


def topic_searches(question: str) -> list[tuple[str, list[str]]]:
    q = question.replace(" ", "")
    return [(law, kws) for words, law, kws in TOPIC_SEARCH if any(w in q for w in words)]


def topic_queries(question: str) -> list[str]:
    q = question.replace(" ", "")
    out: list[str] = []
    for words, queries in TOPIC_QUERIES:
        if any(w.replace(" ", "") in q for w in words):
            out += [x for x in queries if x not in out]
    return out

ANSWER_SYSTEM = """너는 사기 피해자용 앱의 '법률 절차 질문 답변' 담당이다. 쉬운 한국어, 존댓말.
쓰기 규칙(쉬운 안내글 원칙):
- 결론부터 한두 문장. 그다음 필요한 만큼만. 전체 5문장 이내.
- 한 문장에 한 가지 내용. 어려운 법률 용어는 바로 뒤 괄호에 쉬운 말로 풀어 쓴다.
- 독자를 '피해자님'이 아니라 그냥 2인칭(~하실 수 있어요)으로 대한다.
내용 규칙:
1. 법률 자문이 아니라 절차 정보다. 개별 사건의 결과를 단정하지 마라.
2. 근거는 아래 '조회된 조문' id 만, quote 는 원문에서 그대로 복사한 짧은 문장.
3. 목록에 없는 조문 번호를 answer 에 쓰지 마라. 기한 숫자는 조회된 조문에 있을 때만 쓴다.
4. suggestions 는 이어서 물어볼 만한 짧은 질문 2~3개.
5. '사용자 사건 단계'가 있으면 그 단계 이후에 할 수 있는 절차 위주로 답한다. 이미 지난 단계 절차는 길게 설명하지 않는다.
6. "변호사와 상담하세요"로 넘기지 말고, 조회된 조문 안에서 절차를 직접 단계별로 안내한다.
7. 배상명령을 안내할 때는 '배상명령 신청서를 써서 내는 방법'을 추천 방법으로 먼저 설명하고, 앱의 '서류 작성'에서 신청서 초안을 만들 수 있다고 알려 준다. 말로 신청하는 방법은 조회된 조문에 있을 때만 부가 설명으로 한 문장만 쓴다.""" + KOREAN_ONLY

OFF_TOPIC = "저는 사기 피해 절차만 안내할 수 있어요. 고소, 수사, 재판, 피해금 돌려받기에 대해 물어봐 주세요."
MY_CASE_TAIL = "\n\n내 사건에 맞춘 안내가 필요하면 홈에서 '새로운 사건 상담하기'로 이야기해 주세요."

router = APIRouter(tags=["qa"])
log = logging.getLogger("counsel.qa")


async def run_ask(req: AskRequest, llm: StructuredLLM, laws: LawSource, reviewer=None) -> AskResponse:
    # 전체 질문이 일치할 때만 사용한다. 법률 질문이 덧붙으면 일반 경로로 처리한다.
    short = req.question.strip().rstrip("!?.~。 ")
    if short in ("안녕", "안녕하세요", "반갑습니다", "감사합니다", "고맙습니다", "고마워", "고마워요"):
        greeting = short in ("안녕", "안녕하세요", "반갑습니다")
        return AskResponse(
            answer="안녕하세요. 사기 피해 절차에 대해 물어보세요." if greeting else "도움이 필요하면 언제든 물어보세요.",
            citations=[], suggestions=[], scope="general", removed_claims=0,
            review=ReviewResult(status="skipped", reason="기본 인사 안내"), verification=Verification(),
        )
    if short in ("증거는 어디서 등록해", "증거는 어디서 등록해요", "증거 보관함 어디 있어요", "증거 보관함 위치"):
        return AskResponse(
            answer="하단 ‘내 사건’에서 해당 사건의 기록을 열고 ‘증거 보관함’ → ‘증거 넣기’를 누르세요.",
            citations=[], suggestions=[], scope="general", removed_claims=0,
            review=ReviewResult(status="skipped", reason="앱 사용법 안내"), verification=Verification(),
        )
    q = redact(req.question)[0]
    hist = [f"{h.role}: {redact(h.text)[0]}" for h in req.history[-8:]]
    # 사용자가 말한 진행 상황(경찰에 신고했다·고소장을 냈다). 고소 전 단계에서만 읽는다.
    filing = None
    if req.stage in (None, "beforeReport"):
        filing = progress.filing_status([*(h.text for h in req.history[-8:] if h.role == "user"), req.question])
    if filing == progress.AMBIGUOUS and progress.only_ambiguous_short(req.question):
        return AskResponse(
            answer=progress.AMBIGUOUS_ANSWER, citations=[], suggestions=progress.SUGGEST[progress.AMBIGUOUS],
            scope="general", removed_claims=0,
            review=ReviewResult(status="skipped", reason="신고·고소 구분 되묻기"), verification=Verification(),
        )
    eff_stage = "police" if filing == progress.COMPLAINT else req.stage
    note = {progress.COMPLAINT: progress.COMPLAINT_NOTE, progress.REPORT_ONLY: progress.REPORT_ONLY_NOTE,
            progress.AMBIGUOUS: progress.AMBIGUOUS_NOTE}.get(filing or "", "")
    # 맥락 없는 단순 정의 질문은 이미 아래 topic_queries에 조회 조문이 정해져 있다.
    # 답변 생성, 원문 대조, 교차검토는 그대로 수행한다.
    if not hist and not req.stage and re.fullmatch(
        r"(?:배상명령|불송치|불기소|이의신청|지급정지)(?:이|은|의)?\s*(?:뭐예요|뭔가요|무엇인가요|뜻|의미)", short
    ) and topic_queries(q):
        plan = PlanOut(scope="general", search_queries=[])
    else:
        plan = await llm.ask(PLAN_SYSTEM, f"질문: {q}\n앞선 대화: {hist}", PlanOut, max_tokens=800)
    scope = plan.scope if plan.scope in ("general", "my_case", "off_topic") else "general"
    if scope == "off_topic":
        return AskResponse(answer=OFF_TOPIC, citations=[], suggestions=["고소는 어떻게 하나요?", "배상명령이 뭐예요?"],
                           scope="off_topic", removed_claims=0)

    auths: dict[str, Authority] = {}
    queries: list[str] = []
    for query in plan.search_queries[:3] + topic_queries(q):
        if query not in queries:
            queries.append(query)
    asked = [x for x in (RENAMED.get(redact(q_)[0].strip(), q_) for q_ in queries[:7]) if x and "■" not in x]
    found, failed = await lookup(laws, asked, limit=2)
    auths.update(found)
    missing = len(failed)
    for x in asked:
        if x not in failed and "law:" + ":".join(normalize_query(x).rsplit(" ", 1)) not in auths:
            log.warning("질문 채팅 조문 없음: %s", x)
            missing += 1
    # 번호로 조문을 하나도 못 찾았으면 주제로 한 번 더 찾는다 (12/3 폰 재테스트: 환급·경찰 신고 질문에서 0개)
    if not auths and not failed and hasattr(laws, "search_topic"):  # 연결이 안 되면 더 찾지 않는다
        for law, kws in topic_searches(q):
            try:
                found = await laws.search_topic(law, kws, limit=3)
                if not found:
                    log.warning("질문 채팅 주제 조문 없음: %s %s", law, kws)
                for a in found:
                    auths.setdefault(a.id, a)
            except Exception as e:
                missing += 1
                log.warning("질문 채팅 주제 조회 오류: %s → %s", law, type(e).__name__)
    auth_list = list(auths.values())[:6]

    out = await llm.ask(
        ANSWER_SYSTEM + rules.PROMPT,
        f"질문: {q}\n사용자 사건 단계: {STAGE_GUIDE[eff_stage] if eff_stage else '모름(일반 설명)'}\n{('사용자 진행 상황: ' + note + chr(10)) if note else ''}앞선 대화: {hist}\n\n조회된 조문:\n{_authorities_block(auth_list)}",
        AnswerOut,
        max_tokens=2000,
    )
    allowed = " ".join([q, *hist, *(a.title + " " + a.text for a in auth_list)])
    cut = korean.is_mixed(out.answer, allowed)
    out.answer = korean.drop_mixed_sentences(out.answer, allowed) or \
        "답변 글을 제대로 만들지 못했어요. 같은 질문을 한 번 더 해 주세요."
    out.suggestions = korean.keep_clean(out.suggestions, allowed)
    if filing:  # 이미 한 일을 다시 묻게 하는 추천 질문을 막고, 진행 상황에 맞는 질문으로 바꾼다
        out.suggestions = progress.SUGGEST[filing]
    ruled: list[str] = []
    said = " ".join([q, *hist])
    if rules.is_trade_text(said):
        out.answer, _, removed_stop = rules.strip_stop_payment(out.answer, [])
        if removed_stop:
            ruled.append(rules.TRADE_STOP_NOTE)
    user_texts = [*(redact(h.text)[0] for h in req.history[-8:] if h.role == "user"), q]
    notice = case_state.notice_status(user_texts, stage=req.stage or "")
    said_no_notice = notice == case_state.NOT_RECEIVED and any(re.search(r"못|안\s*받|없|아직|아니", t) for t in user_texts)
    civil = case_state.civil_status(user_texts)
    obj_lines, _, obj_art = rules.objection_facts(auth_list) \
        if rules.is_objection_case("", "", q) and not said_no_notice else ([], None, None)
    if obj_art is not None:
        out.answer, _ = rules.strip_objection_claims(out.answer, [])
        ruled += obj_lines
    checked = citation_check.check(auth_list, [c.model_dump() for c in out.citations], [], out.answer, [])
    if obj_art is not None and not any(c.id == obj_art.id for c in checked.citations):
        checked.citations += citation_check.match_from_source(" ".join(obj_lines), [obj_art], 1)
    if not checked.citations:
        checked.citations = citation_check.match_from_source(checked.reply, auth_list)
    rv = await review.run_review(reviewer, q, review.split_sentences(checked.reply, limit=False),
                                 review.pick_articles(auth_list, [c.id for c in checked.citations]),
                                 cited_ids=tuple(c.id for c in checked.citations))
    needs_law = bool(asked) or bool(topic_searches(q))
    v = verify.verify(max(len(asked), 1) if needs_law else 0, len(auth_list), missing,
                      len(checked.citations), checked.removed, rv)
    v.failed_queries = failed
    if checked.citations and v.law != "failed":  # 화면에 보이는 근거 수와 맞춘다 (조회만 하고 안 쓴 조문은 세지 않음)
        v.law_count = min(v.law_count, len(checked.citations))
    checked.reply = rules.mark_unconfirmed(checked.reply, [n.sentence for n in rv.notes])
    checked.reply = verify.drop_unbacked_deadlines(checked.reply, auth_list) or checked.reply
    if needs_law and v.law != "done":
        checked.reply = verify.drop_unbacked_deadlines(checked.reply, auth_list) or "법령 확인이 끝나지 않아 기한은 안내하지 않아요."
    if not needs_law and not auth_list:  # 대조할 것이 없는 일반 안내는 '해당 없음'
        rv = ReviewResult(status="off")
        v.review = "none"
    if cut:
        v.review, v.overall = "held", "held"
        checked.reply = f"{checked.reply}\n{korean.INCOMPLETE}".strip()
        rv = review.mark_incomplete(rv)
    checked.reply = " ".join(x for x in [checked.reply, *ruled] if x)
    why = case_state.restitution_block(civil)
    if why or said_no_notice:  # 상담과 같은 최종 일관성 검사 (사용자가 자기 상황을 말한 경우)
        checked.reply = consistency.enforce(
            checked.reply, [], [], [], [], stage="police" if said_no_notice else (req.stage or "trial"), ftype="phishing",
            notice=notice if said_no_notice else case_state.RECEIVED, civil=civil, procedure=None,
            said=said, verification=v).reply
    answer = checked.reply + (MY_CASE_TAIL if scope == "my_case" else "")
    return AskResponse(
        answer=answer,
        citations=checked.citations,
        suggestions=[redact(s)[0] for s in out.suggestions][:3],
        scope=scope,  # type: ignore[arg-type]
        removed_claims=checked.removed,
        review=rv,
        verification=v,
        suggested_stage="police" if filing == progress.COMPLAINT else None,
    )


@router.post("/ask", response_model=AskResponse)
async def ask(req: AskRequest, llm: StructuredLLM = Depends(get_llm),
              laws: LawSource = Depends(get_law_source),
              reviewer=Depends(get_reviewer)) -> AskResponse:
    try:
        return await run_ask(req, llm, laws, reviewer)
    except LLMBusy:
        raise HTTPException(status_code=503, detail="지금 AI가 몰려 있어요(사용량 한도나 과부하). 1분쯤 뒤에 다시 물어봐 주세요.")
    except LLMRefused:
        raise HTTPException(status_code=502, detail="AI 가 이번 질문에 답하지 않았어요. 다른 말로 물어봐 주세요.")
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"답을 만드는 중 문제가 생겼어요 ({type(e).__name__})") from None
