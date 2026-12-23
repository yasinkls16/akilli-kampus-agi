#!/usr/bin/env bash
source "$(dirname "$0")/../lib.sh"
require_env
start_log 02_dns

for name in "$PORTAL" proxy; do
  answer=$(dx client1 dig @127.0.0.11 +time=2 +tries=1 +short "$name." A)
  if [[ $answer == "$IP_PROXY_USERS" ]]; then pass "$name → $answer"
  else fail "$name → $answer, beklenen $IP_PROXY_USERS"; fi
done

for name in app1 app2; do
  expect_ok "backend içinde $name çözülüyor" dx app1 python -c     'import socket,sys; ip=socket.gethostbyname(sys.argv[1]); print(ip); sys.exit(ip!=sys.argv[2])'     "$name" "$B.1${name#app}"
  reply=$(dx client1 dig @127.0.0.11 +time=3 +tries=1 +noall +comments +answer "$name." A)
  echo "$reply"
  if [[ $reply =~ status:\ (NXDOMAIN|NOERROR|SERVFAIL), && $reply == *"ANSWER: 0,"* ]]; then
    pass "users içinde $name için A kaydı dönmedi"
  else fail "Beklenmeyen DNS yanıtı"; fi
done
summary
