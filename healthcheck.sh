#!/usr/bin/env bash
PORT=8080; URL="http://localhost:$PORT/"; rc=0
ok(){ echo "[OK]   $1"; }; bad(){ echo "[FAIL] $1"; rc=1; }

systemctl is-active --quiet rescue-lab && ok "service active" || bad "service not active"
ss -tln | grep -q ":$PORT " && ok "port $PORT listening" || bad "nothing on $PORT"
code=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "$URL")
[ "$code" = "200" ] && ok "HTTP 200" || bad "HTTP $code"
exit $rc
