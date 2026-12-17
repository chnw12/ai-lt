"""법제처에서 조문과 부칙 원문을 그대로 출력 (확인용. 사용자 데이터 없음).

사용:  cd <server> && set -a && . /etc/ai-lt/env && set +a && PYTHONPATH=. python deploy/show_law.py
"""
import asyncio

from counsel.law_source import TELECOM_LAW, LawGoKrSource


async def main() -> None:
    src = LawGoKrSource()
    for law, q in ((TELECOM_LAW, "제2조"), ("형사소송법", "제245조의7")):
        for a in await src.search(f"{law} {q}", limit=1):
            print(f"\n=== {a.title}\n{a.text}")
    mst = await src._find_mst("형사소송법")
    doc = await src._get("lawService.do", {"OC": src._oc, "target": "law", "type": "JSON", "MST": mst}, "법령", "부칙")
    print("\n=== 형사소송법 부칙 중 245조의7 이 나오는 것")
    units = doc.get("부칙", {}).get("부칙단위", [])
    for u in units if isinstance(units, list) else [units]:
        text = str(u.get("부칙내용"))
        if "245조의7" in text:
            print(u.get("부칙공포일자"), u.get("부칙공포번호"))
            print(text.replace("', '", "\n").replace("'], ['", "\n"))


asyncio.run(main())
