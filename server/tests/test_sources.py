"""법령 조회·AI 선택 테스트. 법제처 응답은 문서 형식을 흉내 낸 가짜 응답 (실제 호출 안 함)."""
from __future__ import annotations

import asyncio

import httpx
import pytest
from fastapi.testclient import TestClient

from counsel.law_source import LawGoKrSource, make_law_source, parse_ref
from counsel.llm import make_llm


def test_parse_ref():
    assert parse_ref("형사소송법 제260조") == ("형사소송법", 260, None)
    assert parse_ref("형사소송법 제245조의7") == ("형사소송법", 245, 7)
    assert parse_ref("소송촉진 등에 관한 특례법 제25조") == ("소송촉진 등에 관한 특례법", 25, None)
    assert parse_ref("불송치 이의신청") is None


def _fake_law_api(calls: list[str]):
    def handler(req: httpx.Request) -> httpx.Response:
        calls.append(req.url.path)
        assert req.url.params["OC"] == "test-oc"
        if req.url.path.endswith("lawSearch.do"):
            return httpx.Response(200, json={"LawSearch": {"law": [
                {"법령명한글": "형사소송법 시행규칙", "법령일련번호": "1"},
                {"법령명한글": "형사소송법", "법령일련번호": "999"},
            ]}})
        assert req.url.params["MST"] == "999"
        return httpx.Response(200, json={"법령": {"조문": {"조문단위": [
            {"조문번호": "245", "조문여부": "전문", "조문내용": "제2장 수사"},
            {"조문번호": "245", "조문가지번호": "7", "조문여부": "조문", "조문제목": "고소인 등의 이의신청",
             "조문내용": "제245조의7(고소인 등의 이의신청)",
             "항": [{"항내용": "① 가짜 1항 내용."}, {"항내용": "② 가짜 2항 내용.", "호": {"호내용": "1. 가짜 호"}}]},
            {"조문번호": "260", "조문여부": "조문", "조문내용": "제260조(재정신청) 가짜 내용"},
        ]}}})
    return handler


def test_law_go_kr_finds_article_and_caches():
    calls: list[str] = []
    client = httpx.AsyncClient(transport=httpx.MockTransport(_fake_law_api(calls)))
    src = LawGoKrSource(oc="test-oc", client=client)

    async def run():
        a = await src.search("형사소송법 제245조의7")
        b = await src.search("형사소송법 제260조")
        c = await src.search("형사소송법 제1000조")
        d = await src.search("그냥 낱말")
        return a, b, c, d

    a, b, c, d = asyncio.run(run())
    assert a[0].id == "law:형사소송법:제245조의7"
    assert a[0].title == "형사소송법 제245조의7(고소인 등의 이의신청)"
    assert "가짜 2항 내용" in a[0].text and "가짜 호" in a[0].text
    assert b[0].id == "law:형사소송법:제260조"
    assert c == [] and d == []
    # 법령 검색 1번, 본문 1번만 (캐시)
    assert calls.count("/DRF/lawSearch.do") == 1 and calls.count("/DRF/lawService.do") == 1


def test_make_llm_rejects_unknown(monkeypatch):
    with pytest.raises(ValueError):
        make_llm("unknown")


def test_make_llm_gemini(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "x")
    assert type(make_llm("gemini")).__name__ == "GeminiLLM"


def test_make_law_source(monkeypatch):
    monkeypatch.setenv("LAW_OC", "x")
    assert type(make_law_source("api")).__name__ == "LawGoKrSource"
    assert type(make_law_source("mcp")).__name__ == "McpLawSource"
    with pytest.raises(ValueError):
        make_law_source("web")


def test_health():
    from main import app

    r = TestClient(app).get("/health")
    assert r.status_code == 200 and r.json()["ok"] is True


def test_gemini_retries_then_busy(monkeypatch):
    from google.genai import errors

    from counsel import llm as llm_mod
    from counsel.pipeline import IntakeOut

    monkeypatch.setenv("GEMINI_API_KEY", "x")
    monkeypatch.setattr(llm_mod, "RETRY_WAITS", (0, 0))
    g = llm_mod.GeminiLLM()
    calls = []

    async def fake(**kw):
        calls.append(1)
        raise errors.ClientError(429, {"error": {"code": 429, "message": "quota", "status": "RESOURCE_EXHAUSTED"}})

    monkeypatch.setattr(g._client.aio.models, "generate_content", fake)
    with pytest.raises(llm_mod.LLMRateLimited):  # 429 는 대체 모델로 한 번만 넘어가고 끝
        asyncio.run(g.ask("s", "u", IntakeOut))
    assert len(calls) == 2


def test_gemini_bad_request_is_not_retried(monkeypatch):
    from google.genai import errors

    from counsel import llm as llm_mod
    from counsel.pipeline import IntakeOut

    monkeypatch.setenv("GEMINI_API_KEY", "x")
    g = llm_mod.GeminiLLM()
    calls = []

    async def fake(**kw):
        calls.append(1)
        raise errors.ClientError(400, {"error": {"code": 400, "message": "bad", "status": "INVALID_ARGUMENT"}})

    monkeypatch.setattr(g._client.aio.models, "generate_content", fake)
    with pytest.raises(errors.ClientError):
        asyncio.run(g.ask("s", "u", IntakeOut))
    assert len(calls) == 1


def test_exact_law_name_found_on_later_page():
    """'검찰청법' 검색 때 비슷한 이름의 대통령령이 먼저 나오고, 진짜 법은 둘째 쪽에 있는 경우"""
    pages = []

    def handler(req: httpx.Request) -> httpx.Response:
        if req.url.path.endswith("lawSearch.do"):
            page = int(req.url.params["page"])
            pages.append(page)
            assert req.url.params["display"] == "100"
            if page == 1:
                junk = [{"법령명한글": f"검찰청법 일부개정법률 시행일 규정 {i}", "법령일련번호": str(i)} for i in range(100)]
                return httpx.Response(200, json={"LawSearch": {"law": junk}})
            return httpx.Response(200, json={"LawSearch": {"law": [
                {"법령명한글": "검찰청법", "법령일련번호": "111", "현행연혁코드": "연혁"},
                {"법령명한글": "검찰청법", "법령일련번호": "222", "현행연혁코드": "현행"},
            ]}})
        assert req.url.params["MST"] == "222"
        return httpx.Response(200, json={"법령": {"조문": {"조문단위": [
            {"조문번호": "10", "조문여부": "조문", "조문제목": "항고 및 재항고", "조문내용": "제10조(항고 및 재항고) 가짜 내용"},
        ]}}})

    src = LawGoKrSource(oc="test-oc", client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    a = asyncio.run(src.search("검찰청법 제10조"))
    assert a[0].title == "검찰청법 제10조(항고 및 재항고)"
    assert pages == [1, 2]


def test_find_mst_tolerates_name_variants_and_topic_search():
    """법제처 이름 표기가 조금 달라도(피해방지 붙여 씀) 가장 비슷한 현행 법령을 쓰고, 주제로 조문을 찾는다."""
    import asyncio
    import httpx
    from counsel.law_source import LawGoKrSource

    def handler(req: httpx.Request):
        if req.url.path.endswith("lawSearch.do"):
            return httpx.Response(200, json={"LawSearch": {"law": [
                {"법령명한글": "전기통신금융사기 피해방지 및 피해금 환급에 관한 특별법 시행령", "법령일련번호": "1", "현행연혁코드": "현행"},
                {"법령명한글": "전기통신금융사기 피해방지 및 피해금 환급에 관한 특별법", "법령일련번호": "2", "현행연혁코드": "현행"},
            ]}})
        return httpx.Response(200, json={"법령": {"조문": {"조문단위": [
            {"조문번호": "3", "조문제목": "피해구제의 신청", "조문내용": "제3조(피해구제의 신청) 피해자는 신청할 수 있다."},
            {"조문번호": "9", "조문제목": "다른 것", "조문내용": "제9조(다른 것) 관계 없음"},
        ]}}})

    src = LawGoKrSource(oc="x", client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    law = "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"
    assert asyncio.run(src._find_mst(law)) == "2"
    got = asyncio.run(src.search_topic(law, ["피해구제", "환급"]))
    assert [a.title.split("(")[0].split()[-1] for a in got] == ["제3조"]


def test_title_uses_official_name_and_oc_is_masked(caplog):
    """12/3 서버: 법 이름이 '피해금 환급'→'피해자산 환급'으로 바뀌어 있었다. 화면 제목은 법제처 정식 이름, 주소 속 OC 는 로그에서 가림."""
    import logging
    import httpx
    from counsel.law_source import LawGoKrSource, mask_oc

    official = "전기통신금융사기 피해 방지 및 피해자산 환급에 관한 특별법"

    def handler(req: httpx.Request):
        if req.url.path.endswith("lawSearch.do"):
            return httpx.Response(200, json={"LawSearch": {"law": [
                {"법령명한글": official, "법령일련번호": "290245", "현행연혁코드": "현행"}]}})
        return httpx.Response(200, json={"법령": {"조문": {"조문단위": [
            {"조문번호": "3", "조문제목": "피해구제의 신청 등", "조문내용": "제3조(피해구제의 신청 등) 피해자는 신청할 수 있다."}]}}})

    src = LawGoKrSource(oc="secretoc", client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    # 옛 이름으로 물어도(별칭) 현행 이름으로 찾고, 제목은 정식 이름
    got = asyncio.run(src.search("전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법 제3조"))
    assert got and got[0].title == f"{official} 제3조(피해구제의 신청 등)"
    assert got[0].id == f"law:{official}:제3조"
    assert official in got[0].url
    assert mask_oc("GET http://x/lawSearch.do?OC=secretoc&target=law") == "GET http://x/lawSearch.do?OC=***&target=law"
    with caplog.at_level(logging.INFO, logger="httpx"):
        logging.getLogger("httpx").info('HTTP Request: GET http://x/DRF/lawSearch.do?OC=secretoc&target=law "HTTP/1.1 200 OK"')
    assert "secretoc" not in caplog.text and "OC=***" in caplog.text


def test_check_all_laws_collects_names_and_articles():
    """점검 도구가 코드 속 법령·조문을 모으는지 (법제처는 부르지 않음)"""
    import importlib.util
    from pathlib import Path

    spec = importlib.util.spec_from_file_location("chk", Path(__file__).resolve().parents[1] / "deploy" / "check_all_laws.py")
    chk = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(chk)
    laws, arts = chk.collect()
    assert "공소청법" in laws and "형사소송법" in laws
    assert ("공소청법", 57, None) in arts and ("형사소송법", 245, 7) in arts
    assert any("피해자산" in n for n in laws)
    assert not any("기한은" in n for n in laws)  # "항고 기한은 공소청법" 같은 앞말 제거
