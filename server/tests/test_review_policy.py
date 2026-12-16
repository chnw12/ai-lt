import asyncio

from counsel import review, verify
from counsel.qa import AskRequest, run_ask
from counsel.law_source import StaticLawSource
from tests.test_qa import A, FakeLLM
from tests.test_review import FakeReviewer


def ask(q, history=None, stage=None):
    llm, rv = FakeLLM(), FakeReviewer()
    req = AskRequest(question=q, history=history or [], stage=stage)
    response = asyncio.run(run_ask(req, llm, StaticLawSource([A]), rv))
    return response, len(llm.seen), len(rv.seen)


def test_static_messages_bypass_both_providers():
    for q in ["안녕하세요!", "고마워요.", "증거는 어디서 등록해?"]:
        result, gemini, groq = ask(q)
        assert (gemini, groq) == (0, 0)
        assert result.review.status == "skipped"
        # 상태를 명시해서 보낸다. 비워 보내면 이미 설치된 옛 앱이 인사말 밑에 "법령 원문 확인 실패"를 띄운다
        assert result.verification.overall == "none" and result.verification.law == "none"


def test_definition_keeps_law_and_reviewer_and_only_skips_planning():
    result, gemini, groq = ask("배상명령이 뭐예요?")
    assert result.citations and (gemini, groq) == (1, 1)
    assert ask("배상명령이 뭐예요?", stage="trial")[1:] == (2, 1)
    assert ask("배상명령이 뭐예요?", [{"role": "user", "text": "재판 중"}])[1:] == (2, 1)
    assert ask("감사합니다. 배상명령 신청 기한은?")[1:] == (2, 1)


def test_routine_only_is_not_a_pass():
    rv = FakeReviewer()
    result = asyncio.run(review.run_review(rv, "q", ["증거 정리하기", "감사합니다."], [A]))
    assert result.status == "skipped" and not rv.seen
    assert verify.verify(1, 1, 0, 1, 0, result).review == "none"


def test_priority_before_cap_and_no_duplicate_claims():
    rv = FakeReviewer()
    late = "3개월 이내 이의신청하기"
    sentences = review.split_sentences("\n".join("문장" + x for x in "가나다라마바사아자차"), [late, late], limit=False)
    result = asyncio.run(review.run_review(rv, "q", sentences, [A]))
    sent = rv.seen[0][1]
    assert sent.count(late) == 1 and len(sent) == 8
    assert result.status == "partial"
    assert verify.verify(1, 1, 0, 1, 0, result).overall == "partial"


def test_missing_cited_article_or_cut_sentence_never_passes():
    for sentence, ids in [("경찰서에 제출하기", (A.id, "missing")), ("기한" * 150, (A.id,))]:
        rv = FakeReviewer()
        result = asyncio.run(review.run_review(rv, "q", [sentence], [A], cited_ids=ids))
        assert result.status == "partial" and len(rv.seen) == 1
