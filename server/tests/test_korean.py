"""외국어 혼입·비정상 응답 회귀 테스트 (12/13). 가짜 AI·가상 조문만 사용."""
from __future__ import annotations

import asyncio
import json

import httpx
import pytest

from counsel import korean, qa_router, review
from counsel.review import OpenAICompatReviewer, ReviewUnavailable, _Issue
from tests.test_counsel import A1, GOOD, FakeLLM
from tests.test_qa import A as QA_ART
from tests.test_qa import FakeLLM as QaLLM
from tests.test_review import REQ, FakeReviewer, client

BAD = "일반적으로 피해금이 아직 계좌에서に出て가지 않았다면 지급정지를 신청할 수 있어요."


def test_detects_foreign_but_keeps_source_text():
    assert korean.is_mixed(BAD)
    assert korean.is_mixed("请向警察确认。")
    assert not korean.is_mixed("사건이 계속(係屬)된 법원", "사건이 계속(係屬)된 법원에")
    assert not korean.is_mixed("ecrm.police.go.kr 에서 「형법」 제347조를 확인해요. (groq qwen3)")
    assert korean.drop_mixed_sentences("먼저 신고하세요. " + BAD) == "먼저 신고하세요."


def test_review_fix_with_japanese_is_replaced_and_stays_flagged():
    rv = FakeReviewer([_Issue(n=1, error_type="overclaim", article_id="", fix=BAD)])
    body = client(rv).post("/counsel", json=REQ).json()
    assert body["review"]["status"] == "flagged"
    assert "に" not in json.dumps(body, ensure_ascii=False)
    assert "확인해 주세요" in body["review"]["notes"][0]["fix"]


def test_issue_for_unknown_sentence_is_not_passed():
    rv = FakeReviewer([_Issue(n=99, error_type="other", article_id="", fix="x")])
    assert client(rv).post("/counsel", json=REQ).json()["review"]["status"] == "pending"


@pytest.mark.parametrize("content", ['{"checks":[]}', "確認しました", '{"checks":[{"n":1}]}'])
def test_abnormal_reviewer_response_is_unavailable_with_one_call(monkeypatch, content):
    calls = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(1)
        return httpx.Response(200, json={"choices": [{"message": {"content": content}}]})

    real = httpx.AsyncClient
    monkeypatch.setattr(review.httpx, "AsyncClient",
                        lambda **kw: real(transport=httpx.MockTransport(handler), **kw))
    r = OpenAICompatReviewer("groq", "k", "m", "https://x.invalid/v1")
    with pytest.raises(ReviewUnavailable):
        asyncio.run(r.review("질문", ["신청은 10일 이내에 해요."], [A1]))
    assert len(calls) == 1


def test_counsel_output_drops_foreign_sentences_and_items():
    llm = FakeLLM(GOOD.model_copy(update={
        "reply": GOOD.reply + " " + BAD,
        "todo": [*GOOD.todo, "警察に行く"],
        "questions": ["いつですか？", "언제 받으셨어요?"],
    }))
    body = client(FakeReviewer(), llm=llm).post("/counsel", json=REQ).json()
    shown = json.dumps([body["reply"], body["todo"], body["questions"]], ensure_ascii=False)
    assert not korean.is_mixed(shown)
    assert body["questions"] == ["언제 받으셨어요?"]


def test_prompts_ask_for_korean():
    from counsel import draft, evidence, pipeline, qa

    for p in (review.REVIEW_SYSTEM, pipeline.INTAKE_SYSTEM, pipeline.DRAFT_SYSTEM,
              qa.ANSWER_SYSTEM, draft.SYSTEM, evidence.SYSTEM):
        assert korean.KOREAN_ONLY in p
