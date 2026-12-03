"""사기 유형별로 대응안을 다듬는 규칙 (5주차).

AI(접수 정리)는 유형 이름 하나만 고른다. 유형별로 더 조회할 조문과
"먼저 챙길 것"은 여기 코드에 적힌 그대로 쓴다. 기한·숫자는 넣지 않는다(기한은 법령 조회 값만).
이 파일을 빼려면: pipeline.py 에서 fraud_types 를 쓰는 줄과 IntakeOut.fraud_type 을 지우면 된다.
"""
from __future__ import annotations

FRAUD_LABEL: dict[str, str] = {
    "secondhand": "중고거래 사기",
    "shopping": "가짜 쇼핑몰·직거래 사이트",
    "phishing": "보이스피싱·메신저피싱",
    "invest": "투자·코인 리딩방",
    "romance": "로맨스 스캠",
    "other": "기타 사기",
}

# 유형별로 더 조회할 조문 (출발점일 뿐, 원문은 법제처에서 받아온 것만 쓴다)
TYPE_QUERIES: dict[str, list[str]] = {
    "phishing": [
        "전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법 제3조",
        "전기통신금융사기 피해 방지 및 피해금 환급에 관한 특별법 제4조",
    ],
    "invest": ["유사수신행위의 규제에 관한 법률 제3조"],
}

# 유형별로 먼저 챙길 것 (절차 정보. 결과 단정·기한 숫자 없음)
TYPE_TIPS: dict[str, list[str]] = {
    "secondhand": [
        "판매글과 거래 앱 대화를 지우기 전에 화면 캡처해 두세요.",
        "상대 계좌·전화번호로 다른 피해 신고가 있는지 경찰청 사이버범죄 신고시스템에서 조회해 볼 수 있어요.",
        "민간 사기 정보 공유 사이트 더치트(thecheat.co.kr)에 피해를 등록하면 같은 상대에게 당하는 사람을 줄일 수 있어요. 경찰 신고는 따로 해야 해요.",
    ],
    "shopping": [
        "카드로 결제했다면 카드사에 결제 취소나 이의 제기가 되는지 바로 물어보세요.",
        "사이트 주소와 결제 화면을 캡처해 두세요. 사이트가 곧 사라질 수 있어요.",
        "계좌로 보냈다면 더치트(thecheat.co.kr)에서 그 계좌의 피해 신고 이력을 찾아보고 내 피해도 등록할 수 있어요.",
    ],
    "phishing": [
        "가장 먼저 돈을 보낸 은행이나 112에 전화해 '지급정지'를 요청하세요. 빠를수록 좋아요.",
        "휴대폰에 낯선 앱을 깔았다면 인터넷을 끄고, 다른 폰으로 신고하세요.",
    ],
    "invest": [
        "'출금하려면 수수료·세금을 더 내라'는 요구에는 돈을 더 보내지 마세요.",
        "리딩방 대화, 사이트 주소, 입금 내역을 지우기 전에 모아 두세요.",
    ],
    "romance": [
        "더 보내 달라는 요구에는 응하지 마세요. 대화 전체를 백업해 두세요.",
        "상대가 보낸 사진·프로필도 증거가 될 수 있어요.",
    ],
    "other": [],
}

# 대응안 작성 AI 에게 줄 한 줄 힌트
TYPE_HINT: dict[str, str] = {
    "phishing": "보이스피싱이면 지급정지 요청을 지금 할 일 맨 앞에 둔다.",
    "shopping": "카드 결제였다면 카드사 문의를 지금 할 일에 넣는다.",
    "invest": "추가 송금 요구에 응하지 말라는 안내를 넣는다.",
    "romance": "추가 송금 요구에 응하지 말라는 안내를 넣는다.",
    "secondhand": "거래 앱 대화·판매글 보존을 안내한다.",
}


def normalize(value: str | None) -> str:
    v = (value or "").strip().lower()
    if v in FRAUD_LABEL:
        return v
    # AI 가 한글 이름으로 답한 경우
    for k, label in FRAUD_LABEL.items():
        if v and (v in label.lower() or label.split("·")[0] in v):
            return k
    return "other"
