"""서류 추천 규칙 (12/16). 앱 lib/docs/doc_templates.dart 의 recommendedDocs 와 같은 결과여야 한다.
두 쪽이 같은 표를 쓰는지는 tests/doc_reco_cases.json (골든 파일)을 서버·앱 테스트가 함께 읽어 확인한다.

기준: 피해 유형, 사건 단계, 민사·형사 구분(procedure), 불송치 통지 여부.
- 피해 유형만으로 민사·형사를 단정하지 않는다. 민사로 갈 수 있는 유형(CIVIL_POSSIBLE)은 형사로 볼 근거(경찰·검찰 단계,
  또는 사용자가 형사라고 답함)가 없으면 서류를 정하지 않고 되묻는다(ask=True).
- 유형을 모르면(옛 저장 사건·기타) 재판 단계에서만 되묻고, 그 밖의 단계는 단계만 본다.
- 민사로 확인되면 앱이 만드는 서류(탄원서·배상명령·진술서·불송치 이의신청서)는 모두 맞지 않아 추천하지 않는다.
- 전세사기피해자 결정 이의신청은 불송치 이의신청서와 다른 절차다(외부). 이 표의 objection 은 불송치 통지 때만 나온다.
"""
from __future__ import annotations

STAGES = ("beforeReport", "police", "prosecution", "trial", "afterVerdict")
CIVIL_POSSIBLE = {"acquaintance_loan", "contract", "jeonse"}  # 돈 문제(민사)로도 갈 수 있는 유형
CRIMINAL_STAGES = {"police", "prosecution"}  # 경찰·검찰 단계는 형사 절차다


def recommend(ftype: str | None, stage: str, notice: bool = False, procedure: str | None = None) -> tuple[list[str], bool]:
    """(추천 서류 종류 목록, 민사/형사를 먼저 물어봐야 하는지)"""
    if notice and stage == "police":  # 불송치 통지는 형사 절차가 이미 있었다는 뜻
        return ["objection"], False
    if procedure == "civil":
        return [], False
    if procedure is None and ftype in CIVIL_POSSIBLE and stage not in CRIMINAL_STAGES:
        return [], True
    if procedure is None and stage == "trial" and ftype in (None, "other"):
        return [], True  # 유형을 몰라 민사인지 형사재판인지 알 수 없으면 탄원서·배상명령을 바로 권하지 않는다
    if stage == "trial":
        return ["plea", "restitution"], False
    return ["statement"], False


def hint_text(ftype: str | None, stage: str, notice: bool = False, procedure: str | None = None) -> str:
    """AI 답변에 붙는 '추천 서류' 한 줄 (pipeline 에서 사용)."""
    docs, ask = recommend(ftype, stage, notice, procedure)
    names = {"plea": "엄벌 탄원서", "restitution": "배상명령 신청서", "statement": "진술서(피해 경위서)", "objection": "이의신청서"}
    if ask:
        return "민사(돈 돌려받는 소송)인지 형사(고소·형사재판)인지 먼저 확인해야 해서 서류 추천을 보류한다"
    if not docs:
        return "민사 절차라 앱이 만드는 서류 초안은 없다. 지급명령·소송·강제집행 절차를 글로 안내한다"
    return "·".join(names[d] for d in docs)
