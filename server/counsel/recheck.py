"""실패한 법령만 다시 조회한다. POST /laws/recheck (AI 를 부르지 않는다)

받는 것은 조문 검색어("형법 제347조")와 앞선 상태뿐이다. 사용자 글은 받지 않는다.
새로 받은 조문은 답을 만들 때 쓰이지 않았으므로 전체 검증은 '완료'가 되지 않는다.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from .law_source import LawSource, normalize_query, parse_ref
from .pipeline import lookup
from .router import get_law_source
from .schemas import Check, Citation, Verification

NOTE = "새로 확인한 조문은 이 답을 만들 때 쓰이지 않았어요. 기한이 걸린 일이면 상담을 다시 받아 주세요."


class RecheckRequest(BaseModel):
    queries: list[str] = Field(min_length=1, max_length=7)
    law_count: int = Field(default=0, ge=0, le=20)
    citation: Check = "held"
    review: Check = "held"


class RecheckResponse(BaseModel):
    articles: list[Citation]
    verification: Verification
    note: str = ""


router = APIRouter(tags=["law"])


@router.post("/laws/recheck", response_model=RecheckResponse)
async def recheck(req: RecheckRequest, laws: LawSource = Depends(get_law_source)) -> RecheckResponse:
    queries = [normalize_query(q) for q in req.queries if len(q) <= 80 and parse_ref(q)]
    auths, failed = await lookup(laws, queries, limit=1)
    articles = [Citation(id=a.id, title=a.title, quote=" ".join(a.text.split())[:200], url=a.url) for a in auths.values()]
    count = req.law_count + len(articles)
    law = "failed" if count == 0 else ("partial" if failed else "done")
    citation = "held" if law == "failed" else ("failed" if req.citation in ("held", "failed") else req.citation)
    overall = "held" if law == "failed" or citation == "failed" or req.review == "held" else "partial"
    v = Verification(law=law, law_count=count, citation=citation, review=req.review, overall=overall, failed_queries=failed)
    return RecheckResponse(articles=articles, verification=v, note=NOTE if articles else "")
