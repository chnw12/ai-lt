"""앱 ↔ 서버 주고받는 모양. 앱이 이미 이름·연락처·계좌를 가린 글만 보낸다."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

Stage = Literal["beforeReport", "police", "prosecution", "trial", "afterVerdict"]

STAGE_LABEL: dict[str, str] = {
    "beforeReport": "고소 전",
    "police": "경찰 수사 중",
    "prosecution": "검찰 처분",
    "trial": "재판 중",
    "afterVerdict": "판결 이후",
}

DISCLAIMER = (
    "절차 정보 안내예요. 이 사건이 어떻게 될지는 단정할 수 없어요. "
    "결정이 필요한 부분은 변호사나 담당 수사관에게 확인해 주세요."
)


class TimelineIn(BaseModel):
    date: str | None = Field(default=None, max_length=20)
    content: str = Field(max_length=300)
    planned: bool = False


class EvidenceIn(BaseModel):
    label: str = Field(max_length=100)
    have: bool = True


class ChatTurn(BaseModel):
    role: Literal["user", "counselor"]
    text: str = Field(max_length=2000)


class CounselRequest(BaseModel):
    stage: Stage
    message: str = Field(min_length=1, max_length=2000)
    event: Literal["none", "notice"] = "none"  # "통지서를 받았어요" 버튼이면 notice
    procedure: Literal["civil", "criminal"] | None = None  # 민사/형사 (모르면 비움, 서류 추천에만 쓴다)
    case_summary: str = Field(default="", max_length=3000)
    timeline: list[TimelineIn] = Field(default_factory=list, max_length=50)
    evidence: list[EvidenceIn] = Field(default_factory=list, max_length=50)
    history: list[ChatTurn] = Field(default_factory=list, max_length=20)
    fraud_type: str | None = Field(default=None, max_length=20)  # 앱에서 골랐으면 (없으면 AI 가 고름)


class Citation(BaseModel):
    id: str  # 조회 결과 안의 id (예: "law:형사소송법:제260조")
    title: str  # 예: "형사소송법 제260조"
    quote: str  # 조문에서 그대로 가져온 짧은 문장
    url: str | None = None


class Deadline(BaseModel):
    name: str  # 예: "이의신청 관련 기한"
    value: str  # 조문에 적힌 그대로 (예: "10일 이내")
    source_id: str


class AgentStep(BaseModel):
    name: str
    did: str
    status: Literal["done", "skipped", "failed"] = "done"


class ReviewNote(BaseModel):
    sentence: str  # 문제 문장 (답에 있던 그대로)
    error_type: str
    type_label: str
    article_id: str | None = None
    article_title: str | None = None
    fix: str  # 고친 문장 제안
    status: Literal["confirmed", "pending"] = "confirmed"  # pending = 근거가 확인 안 돼 검토 보류


class ReviewResult(BaseModel):
    status: Literal["passed", "flagged", "pending", "off", "skipped", "partial"]
    reviewer: str = ""  # 예: "groq qwen/qwen3.8-27b"
    notes: list[ReviewNote] = Field(default_factory=list)
    reason: str = ""  # pending 일 때 이유 (사람이 읽는 말)


Check = Literal["done", "partial", "failed", "held", "none"]  # 완료·일부 확인·확인 실패·검토 보류·해당 없음


class Verification(BaseModel):
    answer: Check = "done"
    law: Check = "none"
    law_count: int = 0
    citation: Check = "none"
    review: Check = "none"
    overall: Check = "none"
    failed_queries: list[str] = []  # 연결 실패로 못 받은 조문 (법령 이름·번호만). 이것만 다시 조회할 수 있다


class DocAdvice(BaseModel):
    state: Literal["recommend", "hold", "unavailable"]  # 추천 가능 / 추천 보류(절차 확인) / 추천 불가(사유 안내)
    kinds: list[str] = Field(default_factory=list)  # 앱 DocKind 이름
    note: str = ""  # 사용자에게 보여줄 안내 문장 (서류 이름 자리에 쓰지 않는다)
    procedure: Literal["civil", "criminal"] | None = None
    blocked: dict[str, str] = Field(default_factory=dict)  # 만들면 안 되는 서류 → 사유


class CounselResponse(BaseModel):
    stage: Stage
    stage_label: str
    reply: str  # 상담사가 하는 말 (짧게)
    todo: list[str]  # 지금 할 일 (최대 3개)
    deadlines: list[Deadline]  # 인용 확인을 통과한 것만
    citations: list[Citation]  # 인용 확인을 통과한 것만
    questions: list[str]  # 상담사가 더 물어볼 것
    doc_hint: str | None  # 서류 초안 버튼에 보여줄 서류 이름. 추천할 때만 값이 있다
    doc: DocAdvice | None = None  # 서류 추천 상태와 안내
    notice_status: Literal["received", "not_received", "unknown"] = "not_received"  # 불송치 통지
    how_made: list[AgentStep]
    removed_claims: int  # 인용 확인에서 빠진 근거·기한 수
    fraud_type: str = "other"  # 사기 유형 (fraud_types.FRAUD_LABEL 키)
    fraud_label: str = "기타 사기"
    type_tips: list[str] = Field(default_factory=list)  # 유형별 먼저 챙길 것 (규칙. tips_by_ai 면 AI 가 정리)
    type_help: list[dict] = Field(default_factory=list)  # 유형별 도움받을 곳 [{name, contact, what}]
    tips_by_ai: bool = False  # True 면 앱에 "AI가 정리한 안내" 표시
    review: ReviewResult | None = None
    verification: Verification | None = None  # 교차검토 (다른 회사 AI). 꺼져 있으면 status="off"
    disclaimer: str = DISCLAIMER
