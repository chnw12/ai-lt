"""사건 조회 화면 읽기 (5주차). POST /status

경찰청·법원·검찰(공소청) 사건 조회 화면이나 통지 문자를 복사해 붙이면, 지금 어느 결과 단계인지 알아내
/followup 과 같은 후속 안내(할 일·조문 기한)를 돌려준다. 사이트에 로그인하거나 긁어오지 않는다.
- 글은 서버에서 한 번 더 가린다(이름·연락처·계좌·사건번호 ■■■).
- 단계는 먼저 낱말 규칙으로 찾고, 헷갈릴 때만 AI 를 한 번 부른다. AI 가 댄 근거 문장이 입력에 없으면 버린다.
- 기한은 /followup 과 같이 법령 조회 값만. 화면에 적힌 날짜는 그대로 보여주기만 하고 계산하지 않는다.
이 파일을 빼려면: __init__.py 와 main.py 에서 status_router 를 지우면 된다.
"""
from __future__ import annotations

import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from .followup import OUTCOMES, FollowupResponse, build_followup
from .law_source import LawSource
from .llm import LLMBusy, LLMRefused, StructuredLLM
from .redact import redact
from .router import get_law_source, get_llm
from .schemas import DISCLAIMER


class StatusRequest(BaseModel):
    text: str = Field(min_length=1, max_length=5000)


class FoundDate(BaseModel):
    text: str  # 화면에 적힌 그대로
    context: str  # 그 날짜 앞의 짧은 글 (예: "처분일")


class StatusResponse(BaseModel):
    recognized: bool
    outcome: str | None
    matched_text: str  # 판단 근거가 된 화면 속 글 (그대로)
    method: Literal["rule", "ai", "none"]
    agency: str
    dates: list[FoundDate]
    redacted_count: int
    followup: FollowupResponse | None
    disclaimer: str = DISCLAIMER


# (결과, 찾을 말). 앞에서 "불송치"를 먼저 지워 "송치"와 안 섞이게 한다.
_RULES: list[tuple[str, tuple[str, ...]]] = [
    ("police_no_referral", ("불송치",)),
    ("police_suspended", ("수사중지", "수사 중지")),
    ("prosecution_no_indict", ("불기소", "혐의없음", "혐의 없음", "각하", "기소유예")),
    ("police_referred", ("송치",)),
    ("indicted", ("공소제기", "기소", "공판기일", "공판 기일", "재판기일", "재판 기일")),
    ("verdict", ("선고",)),
]
_STRIP_FOR_RULES = {"police_referred": ("불송치",), "indicted": ("불기소", "기소유예", "기소중지")}

_DATE = re.compile(r"(?:19|20)\d{2}\s*[.\-/년]\s*\d{1,2}\s*[.\-/월]\s*\d{1,2}\s*일?")
_AGENCY = re.compile(r"[가-힣]{1,8}(?:지방검찰청|지방법원|고등법원|경찰서|공소청)")


def rule_outcomes(text: str) -> list[tuple[str, str]]:
    """낱말 규칙에 걸린 (결과, 걸린 말). 여러 개면 헷갈리는 것으로 본다."""
    hits: list[tuple[str, str]] = []
    for key, words in _RULES:
        scan = text
        for w in _STRIP_FOR_RULES.get(key, ()):
            scan = scan.replace(w, "")
        for w in words:
            if w in scan:
                hits.append((key, w))
                break
    if any(k == "police_no_referral" for k, _ in hits):  # "불송치(혐의없음)" 의 혐의없음은 경찰 결정 이유
        hits = [h for h in hits if h[0] != "prosecution_no_indict"]
    return hits


def find_dates(text: str) -> list[FoundDate]:
    out: list[FoundDate] = []
    for m in _DATE.finditer(text):
        before = re.sub(r"\s+", " ", text[max(0, m.start() - 12) : m.start()]).strip(" :·-[]()\n")
        out.append(FoundDate(text=m.group(0).strip(), context=before.split("\n")[-1][-10:]))
        if len(out) >= 6:
            break
    return out


class StatusPick(BaseModel):
    outcome: str  # OUTCOMES 의 키 중 하나, 모르겠으면 "unknown"
    quote: str  # 그렇게 판단한 근거가 되는, 입력에 있는 글 그대로 (짧게)


PICK_SYSTEM = (
    "너는 사기 피해자용 절차 안내 앱의 '사건 조회 화면 읽기' 담당이다. 사용자가 경찰·검찰(공소청)·법원 사건 조회 화면이나 "
    "통지 문자를 붙여 넣었다. 지금 사건이 아래 중 어느 결과에 해당하는지 하나만 고른다.\n"
    + "\n".join(f"- {k}: {v.label}" for k, v in OUTCOMES.items() if k != "enforcement")
    + "\n- unknown: 위 어느 것인지 글만으로 확실하지 않음\n"
    "quote 에는 판단 근거가 된 글을 입력에서 한 글자도 바꾸지 말고 그대로 짧게 옮긴다. 추측하지 말고 확실하지 않으면 unknown."
)


router = APIRouter(tags=["status"])


@router.post("/status", response_model=StatusResponse)
async def read_status(
    req: StatusRequest,
    llm: StructuredLLM = Depends(get_llm),
    laws: LawSource = Depends(get_law_source),
) -> StatusResponse:
    text, n = redact(req.text)
    outcome: str | None = None
    quote = ""
    method: Literal["rule", "ai", "none"] = "none"
    hits = rule_outcomes(text)
    if len(hits) == 1:
        outcome, quote, method = hits[0][0], hits[0][1], "rule"
    else:
        try:
            pick = await llm.ask(PICK_SYSTEM, text, StatusPick, max_tokens=300)
        except LLMBusy:
            raise HTTPException(status_code=503, detail="지금 AI가 몰려 있어요(사용량 한도나 과부하). 1분쯤 뒤에 다시 시도해 주세요.")
        except LLMRefused:
            raise HTTPException(status_code=502, detail="AI 가 이번 글을 읽지 못했어요. 글을 바꿔 다시 시도해 주세요.")
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"읽는 중 문제가 생겼어요 ({type(e).__name__})") from None
        q = pick.quote.strip()
        if pick.outcome in OUTCOMES and q and q in text:  # 근거가 입력에 없으면 버린다
            outcome, quote, method = pick.outcome, q, "ai"
    return StatusResponse(
        recognized=outcome is not None,
        outcome=outcome,
        matched_text=quote,
        method=method,
        agency=(m.group(0) if (m := _AGENCY.search(text)) else ""),
        dates=find_dates(text),
        redacted_count=n,
        followup=await build_followup(outcome, laws) if outcome else None,
    )
