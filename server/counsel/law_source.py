"""법령 조회. 두 가지 방법 중 env 로 고른다: LAW_SOURCE=api | mcp

- api: 법제처 Open API(law.go.kr/DRF)를 서버가 직접 부른다. 호출이 확인된 방법이라 기본값.
- mcp: korean-law-mcp 를 `npx -y korean-law-mcp` 자식 프로세스(stdio)로 띄워 부른다.
       도구 이름·응답 모양은 서버에서 tools/list 로 확인한 뒤 McpLawSource 를 맞춰야 한다.

AI 는 여기서 받은 조문 원문 안의 문장만 인용할 수 있다 (citation_check 가 확인).
검색어는 "형사소송법 제260조" 처럼 법령명+조문 형태로 받는다. 없는 조문이면 빈 결과.
"""
from __future__ import annotations

import asyncio
import difflib
import logging
import os
import re
import shlex
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any, Protocol

import httpx


_OC_PARAM = re.compile(r"(OC=)[^&\s\"']+", re.I)


def mask_oc(text: str) -> str:
    """법제처 인증값(OC)을 글에서 가린다. 주소가 로그·오류 글에 그대로 찍히지 않게."""
    return _OC_PARAM.sub(r"\1***", text)


class _MaskOC(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        try:
            record.msg = mask_oc(record.getMessage())
            record.args = ()
        except Exception:
            pass
        return True


for _name in ("httpx", "httpcore"):  # httpx 가 요청 주소를 INFO 로 찍는다
    logging.getLogger(_name).addFilter(_MaskOC())

log = logging.getLogger("counsel.law")  # 법령 이름·조문 번호·오류 종류만 남긴다(사용자 글은 여기 오지 않음)


@dataclass(frozen=True)
class Authority:
    id: str  # 예: "law:형사소송법:제260조"
    title: str  # 예: "형사소송법 제260조(재정신청)"
    text: str  # 조문 원문
    url: str | None = None


class LawLookupError(RuntimeError):
    """조회 자체가 실패함 (조문이 없는 것과 다르다). kind: timeout | network | rate_limit | server | http | parse"""

    def __init__(self, kind: str) -> None:
        super().__init__(kind)
        self.kind = kind


# 평소 조회는 1초 안(서버 측정 평균 0.46초, 최장 0.79초). 시도 4초 × 3번 + 대기 1.5초 = 13.5초 < 전체 15초
RETRY_WAITS = (0.5, 1.0)  # 일시 오류만 두 번 더
ATTEMPT_TIMEOUT = 4.0
MAX_CONCURRENT = 3  # 법제처에 동시에 보내는 요청 수 (모든 사용자 합쳐)
CACHE_SECONDS = 6 * 3600
_KST = timezone(timedelta(hours=9))


def _today() -> str:
    return datetime.now(_KST).date().isoformat()


class _Cache:
    """성공한 조회만 담는다. 6시간이 지나거나 날짜(KST)가 바뀌면 다시 받는다 — 시행일 0시에 바뀐 법이 반영되게."""

    def __init__(self) -> None:
        self._d: dict = {}

    def get(self, key):
        hit = self._d.get(key)
        if hit and hit[1] == _today() and time.monotonic() - hit[2] < CACHE_SECONDS:
            return True, hit[0]
        return False, None

    def put(self, key, value) -> None:
        self._d[key] = (value, _today(), time.monotonic())


class LawSource(Protocol):
    async def search(self, query: str, limit: int = 3) -> list[Authority]: ...


_REF = re.compile(r"^\s*(?P<law>[가-힣A-Za-z0-9·ㆍ\s]+?(?:법|법률|령|규칙))\s*제\s*(?P<no>\d+)\s*조(?:\s*의\s*(?P<sub>\d+))?\s*$")


# AI 가 줄임말로 쓰는 법령 이름 → 법제처 정식 이름. 법제처 검색은 이름이 정확히 같아야 찾는다(12/3 폰 테스트:
# "보이스피싱 피해금 환급" 질문에서 조문을 하나도 못 찾음).
# 법제처 현행 이름이 바뀌었다: "피해금 환급" → "피해자산 환급" (12/3 서버에서 확인). 옛 이름·줄임말은 모두 현행 이름으로.
TELECOM_LAW = "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"
LAW_ALIASES = {
    "통신사기피해환급법": TELECOM_LAW,
    "전기통신금융사기피해환급법": TELECOM_LAW,
    "전기통신금융사기 피해금 환급에 관한 특별법": TELECOM_LAW,
    "전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법": TELECOM_LAW,
    "보이스피싱법": TELECOM_LAW,
    "소송촉진법": "소송촉진 등에 관한 특례법",
    "소촉법": "소송촉진 등에 관한 특례법",
    "형소법": "형사소송법",
    "특경법": "특정경제범죄 가중처벌 등에 관한 법률",
    "특정경제범죄법": "특정경제범죄 가중처벌 등에 관한 법률",
    "범죄피해자보호법": "범죄피해자 보호법",
    "정보통신망법": "정보통신망 이용촉진 및 정보보호 등에 관한 법률",
    "전자상거래법": "전자상거래 등에서의 소비자보호에 관한 법률",
    "유사수신법": "유사수신행위의 규제에 관한 법률",
}
_ALIAS_NOSPACE = {k.replace(" ", ""): v for k, v in LAW_ALIASES.items()}


def canonical_law(name: str) -> str:
    return _ALIAS_NOSPACE.get(name.replace(" ", ""), name)


def parse_ref(query: str) -> tuple[str, int, int | None] | None:
    m = _REF.match(query)
    if not m:
        return None
    law = canonical_law(" ".join(m.group("law").split()))
    return law, int(m.group("no")), (int(m.group("sub")) if m.group("sub") else None)


def normalize_query(query: str) -> str:
    """"법령명 제N조" 를 정식 법령 이름으로 바꾼다. 줄임말·옛 이름으로 찾아도 결과 id 와 같은 글자가 되게."""
    ref = parse_ref(query)
    if ref is None:
        return query.strip()
    law, no, sub = ref
    return f"{law} {article_label(no, sub)}"


def article_label(no: int, sub: int | None) -> str:
    return f"제{no}조" + (f"의{sub}" if sub else "")


def _as_list(x: Any) -> list:
    if x is None:
        return []
    return x if isinstance(x, list) else [x]


def _flatten_article(unit: dict) -> str:
    """조문단위 → 조문내용 + 항내용 + 호내용 + 목내용 을 한 글로"""
    parts: list[str] = []

    def add(v: Any) -> None:
        if isinstance(v, str) and v.strip():
            parts.append(v.strip())
        elif isinstance(v, list):  # 내용이 줄 목록으로 오는 경우
            for x in v:
                add(x)

    add(unit.get("조문내용"))
    for hang in _as_list(unit.get("항")):
        add(hang.get("항내용"))
        for ho in _as_list(hang.get("호")):
            add(ho.get("호내용"))
            for mok in _as_list(ho.get("목")):
                add(mok.get("목내용"))
    return "\n".join(parts)


class LawGoKrSource:
    """법제처 Open API 직접 호출.

    확인된 것: lawSearch.do (OC, target=law, type=JSON, query)
    아직 안 써 본 것: lawService.do 본문 조회. 응답 필드 이름(법령/조문/조문단위/조문번호/조문내용/항…)은
    법제처 문서 기준으로 짰고, 서버에서 한 번 실제로 불러 보고 맞춰야 한다. (README '처음 확인할 것')
    법령 본문은 공개 자료라 메모리에 캐시한다. 사용자 데이터는 여기 들어오지 않는다.
    """

    BASE = "http://www.law.go.kr/DRF"

    def __init__(self, oc: str | None = None, client: httpx.AsyncClient | None = None) -> None:
        self._oc = oc or os.environ["LAW_OC"]
        self._client = client or httpx.AsyncClient(timeout=ATTEMPT_TIMEOUT)  # 서버가 뜨는 동안 하나를 계속 쓴다
        self._mst_cache = _Cache()
        self._locks: dict[str, asyncio.Lock] = {}
        self._slots = asyncio.Semaphore(MAX_CONCURRENT)
        self._official: dict[str, str] = {}  # 찾는 이름 → 법제처가 돌려준 정식 이름 (화면·인용에는 이 이름을 쓴다)
        self._law_cache = _Cache()
        self._info: dict[str, dict] = {}  # MST → 기본정보(시행일자 등). 점검 도구용

    async def _get(self, path: str, params: dict, top: str, what: str) -> dict:
        """일시 오류는 다시 시도. 실패는 LawLookupError 로 알리고 아무것도 캐시하지 않는다.
        로그에는 법령 이름(what)·오류 종류·상태코드·걸린 시간만 남긴다."""
        attempts = len(RETRY_WAITS) + 1
        for n in range(1, attempts + 1):
            started, status, retry = time.monotonic(), "-", True
            try:
                async with self._slots:
                    r = await asyncio.wait_for(
                        self._client.get(f"{self.BASE}/{path}", params=params), ATTEMPT_TIMEOUT)
                status = r.status_code
                if r.status_code == 429:
                    kind = "rate_limit"
                elif r.status_code >= 500:
                    kind = "server"
                elif r.status_code != 200:
                    kind, retry = "http", False
                else:
                    try:
                        body = r.json()
                        doc = body.get(top) if isinstance(body, dict) else None
                    except ValueError:
                        doc = None
                    if isinstance(doc, dict):
                        return doc
                    kind = "parse"  # 200 인데 안내 페이지·오류 글이 오는 경우
            except (httpx.TimeoutException, asyncio.TimeoutError):
                kind = "timeout"
            except httpx.TransportError:
                kind = "network"
            log.warning("법제처 조회 실패 [%s] %s 상태=%s 시도 %d/%d %.1f초",
                        kind, what, status, n, attempts, time.monotonic() - started)
            if not retry or n == attempts:
                raise LawLookupError(kind)
            await asyncio.sleep(RETRY_WAITS[n - 1])

    async def _search_laws(self, query: str) -> list[dict]:
        out: list[dict] = []
        for page in range(1, 4):
            doc = await self._get(
                "lawSearch.do",
                {"OC": self._oc, "target": "law", "type": "JSON", "query": query, "display": 100, "page": page},
                "LawSearch", f"법령 검색={query}",
            )
            laws = _as_list(doc.get("law"))
            out += laws
            if len(laws) < 100:
                break
        return out

    async def _find_mst(self, law_name: str) -> str | None:
        async with self._locks.setdefault("이름:" + law_name, asyncio.Lock()):  # 같은 법 이름은 한 번만 검색
            return await self._find_mst_once(law_name)

    async def _find_mst_once(self, law_name: str) -> str | None:
        """법령 이름이 같은 현행 법령의 일련번호.
        "검찰청법" 처럼 이름이 다른 법령 이름 안에 들어가면 엉뚱한 법령이 먼저 나와서, 여러 쪽을 넘겨 보며 찾는다.
        정확히 같은 이름이 없으면(띄어쓰기·'피해 방지' 같은 표기 차이) 가장 비슷한 이름을 쓴다(시행령·시행규칙 제외)."""
        hit, cached = self._mst_cache.get(law_name)
        if hit:
            return cached
        want = law_name.replace(" ", "")
        mst = None
        words = law_name.split()
        queries = [law_name] + ([" ".join(words[:2])] if len(words) > 2 else [])
        for q in queries:
            laws = await self._search_laws(q)
            exact = [it for it in laws if (it.get("법령명한글") or "").replace(" ", "") == want]
            if not exact:
                near = [(difflib.SequenceMatcher(None, (it.get("법령명한글") or "").replace(" ", ""), want).ratio(), it)
                        for it in laws
                        if not (it.get("법령명한글") or "").endswith(("시행령", "시행규칙"))]
                near = [x for x in near if x[0] >= 0.85]
                if near:
                    best = max(near, key=lambda x: x[0])[1]
                    log.warning("법령 이름이 달라 가장 비슷한 것을 씀: 찾는 이름=%s → %s", law_name, best.get("법령명한글"))
                    exact = [best]
            current = [it for it in exact if it.get("현행연혁코드", "현행") == "현행"] or exact
            if current:
                mst = str(current[0].get("법령일련번호") or "") or None
                if mst and current[0].get("법령명한글"):
                    self._official[law_name] = current[0]["법령명한글"]
                break
        if not mst:
            log.warning("법제처에서 법령을 못 찾음: %s", law_name)
        self._mst_cache.put(law_name, mst)  # 검색이 정상이었을 때만 여기까지 온다
        return mst

    async def _articles(self, mst: str) -> list[dict]:
        async with self._locks.setdefault(mst, asyncio.Lock()):  # 같은 법을 동시에 여러 번 내려받지 않는다
            hit, cached = self._law_cache.get(mst)
            if hit:
                return cached
            doc = await self._get(
                "lawService.do", {"OC": self._oc, "target": "law", "type": "JSON", "MST": mst},
                "법령", f"법령 본문 MST={mst}",
            )
            if isinstance(doc.get("기본정보"), dict):
                self._info[mst] = doc["기본정보"]
            arts = doc.get("조문")
            units = _as_list(arts.get("조문단위")) if isinstance(arts, dict) else []
            units = [u for u in units if u.get("조문여부", "조문") == "조문"]
            if not units:  # 본문이 빈 응답은 "조문 없음"이 아니라 실패다. 캐시하지 않는다
                log.warning("법제처 조회 실패 [parse] 법령 본문 MST=%s 조문 0개", mst)
                raise LawLookupError("parse")
            self._law_cache.put(mst, units)
            return units

    def _authority(self, law: str, u: dict) -> Authority:
        """id 는 찾은 이름(law) 기준으로 두고(조회 결과 대조용), 사용자에게 보이는 제목·주소는 법제처 정식 이름으로."""
        name = self._official.get(law, law)
        no = int(u.get("조문번호"))
        sub = int(u["조문가지번호"]) if u.get("조문가지번호") else None
        label = article_label(no, sub)
        title = f"{name} {label}" + (f"({u['조문제목']})" if u.get("조문제목") else "")
        return Authority(id=f"law:{law}:{label}", title=title, text=_flatten_article(u),
                         url=f"https://www.law.go.kr/법령/{name}/{label}")

    async def search(self, query: str, limit: int = 3) -> list[Authority]:
        ref = parse_ref(query)
        if ref is None:
            return []
        law, no, sub = ref
        mst = await self._find_mst(law)
        if not mst:
            return []
        for u in await self._articles(mst):
            if str(u.get("조문번호")) != str(no):
                continue
            u_sub = u.get("조문가지번호")
            if (str(u_sub) if u_sub else None) != (str(sub) if sub else None):
                continue
            return [self._authority(law, u)]
        return []

    async def search_topic(self, law: str, keywords: list[str], limit: int = 3) -> list[Authority]:
        """조문 번호를 몰라도, 그 법의 조문 제목·내용에 키워드가 든 조문을 찾는다. (제목에 든 것을 먼저)
        번호가 개정으로 바뀌었거나 AI 가 번호를 틀려도 주제로 찾을 수 있게 하는 보조 수단."""
        law = canonical_law(law)
        mst = await self._find_mst(law)
        if not mst:
            return []
        scored: list[tuple[int, dict]] = []
        for u in await self._articles(mst):
            title = u.get("조문제목") or ""
            body = _flatten_article(u)
            score = 3 * sum(k in title for k in keywords) + sum(k in body for k in keywords)
            if score:
                scored.append((score, u))
        scored.sort(key=lambda x: -x[0])
        return [self._authority(law, u) for _, u in scored[:limit]]


class McpLawSource:
    """korean-law-mcp 를 stdio 자식 프로세스로 부른다. (요청마다 띄우면 느리니 서버 시작 때 한 번 띄우는 것을 권장)

    도구 이름(tool_name)과 인자/응답 모양은 아직 미확인. 서버에서 tools/list 결과를 보고
    tool_name, _args, _to_authorities 세 곳을 맞춘다.
    """

    def __init__(self, tool_name: str | None = None) -> None:
        self._tool = tool_name or os.getenv("LAW_MCP_TOOL", "get_law_article")

    def _args(self, law: str, label: str) -> dict:
        return {"lawName": law, "article": label}  # TODO: 실제 도구 인자 이름으로

    async def _call(self, args: dict) -> Any:
        from mcp import ClientSession, StdioServerParameters
        from mcp.client.stdio import stdio_client

        cmd = shlex.split(os.getenv("LAW_MCP_COMMAND", "npx -y korean-law-mcp"))
        params = StdioServerParameters(
            command=cmd[0],
            args=cmd[1:],
            env={**os.environ, "LAW_OC": os.environ["LAW_OC"]},
        )
        async with stdio_client(params) as (read, write):
            async with ClientSession(read, write) as session:
                await session.initialize()
                res = await session.call_tool(self._tool, args)
                if getattr(res, "structuredContent", None):
                    return res.structuredContent
                return "\n".join(getattr(c, "text", "") for c in res.content)

    async def search(self, query: str, limit: int = 3) -> list[Authority]:
        ref = parse_ref(query)
        if ref is None:
            return []
        law, no, sub = ref
        label = article_label(no, sub)
        raw = await self._call(self._args(law, label))
        return self._to_authorities(raw, law, label)[:limit]

    @staticmethod
    def _to_authorities(raw: Any, law: str, label: str) -> list[Authority]:
        # TODO: 실제 응답 모양에 맞추기. 지금은 글(text)로 오면 그대로 조문 원문으로 본다.
        text = raw if isinstance(raw, str) else (raw.get("text") or raw.get("조문내용") or "")
        if not text.strip():
            return []
        return [Authority(id=f"law:{law}:{label}", title=f"{law} {label}", text=text)]


class StaticLawSource:
    """테스트·발표 리허설용. 미리 넣어 둔 조문에서 찾는다 (가상 데이터만)."""

    def __init__(self, authorities: list[Authority]) -> None:
        self._all = authorities

    async def search_topic(self, law: str, keywords: list[str], limit: int = 3) -> list[Authority]:
        law = canonical_law(law)
        hits = [a for a in self._all if a.id.startswith(f"law:{law}:") and any(k in a.title or k in a.text for k in keywords)]
        return hits[:limit]

    async def search(self, query: str, limit: int = 3) -> list[Authority]:
        ref = parse_ref(query)
        if ref:
            law, no, sub = ref
            key = f"law:{law}:{article_label(no, sub)}"
            return [a for a in self._all if a.id == key][:limit]
        words = [w for w in query.split() if w]
        return [a for a in self._all if any(w in a.title or w in a.text for w in words)][:limit]


def make_law_source(kind: str | None = None) -> LawSource:
    name = (kind or os.getenv("LAW_SOURCE", "api")).lower()
    if name == "api":
        return LawGoKrSource()
    if name == "mcp":
        return McpLawSource()
    raise ValueError(f"LAW_SOURCE 는 api 또는 mcp 여야 해요 (지금: {name})")
