"""1:1 상담 모듈. main.py 에서 `app.include_router(...)` 로 붙인다.

5주차에 붙인 기능은 라우터가 따로라서, 빼고 싶으면 main.py 에서 그 줄만 지우면 된다.
- followup_router: 결과별 후속 안내 (POST /followup)
- qa_router: 일반 법률 질문 채팅 (POST /ask)
- draft_router: 서류 초안 AI 다듬기 (POST /draft)
- status_router: 사건 조회 화면 읽기 (POST /status)
- evidence_router: 증거 사진에서 읽은 글 분류 (POST /evidence/read)
"""
from .evidence import router as evidence_router
from .draft import router as draft_router
from .followup import router as followup_router
from .qa import router as qa_router
from .recheck import router as recheck_router
from .router import router as counsel_router
from .status import router as status_router

__all__ = ["counsel_router", "followup_router", "qa_router", "draft_router", "status_router", "evidence_router", "recheck_router"]
