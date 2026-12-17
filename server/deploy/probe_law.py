"""법제처 조회만 반복해서 성공률·시간을 잰다 (AI 호출 없음, 사용자 데이터 없음).

사용:  cd <server 폴더> && set -a && . /etc/ai-lt/env && set +a && .venv/bin/python deploy/probe_law.py 20
매번 새로 연결해(캐시 없음) 기본 조문들을 조회한다. 옛 코드에서도 그대로 돈다.
"""
import asyncio
import collections
import logging
import sys
import time

from counsel.law_source import LawGoKrSource

QUERIES = ["형법 제347조", "형사소송법 제223조", "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법 제3조",
           "형사소송법 제245조의7", "소송촉진 등에 관한 특례법 제25조"]


async def main(rounds: int) -> None:
    logging.basicConfig(level=logging.WARNING, format="  [로그] %(message)s")
    for name in ("httpx", "httpcore"):
        logging.getLogger(name).setLevel(logging.CRITICAL)
    ok, total, errors, times = 0, 0, collections.Counter(), []
    for i in range(rounds):
        src = LawGoKrSource()
        for q in QUERIES:
            total += 1
            t = time.monotonic()
            try:
                if await src.search(q, limit=1):
                    ok += 1
                else:
                    errors[f"{q}: 결과 없음"] += 1
            except Exception as e:
                errors[f"{q}: {type(e).__name__} {getattr(e, 'kind', '')}"] += 1
            times.append(time.monotonic() - t)
        await asyncio.sleep(1)
    print(f"성공 {ok}/{total} ({ok / total:.0%}), 평균 {sum(times) / len(times):.2f}초, 최장 {max(times):.2f}초")
    for k, n in errors.most_common():
        print(f"  {n}회 {k}")


if __name__ == "__main__":
    asyncio.run(main(int(sys.argv[1]) if len(sys.argv) > 1 else 20))
