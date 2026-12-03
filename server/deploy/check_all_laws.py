"""코드에 적힌 모든 법령 이름·조문 번호를 법제처 현행과 대조하는 점검 도구.
(개정으로 이름이 바뀌거나 폐지·조문이 옮겨졌는지 한 번에 보려고 만들었다. 사용자 데이터는 쓰지 않고 법령 이름만 보낸다.)

사용:  cd /opt/ai-lt/server && set -a && . /etc/ai-lt/env && set +a && PYTHONPATH=. .venv/bin/python deploy/check_all_laws.py
옵션:  --quiet  (일치하는 것은 생략하고 문제가 있는 것만 보여줌)

찍는 것:
 1) 법령 이름 표: 코드에 적힌 이름 / 법제처 현행 이름 / 시행일 / 판정(일치·다름·못 찾음)
 2) 조문 표: 조문 있음·없음, 법제처의 조문 제목, '삭제' 조문인지
코드 속 법령은 (a) 조회 목록 변수들(BASE_QUERIES, OUTCOMES, TYPES 등)과 (b) 소스 글 속 "○○법 제N조" 표기를 모두 모은다.
"""
from __future__ import annotations

import asyncio
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]  # 저장소 맨 위 (server/ 와 app/ 가 있는 곳)

from counsel import fraud_types, followup, pipeline, qa  # noqa: E402
from counsel.law_source import LAW_ALIASES, LawGoKrSource, canonical_law, mask_oc, parse_ref  # noqa: E402

_PAT = re.compile(r"([가-힣][가-힣 ·ㆍ]*?(?:법|법률|령|규칙))\s*제\s*(\d+)\s*조(?:\s*의\s*(\d+))?")


def _clean(name: str) -> str:
    """"항고 기한은 공소청법" 처럼 앞말이 붙은 것은 조사(은·는·을·를) 뒤만 쓴다."""
    toks = name.split()
    for i in range(len(toks) - 2, -1, -1):
        if toks[i].endswith(("은", "는", "을", "를")):
            return " ".join(toks[i + 1:])
    return name


def retired_names() -> set[str]:
    """pipeline.RENAMED 의 옛 이름. 폐지된 게 정상이라 문제로 세지 않는다."""
    return {canonical_law(old.rsplit(" 제", 1)[0]) for old in pipeline.RENAMED}


def collect() -> tuple[dict[str, set[str]], dict[tuple[str, int, int | None], set[str]]]:
    laws: dict[str, set[str]] = {}
    arts: dict[tuple[str, int, int | None], set[str]] = {}

    def add_ref(q: str, where: str) -> None:
        ref = parse_ref(q)
        if ref:
            law, no, sub = ref
            laws.setdefault(law, set()).add(where)
            arts.setdefault((law, no, sub), set()).add(where)

    for stage, qs in pipeline.BASE_QUERIES.items():
        for q in qs:
            add_ref(q, f"pipeline:{stage}")
    for q in pipeline.NOTICE_QUERIES:
        add_ref(q, "pipeline:통지서")
    for old, new in pipeline.RENAMED.items():
        laws.setdefault(canonical_law(old.rsplit(" 제", 1)[0]), set()).add("pipeline:RENAMED(옛 이름)")
        add_ref(new, "pipeline:RENAMED(바꾼 뒤)")
    for k, o in followup.OUTCOMES.items():
        for q in o.queries:
            add_ref(q, f"followup:{k}")
    for k, t in fraud_types.TYPES.items():
        for q in t.queries:
            add_ref(q, f"fraud_types:{k}")
    for _, qs in qa.TOPIC_QUERIES:
        for q in qs:
            add_ref(q, "qa:TOPIC_QUERIES")
    for _, law, _ in qa.TOPIC_SEARCH:
        laws.setdefault(canonical_law(law), set()).add("qa:TOPIC_SEARCH")
    for short, full in LAW_ALIASES.items():
        laws.setdefault(full, set()).add("law_source:LAW_ALIASES")
    # 소스 글 속 표기 (서버 파이썬 + 앱 다트). 조회 목록에 없는 글 속 언급도 잡는다.
    files = list((ROOT / "server" / "counsel").glob("*.py")) + list((ROOT / "app" / "lib").rglob("*.dart"))
    for f in files:
        for m in _PAT.finditer(f.read_text(encoding="utf-8")):
            law = canonical_law(_clean(m.group(1).strip()))
            sub = int(m.group(3)) if m.group(3) else None
            laws.setdefault(law, set()).add(f"글:{f.name}")
            arts.setdefault((law, int(m.group(2)), sub), set()).add(f"글:{f.name}")
    return laws, arts


def _short(where: set[str], n: int = 3) -> str:
    w = sorted(where)
    return ", ".join(w[:n]) + (f" 외 {len(w) - n}" if len(w) > n else "")


def _norm(s: str) -> str:
    return s.replace(" ", "")


async def main(quiet: bool) -> None:
    laws, arts = collect()
    src = LawGoKrSource()
    info: dict[str, tuple[str, str | None, str]] = {}  # 코드 이름 → (판정, mst, 현행 이름)
    retired = retired_names()

    print("=== 1) 법령 이름 (코드에 적힌 이름 ↔ 법제처 현행) ===")
    for law in sorted(laws):
        try:
            found = await src._search_laws(law)
        except Exception as e:
            print(f"  ?  {law} → 조회 오류 {type(e).__name__}: {mask_oc(str(e))[:100]}")
            info[law] = ("오류", None, "")
            continue
        exact = [x for x in found if _norm(x.get("법령명한글") or "") == _norm(law)]
        cur = [x for x in exact if x.get("현행연혁코드", "현행") == "현행"] or exact
        if cur:
            mst = str(cur[0].get("법령일련번호"))
            when = ""
            try:
                await src._articles(mst)
                when = str(src._info.get(mst, {}).get("시행일자", ""))
            except Exception:
                pass
            info[law] = ("일치", mst, law)
            if not quiet:
                print(f"  ✓  {law}  (시행 {when or '?'})  ← {_short(laws[law])}")
            continue
        # 정확히 같은 이름이 없음 → 비슷한 이름을 보여준다 (개정으로 이름이 바뀐 경우)
        near = sorted({(x.get("법령명한글") or "") for x in found
                       if not (x.get("법령명한글") or "").endswith(("시행령", "시행규칙"))})[:5]
        if not near:
            short = " ".join(law.split()[:2])
            try:
                found2 = await src._search_laws(short) if short != law else []
            except Exception:
                found2 = []
            near = sorted({(x.get("법령명한글") or "") for x in found2
                           if not (x.get("법령명한글") or "").endswith(("시행령", "시행규칙"))})[:5]
        if law in retired:  # 일부러 남겨 둔 옛 이름(폐지·이관). 현행 법령에 없는 게 정상
            info[law] = ("폐지", None, "")
            if not quiet:
                print(f"  ○  {law}  → 폐지된 옛 이름 (의도됨, pipeline.RENAMED)  ← {_short(laws[law])}")
            continue
        status = "다름" if near else "못 찾음"
        info[law] = (status, None, near[0] if near else "")
        print(f"  ✗  {law}  → {status}. 법제처 비슷한 이름: {near or '없음 (폐지됐거나 이름이 크게 바뀜)'}  ← {_short(laws[law])}")

    print("\n=== 2) 조문 (있음·없음, 조문 제목, 삭제 여부) ===")
    bad = 0
    for (law, no, sub) in sorted(arts, key=lambda k: (k[0], k[1], k[2] or 0)):
        label = f"{law} 제{no}조" + (f"의{sub}" if sub else "")
        status, mst, _ = info.get(law, ("?", None, ""))
        if status == "폐지":
            if not quiet:
                print(f"  ○  {label}: 폐지된 옛 이름이라 확인 안 함 (의도됨)")
            continue
        if status != "일치":
            print(f"  -  {label}: 법령 이름이 일치하지 않아 확인 못 함 ({status})")
            bad += 1
            continue
        try:
            units = await src._articles(mst)
        except Exception as e:
            print(f"  ?  {label}: 조회 오류 {type(e).__name__}")
            bad += 1
            continue
        hit = next((u for u in units if str(u.get("조문번호")) == str(no)
                    and ((str(u.get("조문가지번호")) if u.get("조문가지번호") else None) == (str(sub) if sub else None))), None)
        if not hit:
            print(f"  ✗  {label}: 조문 없음 (조문이 옮겨졌거나 삭제됨)  ← {_short(arts[(law, no, sub)])}")
            bad += 1
            continue
        text = (hit.get("조문내용") or "").strip()
        deleted = "삭제" in text[:30] and len(text) < 40
        title = hit.get("조문제목") or ""
        if deleted:
            bad += 1
        if deleted or not quiet:
            print(f"  {'✗' if deleted else '✓'}  {label}({title}){'  ← 삭제된 조문' if deleted else ''}  ← {_short(arts[(law, no, sub)])}")
    print(f"\n요약: 법령 {len(laws)}개 중 이름 문제 {sum(1 for v in info.values() if v[0] not in ('일치', '폐지'))}개, 조문 {len(arts)}개 중 문제 {bad}개")


if __name__ == "__main__":
    asyncio.run(main("--quiet" in sys.argv))
