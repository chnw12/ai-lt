"""POST /counsel. 서버는 아무것도 저장하지 않고, 요청 본문을 로그에 남기지 않는다."""
from __future__ import annotations

import asyncio
import os

from fastapi import APIRouter, Depends, HTTPException

from . import llm as llm_mod
from .law_source import LawSource
from .llm import LLMBusy, LLMRateLimited, LLMRefused, LLMTimeout, StructuredLLM
from .pipeline import run_counsel
from .review import NoReviewer, Reviewer
from .schemas import CounselRequest, CounselResponse

router = APIRouter(tags=["counsel"])

# 상담 1건 전체(접수·법령·대응안·교차검토)에 쓰는 최대 시간
COUNSEL_DEADLINE = llm_mod._env_seconds("COUNSEL_DEADLINE", 30.0)
TIMEOUT_DETAIL = "AI 답변이 시간 안에 오지 않았어요. 아래 기본 안내를 먼저 보고, 잠시 뒤 다시 시도해 주세요."


# main.py 에서 app.dependency_overrides 로 실제 객체를 끼운다 (README 참고)
def get_llm() -> StructuredLLM:
    raise RuntimeError("get_llm 이 연결되지 않았어요")


def get_law_source() -> LawSource:
    raise RuntimeError("get_law_source 가 연결되지 않았어요")


def get_reviewer() -> Reviewer | NoReviewer:
    """교차검토 AI. main.py 가 make_reviewer() 로 끼운다. 안 끼우면 검토 없음."""
    return NoReviewer()


@router.post("/counsel", response_model=CounselResponse)
async def counsel(
    req: CounselRequest,
    llm: StructuredLLM = Depends(get_llm),
    laws: LawSource = Depends(get_law_source),
    reviewer: Reviewer | NoReviewer = Depends(get_reviewer),
) -> CounselResponse:
    try:
        with llm_mod.deadline(COUNSEL_DEADLINE):
            return await asyncio.wait_for(run_counsel(req, llm, laws, reviewer), COUNSEL_DEADLINE)
    except (asyncio.TimeoutError, LLMTimeout):
        raise HTTPException(status_code=504, detail=TIMEOUT_DETAIL) from None
    except LLMRateLimited:
        raise HTTPException(status_code=429, detail="AI 사용량이 한도에 닿았어요. 몇 분 뒤에 다시 시도해 주세요. 급한 일은 아래 기본 안내를 먼저 봐 주세요.") from None
    except LLMBusy:
        raise HTTPException(status_code=503, detail="지금 AI가 몰려 있어요(사용량 한도나 과부하). 1분쯤 뒤에 다시 시도해 주세요.")
    except LLMRefused:
        raise HTTPException(status_code=502, detail="AI 가 이번 질문에 답하지 않았어요. 문장을 바꿔 다시 시도해 주세요.")
    except Exception as e:  # 사용자 글이 오류 메시지에 섞여 나가지 않게 종류만 알린다
        raise HTTPException(status_code=500, detail=f"상담 처리 중 문제가 생겼어요 ({type(e).__name__})") from None
