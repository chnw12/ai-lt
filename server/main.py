"""AI 변호인단 서버. 실행: uvicorn main:app --host 127.0.0.1 --port 8000
앞단 Caddy/nginx 가 https 로 받아 넘겨준다. 서버는 사건 내용을 저장하지 않는다.
"""
from __future__ import annotations

import asyncio
import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI

from counsel import counsel_router, draft_router, evidence_router, followup_router, qa_router, recheck_router, status_router
from counsel.law_source import LawGoKrSource, make_law_source
from counsel.prewarm import keep_warm
from counsel.llm import make_llm
from counsel.review import make_reviewer
from counsel.router import get_law_source, get_llm, get_reviewer

try:  # .env 파일이 있으면 읽는다 (systemd EnvironmentFile 을 쓰면 없어도 됨)
    from dotenv import load_dotenv

    load_dotenv()
except ImportError:
    pass

# 요청 본문이 로그에 찍히지 않도록 접근 로그는 주소·상태만 (uvicorn 기본 형식)
logging.getLogger("httpx").setLevel(logging.WARNING)


@asynccontextmanager
async def lifespan(app: FastAPI):
    llm = make_llm()
    laws = make_law_source()
    app.dependency_overrides[get_llm] = lambda: llm
    app.dependency_overrides[get_law_source] = lambda: laws
    reviewer = make_reviewer()  # 교차검토 (REVIEW_PROVIDER, 키 없으면 '검토 보류')
    app.state.reviewer_name = reviewer.name + (" (키 없음)" if type(reviewer).__name__ == "_MissingKey" else "")
    app.dependency_overrides[get_reviewer] = lambda: reviewer
    # 자주 쓰는 법령을 뒤에서 받아 둔다. 기다리지 않으므로 실패하거나 늦어도 서버는 뜬다.
    warm = None
    if isinstance(laws, LawGoKrSource) and os.getenv("LAW_PREWARM", "1") != "0":
        warm = asyncio.create_task(keep_warm(laws))
    try:
        yield
    finally:
        if warm is not None:
            warm.cancel()


app = FastAPI(title="AI 변호인단", lifespan=lifespan, docs_url=None if os.getenv("ENV") == "prod" else "/docs")


@app.get("/health")
async def health() -> dict:
    return {
        "ok": True,
        "ai": os.getenv("AI_PROVIDER", "gemini"),
        "law": os.getenv("LAW_SOURCE", "api"),
        "review": getattr(app.state, "reviewer_name", ""),
    }


app.include_router(counsel_router)
app.include_router(recheck_router)  # 실패한 법령만 다시 조회 (AI 없음)
app.include_router(followup_router)  # 5주차: 결과별 후속 안내
app.include_router(qa_router)  # 5주차: 일반 법률 질문
app.include_router(draft_router)  # 5주차: 서류 초안 AI 다듬기
app.include_router(status_router)  # 5주차: 사건 조회 화면 읽기
app.include_router(evidence_router)  # 12/11: 증거 사진에서 폰이 읽은 글 분류
