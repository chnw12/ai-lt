"""자주 쓰는 법령을 미리 캐시에 받아 둔다. 공개 법령 이름·조문 번호만 조회하고 사용자 글은 쓰지 않는다.

캐시의 만료 규칙(6시간, KST 날짜가 바뀌면 다시 받기)은 law_source 그대로다. 주기적으로 같은 검색을 해서
만료된 것만 다시 받게 한다.
"""
from __future__ import annotations

import asyncio
import logging

from . import fraud_types
from .law_source import LawSource
from .pipeline import BASE_QUERIES, NOTICE_QUERIES, RENAMED

log = logging.getLogger("counsel.prewarm")
INTERVAL_SEC = 15 * 60
EXTRA = ["민사집행법 제24조", "소송촉진 등에 관한 특례법 제34조"]  # 접수 AI 가 자주 고르는 조문


def queries() -> list[str]:
    out: list[str] = []
    groups = [*BASE_QUERIES.values(), NOTICE_QUERIES, *fraud_types.TYPE_QUERIES.values(), EXTRA]
    for g in groups:
        for q in g:
            q = RENAMED.get(q, q)
            if q not in out:
                out.append(q)
    return out


async def warm_once(laws: LawSource) -> tuple[int, int]:
    """(받은 수, 실패 수). 하나가 실패해도 나머지는 계속 받는다. 한 번에 하나씩이라 상담 요청을 밀어내지 않는다."""
    ok = failed = 0
    for q in queries():
        try:
            await laws.search(q, limit=1)
            ok += 1
        except asyncio.CancelledError:
            raise
        except Exception as e:
            failed += 1
            log.warning("법령 예열 실패: %s → %s", q, type(e).__name__)
    return ok, failed


async def keep_warm(laws: LawSource) -> None:
    while True:
        await warm_once(laws)
        await asyncio.sleep(INTERVAL_SEC)
