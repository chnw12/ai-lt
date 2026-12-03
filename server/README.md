# 서버 (FastAPI)

```
main.py              /health, /counsel 붙이는 곳
counsel/             1:1 상담 모듈
  pipeline.py        상담 한 번의 순서
  llm.py             AI 호출 (AI_PROVIDER=gemini | claude 로 바꿔 끼움)
  law_source.py      법령 조회 (LAW_SOURCE=api | mcp)
  citation_check.py  인용 확인 (코드로 검사)
  redact.py          한 번 더 가리기
tests/               테스트 32개 (가짜 AI·가짜 법제처 응답, 실제 호출 없음)
deploy/              systemd, Caddy 예시
.env.example         비밀값 자리 (.env 로 복사해서 채움, 커밋 금지)
```

## 상담 한 번의 순서 (`POST /counsel`)
1. 한 번 더 가리기 (규칙): 앱에서 놓친 전화번호·계좌·주민번호·사건번호·이메일·이름
2. 접수 정리 (AI): 사건을 한두 문장으로, 더 볼 조문 후보
3. 증거·타임라인 (규칙): 날짜순 정리, 빠진 증거 세기
4. 법령 조회: 단계별 기본 조문 + AI 후보 조문의 **원문**을 법제처에서 받아옴. 사건 내용은 보내지 않음
5. 대응안 작성 (AI): 지금 할 일 3개, 근거, 기한 후보
6. 인용 확인 (규칙): 받아온 원문에 **그대로 있는** 문장·기한만 통과. 지어낸 조문 번호, "무조건" 같은 단정 표현은 지움

7. 교차검토 (다른 회사 AI, `counsel/review.py`): 규칙 검사를 통과한 답을 문장 번호를 붙여 조문 원문과 함께 보냄.
   조문은 있지만 결론을 뒷받침하지 않는 문장, 빠진 요건·예외, 옛 내용, 과장 표현을 표시하고 고친 문장을 받음.
   검토 AI 가 고른 조문 id 는 서버가 다시 대조해서, 없는 id 면 그 지적은 '검토 보류'. 답을 막지는 않음.
   키가 없거나 한도(429)·오류면 답은 그대로 나가고 '검토 보류'만 표시.

## 5주차에 붙인 기능 (라우터가 따로라 main.py 에서 한 줄씩 뺄 수 있음)

| 주소 | 하는 일 | AI 호출 | 빼려면 |
|---|---|---|---|
| `POST /counsel` 의 `fraud_type` | 사기 유형 분류 → 유형별 조문 추가 조회, "먼저 챙길 것" | 추가 없음 (접수 정리가 같이 고름) | `counsel/fraud_types.py` 쓰는 줄 삭제 |
| `POST /followup` | 결과(불송치·불기소·기소·판결 등)별 뜻·할 일·기한 | 없음 (조문 원문에서 규칙으로 기한 찾음) | `followup_router` |
| `POST /ask` | 일반 법률 질문 답변 | 2번 (질문 정리, 답변) | `qa_router` |
| `POST /draft` | 서류 초안 본문 다듬기 | 1번 | `draft_router` |

| 교차검토 (`/counsel`·`/ask` 끝) | 다른 회사 AI 가 답을 조문과 대조 | 1번 (Groq 무료, 실패해도 답은 나감) | env `REVIEW_PROVIDER=none` |

교차검토 설정 (env):
- 기본 `REVIEW_PROVIDER=auto`: `GROQ_API_KEY` 가 있으면 Groq `qwen/qwen3.8-27b`, 없고 `OPENROUTER_API_KEY` 가 있으면 OpenRouter `nvidia/nemotron-3.5-super-vl:free`.
- 유료로 바꿀 때: `REVIEW_PROVIDER=openai`, `OPENAI_API_KEY`, `REVIEW_MODEL=gpt-6.1-terra` (질문 채팅만 싸게 하려면 `gpt-6-luna`). 코드 수정 없음.
- 다른 OpenAI 호환 서비스: `REVIEW_BASE_URL`, `REVIEW_MODEL`, `REVIEW_API_KEY`.
- Groq 무료 한도는 분당 8천 토큰·하루 20만 토큰이라, 조문은 5개·각 450자로 잘라 보냄(검토 1번 약 2~3천 토큰). 연달아 누르면 1분 안에 한도에 걸려 '검토 보류'가 뜰 수 있음.
- `/health` 의 `review` 칸에 지금 쓰는 검토 AI 이름이 나옴 (키가 없으면 "(키 없음)").

## 내 PC에서 실행
```
cd server
python -m venv .venv
.venv\Scripts\activate          # Mac/리눅스: source .venv/bin/activate
pip install -r requirements.txt
copy .env.example .env          # 값 채우기 (Mac/리눅스: cp)
pytest                          # 30개 통과
uvicorn main:app --reload
```
브라우저에서 http://127.0.0.1:8000/health → `{"ok": true, ...}`

## 처음에 꼭 확인할 것 (아직 실제로 못 해 봄)
1. **법제처 본문 조회(`lawService.do`)**: 아직 안 써 본 주소라 응답 필드 이름(법령 → 조문 → 조문단위, 조문번호, 조문가지번호, 조문내용, 항…)을 문서 기준으로 짰어요. 서버에서 한 번 불러 보세요.
   ```
   curl -s "http://www.law.go.kr/DRF/lawService.do?OC=$LAW_OC&target=law&type=JSON&MST=<법령일련번호>" | head -c 2000
   ```
   필드 이름이 다르면 `law_source.py` 의 `LawGoKrSource` 만 고치면 돼요.
2. **기본 조문 번호**: `pipeline.py` 의 `BASE_QUERIES` (예: 형사소송법 제245조의7 이의신청, 소송촉진법 제25조 배상명령). 출발점일 뿐이고 글은 법제처 원문을 쓰지만, 번호가 맞는지 한 번 봐 주세요.
3. **MCP 로 바꿀 때** (`LAW_SOURCE=mcp`): `npx @modelcontextprotocol/inspector npx -y korean-law-mcp` 로 도구 이름과 인자를 확인한 뒤 `McpLawSource` 의 `tool_name`, `_args`, `_to_authorities` 를 맞춰요. 지금 기본은 확인된 법제처 직접 호출(`api`)이에요.
4. **Gemini 모델 이름**: `GEMINI_MODEL` 기본값 `gemini-3.5-flash-lite` (12/2 오라클 서버에서 실제 상담 응답 확인). `gemini-flash-latest` 는 500 오류가 났어요.

## Gemini 무료 사용량 쓸 때 주의
무료 등급은 보낸 내용이 Google 서비스 개선에 쓰일 수 있어요. 그래서 가리기를 두 번(앱, 서버) 하고,
테스트는 가상 사건만 쓰는 원칙을 꼭 지켜 주세요. 발표 때 "무료 등급이라 실제 피해자 데이터는 넣지 않았다"고 말하면 좋아요.

## 오라클 VM 에 올리기
순서는 [deploy/DEPLOY.md](deploy/DEPLOY.md) (Python 3.12, aarch64 확인됨).

## 아직 없는 것 (5주차 "서버 보호")
앱 인증 키, 요청 수 제한, 요청 크기 제한(본문 길이는 이미 제한), https 강제.
