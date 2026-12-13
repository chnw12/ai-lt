"""AI 가 쓴 안내 글에 외국어가 섞였는지 확인한다 (12/13: 교차검토 고친 문장에 "에서に出て가지"가 나옴).

AI 를 다시 부르지 않는다. 섞인 문장·항목만 빼거나 기본 문장으로 바꾼다.
법령 원문·사용자가 쓴 글에 그대로 있는 외국 글자(係屬, 物的, 상호 등)는 허용한다. 원문은 고치지 않는다.
영어는 법령 약칭·서비스 이름·모델명이 있어 여기서는 보지 않는다.
"""
from __future__ import annotations

import re

# 가나(일본어), 한자(중국어·일본어), 키릴, 태국, 아랍 문자, 동아시아 문장 부호
_FOREIGN = re.compile(r"[぀-ヺー-ヿㇰ-ㇿｦ-ﾟ㐀-䶿一-鿿Ѐ-ӿ؀-ۿ฀-๿、。]+")
_SPLIT = re.compile(r"(?<=[.!?。])\s*|\n+")

# 사용자에게 보이는 글을 쓰는 모든 AI 지시문 끝에 붙인다
KOREAN_ONLY = ("\n\n언어: 사용자에게 보이는 글은 자연스러운 한국어로만 쓴다. 일본어·중국어 같은 외국어를 섞지 않는다. "
               "단, 법령 이름과 조문 원문 인용, 고유명사, 서비스·모델 이름은 바꾸거나 번역하지 말고 그대로 쓴다.")


# 문장이나 항목을 뺐을 때 답에 붙이는 말 (기한·기관·할 일이 빠졌을 수 있다)
INCOMPLETE = "일부 글에 외국어가 섞여 빼서 안내가 다 담기지 않았을 수 있어요. 기한과 기관, 꼭 할 일은 법률 근거와 도움받을 곳에서 확인해 주세요."


def is_mixed(text: str, allowed: str = "") -> bool:
    """허용 글(원문)에 없는 외국 글자 덩어리가 있으면 True"""
    return any(m.group(0) not in allowed for m in _FOREIGN.finditer(text))


def drop_mixed_sentences(text: str, allowed: str = "") -> str:
    if not is_mixed(text, allowed):
        return text
    return " ".join(s.strip() for s in _SPLIT.split(text) if s.strip() and not is_mixed(s, allowed))


def keep_clean(items: list[str], allowed: str = "") -> list[str]:
    return [x for x in items if not is_mixed(x, allowed)]
