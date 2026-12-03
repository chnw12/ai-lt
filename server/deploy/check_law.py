"""법제처 조회가 이 서버에서 되는지 확인하는 점검 도구 (사용자 데이터는 안 쓰고 법령 이름만 보냄).

사용:  cd /opt/ai-lt/server && set -a && . /etc/ai-lt/env && set +a
       .venv/bin/python deploy/check_law.py "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법" 환급 피해구제
첫 칸은 법령 이름, 뒤는 조문 제목·내용에서 찾을 말(여러 개 가능). 키(LAW_OC)는 출력하지 않는다.
"""
import asyncio
import logging
import sys

from counsel.law_source import LawGoKrSource, canonical_law, mask_oc


async def main(law: str, kws: list[str]) -> None:
    logging.basicConfig(level=logging.INFO, format="  [로그] %(message)s")
    src = LawGoKrSource()
    law = canonical_law(law)
    print(f"1) 법령 이름: {law}")
    try:
        mst = await src._find_mst(law)
    except Exception as e:
        print(f"   → 조회 오류: {type(e).__name__}: {mask_oc(str(e))[:150]}")
        return
    print(f"   → 일련번호: {mst or '못 찾음'}")
    if not mst:
        return
    arts = await src._articles(mst)
    print(f"2) 조문 {len(arts)}개 받음")
    if kws:
        found = await src.search_topic(law, kws, limit=5)
        print(f"3) 키워드 {kws} 로 찾은 조문 {len(found)}개")
        for a in found:
            print(f"   - {a.title}")
    else:
        for u in arts[:8]:
            print(f"   - 제{u.get('조문번호')}조 {u.get('조문제목') or ''}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    asyncio.run(main(sys.argv[1], sys.argv[2:]))
