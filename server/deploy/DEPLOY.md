# 오라클 VM 배포 순서 (Oracle Linux 9, aarch64, 계정 opc)

확인된 것 (12/2): Python 3.12 에서 테스트 32개 통과, 필요한 패키지 모두 aarch64(ARM)용이 있음.
12/2 배포 완료: https://168-107-3-79.sslip.io (Gemini `gemini-3.5-flash-lite`, `LAW_SOURCE=api`). `/health`, 가상 사건 `POST /counsel` 정상, 법령 인용 2건 확인.
법령은 기본값(`LAW_SOURCE=api`, 법제처 직접 호출)으로 먼저 띄우고, 법령 MCP 로 바꾸고 싶으면 맨 아래 '법령 MCP 로 바꾸기'를 따라 하면 돼요.

## 1. Python 3.12, git
```
sudo dnf install -y python3.12 python3.12-pip git
python3.12 --version
```

## 2. 코드 받기 (/opt/ai-lt)
저장소가 비공개라 서버용 읽기 전용 키가 필요해요.
```
ssh-keygen -t ed25519 -f ~/.ssh/ai_lt_deploy -N ""
cat ~/.ssh/ai_lt_deploy.pub
```
나온 한 줄을 GitHub 저장소 → Settings → Deploy keys → Add deploy key 에 붙여넣기 (Allow write access 체크 안 함).
```
cat >> ~/.ssh/config <<'CFG'
Host github-ai-lt
  HostName github.com
  IdentityFile ~/.ssh/ai_lt_deploy
CFG
chmod 600 ~/.ssh/config
sudo mkdir -p /opt/ai-lt && sudo chown opc:opc /opt/ai-lt
git clone git@github-ai-lt:chnw12/ai-lt.git /opt/ai-lt
cd /opt/ai-lt/server
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pytest -q          # 30 passed 나오면 OK
```

## 3. 비밀값 (.env 대신 /etc/ai-lt/env, 권한 600)
```
sudo mkdir -p /etc/ai-lt
sudo cp /opt/ai-lt/server/.env.example /etc/ai-lt/env
sudo vi /etc/ai-lt/env       # GEMINI_API_KEY, LAW_OC 채우기 (GEMINI_MODEL=gemini-3.5-flash-lite)
sudo chown opc:opc /etc/ai-lt/env && sudo chmod 600 /etc/ai-lt/env
```
값은 채팅이나 GitHub 에 올리지 않아요.

## 4. 서버 서비스로 등록 (systemd)
```
sudo cp /opt/ai-lt/server/deploy/ai-lt.service /etc/systemd/system/
sudo restorecon -Rv /opt/ai-lt          # SELinux 표시 정리
sudo systemctl daemon-reload
sudo systemctl enable --now ai-lt
curl http://127.0.0.1:8000/health       # {"ok":true,...} 나오면 OK
```
안 되면: `sudo journalctl -u ai-lt -n 50`

## 5. Caddy (https 앞단)
```
sudo dnf install -y dnf-plugins-core
sudo dnf copr enable -y @caddy/caddy
sudo dnf install -y caddy
sudo cp /opt/ai-lt/server/deploy/Caddyfile /etc/caddy/Caddyfile
sudo vi /etc/caddy/Caddyfile            # 129-154-1-2 부분을 내 공개 IP(점 대신 -)로
sudo setsebool -P httpd_can_network_connect 1   # Caddy → 127.0.0.1:8000 연결 허용
sudo systemctl enable --now caddy
```
copr 가 안 되면 https://caddyserver.com/download 에서 Linux arm64 파일을 받아 `/usr/bin/caddy` 에 두는 방법도 있어요.

## 6. 포트 80/443 열기 (두 군데 다)
- 오라클 콘솔: 네트워킹 → VCN → 서브넷 → 보안 목록 → 수신 규칙 추가: 소스 `0.0.0.0/0`, TCP, 포트 `80` 과 `443`
- 서버 방화벽:
```
sudo firewall-cmd --permanent --add-service=http --add-service=https
sudo firewall-cmd --reload
```
8000 은 열지 않아요. (밖에서는 Caddy 로만 들어옴)

## 7. 확인
내 PC 브라우저에서 `https://<내IP-대시>.sslip.io/health` → `{"ok":true,...}`
앱 실행: `flutter run --dart-define=API_BASE=https://<내IP-대시>.sslip.io`

## 코드 고친 뒤 다시 올리기
```
cd /opt/ai-lt && git pull && server/.venv/bin/pip install -r server/requirements.txt && sudo systemctl restart ai-lt
```

## 법령 MCP 로 바꾸기 (선택)
기본은 법제처 직접 호출이에요. MCP 를 쓰려면 도구 이름을 먼저 확인해서 코드 세 곳을 맞춰야 해요.

1. 버전 고정해서 설치 (매번 npx 로 내려받지 않게)
```
mkdir -p /opt/ai-lt/mcp && cd /opt/ai-lt/mcp
npm init -y >/dev/null && npm install korean-law-mcp
```
2. `/etc/ai-lt/env` 에 추가
```
LAW_MCP_COMMAND=/opt/ai-lt/mcp/node_modules/.bin/korean-law-mcp
```
3. 도구 목록 보기
```
cd /opt/ai-lt/server
set -a && . /etc/ai-lt/env && set +a
.venv/bin/python deploy/mcp_tools.py
# 도구 하나 시험: .venv/bin/python deploy/mcp_tools.py <도구이름> '{"인자이름":"형사소송법"}'
```
4. 나온 결과(도구 이름, 인자, 조문 하나 조회한 응답)를 저에게 붙여 주세요. `counsel/law_source.py` 의
   `McpLawSource` (도구 이름, 인자, 응답 읽기) 를 맞춰 드릴게요. 조문 **원문 글**이 응답에 있어야 인용 확인이 돼요.
5. 맞춘 뒤 `/etc/ai-lt/env` 에서 `LAW_SOURCE=mcp` 로 바꾸고 `sudo systemctl restart ai-lt`.
   잘 안 되면 `LAW_SOURCE=api` 로 되돌리면 바로 원래대로 돌아가요.

## 법제처 조회·교차검토가 이상할 때 (점검)
- 법제처 조회 점검: `cd /opt/ai-lt/server && set -a && . /etc/ai-lt/env && set +a && .venv/bin/python deploy/check_law.py "법령 이름" 찾을말`
- 서버 로그에서 보기: `sudo journalctl -u ai-lt --since "10 min ago" | grep -E "교차검토|법령|조문|조회"` (상태코드·한도·법령 이름만 남고 키·사용자 글은 안 남아요)
