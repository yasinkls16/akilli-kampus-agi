#!/usr/bin/env bash
source "$(dirname "$0")/../lib.sh"
require_env
start_log 01_http_tls

url="https://$PORTAL/ping"
# Yalnız sertifika doğrulama hatası beklenir, bağlantı hatası kabul edilmez.
rc=0
dx client1 curl -sS --max-time 5 -o /dev/null "$url" || rc=$?
if [[ $rc == 60 ]]; then pass "Yerel CA olmadan sertifika reddedildi"
else fail "curl çıkış kodu $rc, beklenen 60"; fi

for client in client1 client2; do
  previous=
  for i in {1..4}; do
    response=$(dx "$client" curl -sS --max-time 5 --cacert /trust/caddy-root.crt \
      -o /dev/null -D - "$url" | tr -d '\r' | awk '
        /^HTTP\// { status=$2 }
        tolower($1)=="x-instance:" { instance=$2 }
        END { print status, instance }') || response=
    info "$client #$i → $response"
    if [[ $response =~ ^200\ app[12]$ && $response != "$previous" ]]; then
      pass "HTTPS 200 ve beklenen örnek"
    else
      fail "HTTPS veya round_robin kontrolü"
    fi
    previous=$response
  done
done
summary
