"""서류 초안 AI 다듬기 (5주차). POST /draft

앱이 기기 안 양식 틀로 만든 초안 재료(이미 가린 글)를 보내면, AI 가 본문 문단을 자연스럽게 다듬는다.
교차검토(다른 AI)는 이번에 빼고, 대신 규칙으로 지킨다:
- 보낸 재료에 없던 숫자(금액·날짜)가 나오면 [확인 필요] 빈칸으로 바꾼다 (지어낸 사실 막기)
- 조회하지 않은 법 조문 번호는 지운다, 결과를 단정하는 말은 지운다 (상담과 같은 규칙)
이름·사건번호는 보내지 않는다. 앱이 노란 빈칸으로 남겨 사용자가 채운다.
이 파일을 빼려면: __init__.py 와 main.py 에서 draft_router 를 지우면 된다.
"""
from __future__ import annotations

import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from . import citation_check, korean
from .korean import KOREAN_ONLY
from .llm import LLMBusy, LLMRefused, StructuredLLM
from .redact import redact
from .router import get_llm

DocKind = Literal["plea", "restitution", "statement", "objection"]

DOC_NAME = {
    "plea": "엄벌 탄원서",
    "restitution": "배상명령 신청서의 '신청 이유'",
    "statement": "진술서(피해 경위서)",
    "objection": "불송치 결정 이의신청서의 '이의 이유'",
}


class DraftRequest(BaseModel):
    kind: DocKind
    facts: list[str] = Field(min_length=1, max_length=40)  # 가린 사실 한 줄씩 (타임라인·상담에서 한 말·고른 답)
    amount: int | None = Field(default=None, ge=0, le=10_000_000_000)


class DraftResponse(BaseModel):
    paragraphs: list[str]  # [ ] 안은 사용자가 채울 빈칸
    fixed: int  # 규칙으로 고친 곳 수
    notes: list[str]


class DraftOut(BaseModel):
    paragraphs: list[str]


SYSTEM = """너는 사기 피해자가 직접 내는 서류의 본문 초안을 다듬는 도우미다.
규칙:
1. 주어진 '사실' 목록에 있는 내용만 쓴다. 없는 사실, 감정, 금액, 날짜를 지어내지 마라.
2. 모르는 내용이 꼭 필요하면 [  ] 처럼 대괄호 빈칸으로 남긴다.
3. 사람 이름, 사건번호, 법 조문 번호는 쓰지 않는다. ■■■ 로 가려진 곳은 그대로 둔다.
4. 합니다체. 한 문장에 한 가지. 날짜순. 과장하거나 상대를 욕하지 않는다.
5. 본문 문단만 3~6개. 제목, 받는 사람, 날짜, 서명 줄은 앱이 붙이니 쓰지 마라.""" + KOREAN_ONLY

_NUM = re.compile(r"\d[\d,]*")


def _numbers(text: str) -> set[str]:
    return {_n(n) for n in _NUM.findall(text)}


def _n(num: str) -> str:
    return num.replace(",", "").lstrip("0") or "0"  # "02" 와 "2" 를 같게


def guard(paragraphs: list[str], allowed_text: str) -> tuple[list[str], int]:
    allowed = _numbers(allowed_text)
    fixed = 0
    out: list[str] = []
    for p in paragraphs:
        chk = citation_check.check([], [], [], p, [])  # 조문 번호·단정 표현 먼저 지우기
        fixed += chk.removed
        p = chk.reply

        def repl(m: re.Match[str]) -> str:
            nonlocal fixed
            if _n(m.group(0)) in allowed:
                return m.group(0)
            fixed += 1
            return "[확인 필요]"

        p = _NUM.sub(repl, p).strip()
        if p:
            out.append(p)
    return out[:6], fixed


router = APIRouter(tags=["draft"])


@router.post("/draft", response_model=DraftResponse)
async def draft(req: DraftRequest, llm: StructuredLLM = Depends(get_llm)) -> DraftResponse:
    facts = [redact(f)[0][:300] for f in req.facts]
    amount = f"{req.amount:,}원" if req.amount is not None else "모름"
    user = f"서류: {DOC_NAME[req.kind]}\n피해 금액: {amount}\n사실:\n" + "\n".join(f"- {f}" for f in facts)
    try:
        out = await llm.ask(SYSTEM, user, DraftOut, max_tokens=2000)
    except LLMBusy:
        raise HTTPException(status_code=503, detail="지금 AI가 몰려 있어요(사용량 한도나 과부하). 1분쯤 뒤에 다시 해 주세요.")
    except LLMRefused:
        raise HTTPException(status_code=502, detail="AI 가 이번 초안을 만들지 않았어요. 기기 안 초안을 그대로 써 주세요.")
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"초안을 다듬는 중 문제가 생겼어요 ({type(e).__name__})") from None
    # 외국어가 섞이면 서류에는 쓰지 않는다. 일부만 빼면 사실이 빠지므로 통째로 기기 안 초안을 쓰게 한다.
    if any(korean.is_mixed(p, user) for p in out.paragraphs):
        raise HTTPException(status_code=502, detail="다듬은 글에 외국어가 섞여 쓰지 않았어요. 기기 안 초안을 그대로 써 주세요.")
    paragraphs, fixed = guard([redact(p)[0] for p in out.paragraphs], user)
    notes = ["보낸 내용에 없던 숫자는 [확인 필요]로 바꿨어요. 직접 확인해 채워 주세요."] if fixed else []
    return DraftResponse(paragraphs=paragraphs, fixed=fixed, notes=notes)
