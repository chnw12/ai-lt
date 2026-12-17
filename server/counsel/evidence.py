"""증거 사진·파일에서 폰이 읽은 글을 정리 (12/11). POST /evidence/read

사진 원본은 서버로 오지 않는다. 앱이 폰 안에서 사진을 가리고(사용자가 상자로 가림), 글자를 읽고(ML Kit),
한 번 더 이름·번호를 ■■■ 로 가린 '글'만 보낸다. 서버는 그 글이 사기 증거로 볼 만한지와 한 줄 설명만 돌려준다.
저장하지 않는다. 이 파일을 빼려면: __init__.py 와 main.py 에서 evidence_router 를 지우면 된다.
"""
from __future__ import annotations

import re
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from .llm import LLMBusy, LLMRefused, StructuredLLM
from .korean import KOREAN_ONLY, is_mixed
from .redact import redact
from .router import get_llm

Kind = Literal["transfer", "chat", "contract", "ad", "other", "unrelated"]
KIND_LABEL = {
    "transfer": "송금·입금 내역",
    "chat": "대화 캡처(카톡·문자)",
    "contract": "계약서·영수증",
    "ad": "판매글·광고",
    "other": "기타 증거",
    "unrelated": "증거로 보기 어려움",
}


class EvidenceReadRequest(BaseModel):
    text: str = Field(max_length=6000)  # 폰에서 읽고 가린 글 (빈 글도 허용: 글자 없는 사진)


class EvidenceReadResponse(BaseModel):
    kind: Kind
    label: str
    note: str  # 한 줄 설명 (예: "12월 3일 35만원 이체 내역")
    usable: bool  # 증거 목록에 넣을 만한가


class ReadOut(BaseModel):
    kind: Kind = Field(description="transfer 송금·입금 내역 / chat 대화 캡처 / contract 계약서·영수증 / ad 판매글·광고 / other 사기와 관련은 있으나 위에 안 맞음 / unrelated 사기 증거와 무관(풍경·음식·밈 등)")
    note: str = Field(description="글에 실제로 있는 날짜·금액·내용만으로 쓴 한 줄(40자 이내). 없는 내용은 쓰지 마라")


SYSTEM = """너는 사기 피해자 앱의 '증거 분류' 담당이다. 입력은 사진에서 읽은 글(이름·번호는 ■■■ 로 가려짐)이다.
글이 사기 피해 증거(송금 내역, 대화, 계약·영수증, 판매글)로 볼 만한지 kind 를 고르고, 글에 있는 사실만으로 한 줄 note 를 쓴다.
글이 뜻이 없거나 사기와 무관하면 unrelated. 가린 내용을 추측하지 마라. 법률 판단은 하지 않는다.""" + KOREAN_ONLY

# AI 없이도 거르는 규칙 (글이 너무 짧거나 관련 낱말이 하나도 없으면 AI 에 묻지 않는다)
RELATED = ("송금", "이체", "입금", "계좌", "원", "카카오", "카톡", "문자", "대화", "거래", "판매", "구매", "택배",
           "환불", "계약", "영수", "투자", "수익", "대출", "보내", "안전", "결제", "은행", "채팅")


def enough_text(text: str) -> bool:
    t = re.sub(r"\s+", "", text)
    return len(t) >= 12 and any(w in t for w in RELATED)


router = APIRouter(tags=["evidence"])


@router.post("/evidence/read", response_model=EvidenceReadResponse)
async def read_evidence(req: EvidenceReadRequest, llm: StructuredLLM = Depends(get_llm)) -> EvidenceReadResponse:
    text = redact(req.text)[0]
    if not enough_text(text):
        return EvidenceReadResponse(kind="unrelated", label=KIND_LABEL["unrelated"],
                                    note="글자가 거의 없거나 송금·대화 내용이 보이지 않아요", usable=False)
    try:
        out = await llm.ask(SYSTEM, f"사진에서 읽은 글:\n{text}", ReadOut, max_tokens=400)
    except LLMBusy:
        raise HTTPException(status_code=503, detail="지금 AI가 몰려 있어요. 잠시 뒤 다시 시도해 주세요.")
    except LLMRefused:
        raise HTTPException(status_code=502, detail="AI 가 이 글을 읽지 않았어요.")
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"읽는 중 문제가 생겼어요 ({type(e).__name__})") from None
    note = redact(out.note)[0][:60]
    if is_mixed(note, text):
        note = "읽은 글을 확인해 주세요"
    return EvidenceReadResponse(kind=out.kind, label=KIND_LABEL[out.kind], note=note, usable=out.kind != "unrelated")
