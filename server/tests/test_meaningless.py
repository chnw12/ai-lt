import pytest

from counsel.meaningless import is_meaningless


@pytest.mark.parametrize("t", ["바보", "ㅋㅋㅋ", "테스트", "?", "ㅁㄴㅇ", "  ", "안녕하세요"])
def test_meaningless(t):
    assert is_meaningless(t)


@pytest.mark.parametrize("t", ["중고거래로 35만원 보냈어요", "불송치 통지서 받았어요", "사기당함", "배상명령 신청했어요"])
def test_real_messages_pass(t):
    assert not is_meaningless(t)
