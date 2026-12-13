"""이름 가림, 기한 숫자 경계, 뺀 글 안내, 시간 초과, 로그 (12/13). 가상 자료만."""
from __future__ import annotations

import asyncio
import json
import logging

import pytest

from counsel import citation_check, korean, review
from counsel.law_source import Authority
from counsel.redact import redact
from tests.test_counsel import A1, GOOD, FakeLLM
from tests.test_review import REQ, FakeReviewer, client


@pytest.mark.parametrize("text,name", [
    ("예금주 홍길동", "홍길동"), ("이름은 김지은이에요", "김지은"), ("박서준씨에게 보냈어요", "박서준"),
    ("최민수 검사라는 사람", "최민수"), ("판매자: 이영희", "이영희"),
])
def test_names_masked(text, name):
    assert name not in redact(text)[0]


@pytest.mark.parametrize("text", [
    "고객님 안녕하세요", "선생님께 물었어요", "이번에 검사 처분이 나왔어요", "피고인 정보를 적어요",
    "신청인 이름 확인이 필요해요", "「형사소송법」 제258조제1항", "ecrm.police.go.kr, MSafer, 1332",
])
def test_ordinary_text_kept(text):
    assert redact(text)[0] == text


@pytest.mark.parametrize("value,ok", [
    ("13일 이내", True), ("3일 이내", False), ("13 일 이내", True), ("14일 이내", False), ("3개월", False),
])
def test_deadline_number_boundary(value, ok):
    art = Authority(id="law:가상법:제1조", title="가상법 제1조", text="피해자는 통지받은 날부터 13일 이내에 신청할 수 있다.")
    res = citation_check.check(
        [art], [], [{"name": "신청", "value": value, "source_id": art.id, "sentence": art.text}], "", [])
    assert bool(res.deadlines) is ok


def test_removed_text_is_announced_and_not_reported_as_passed():
    llm = FakeLLM(GOOD.model_copy(update={"todo": ["30일 안에 警察に行く", *GOOD.todo[:1]]}))
    body = client(FakeReviewer(), llm=llm).post("/counsel", json=REQ).json()
    assert korean.INCOMPLETE in body["reply"]
    assert body["review"]["status"] == "pending"


def test_reviewer_timeout_is_pending(monkeypatch):
    class Slow:
        name = "slow"

        async def review(self, *a):
            await asyncio.sleep(1)

    monkeypatch.setattr(review, "REVIEW_BUDGET_SEC", 0.01)
    body = client(Slow()).post("/counsel", json=REQ).json()
    assert body["review"]["status"] == "pending"


def test_user_text_not_logged(caplog):
    caplog.set_level(logging.DEBUG)
    client(FakeReviewer()).post("/counsel", json={**REQ, "message": "예금주 홍길동 010-9999-8888 비밀문장"})
    logged = json.dumps([r.getMessage() for r in caplog.records], ensure_ascii=False)
    for secret in ("홍길동", "9999-8888", "비밀문장"):
        assert secret not in logged
