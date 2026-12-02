"""1:1 상담 모듈. main.py 에서 `app.include_router(counsel_router)` 한 줄로 붙인다."""
from .router import router as counsel_router

__all__ = ["counsel_router"]
