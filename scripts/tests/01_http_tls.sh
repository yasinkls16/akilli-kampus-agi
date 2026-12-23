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

ca=/trust/caddy-root.crt
# -verify_return_error zincir veya alan adı hatasında bağlantıyı keser.
dx client1 timeout 10 openssl s_client -connect "$PORTAL:443" -servername "$PORTAL" \
  -verify_hostname "$PORTAL" -verify_return_error -CAfile "$ca" </dev/null |
  dx client1 openssl x509 -noout -subject -issuer -dates -ext subjectAltName -fingerprint -sha256
pass "CA zinciri ve $PORTAL adı doğrulandı"

for client in client1 client2; do
  previous=
  for path in / / /health /health /ping /ping; do
    case "$path" in
      /) message="Akıllı Kampüs" ;;
      /health) message=ok ;;
      /ping) message=pong ;;
    esac
    response=$(dx "$client" curl -sS --max-time 5 --cacert "$ca" -i "https://$PORTAL$path" | tr -d '\r')
    status=$(awk 'NR==1 {print $2}' <<<"$response")
    instance=$(awk 'tolower($1)=="x-instance:" {print $2}' <<<"$response")
    body=${response#*$'\n\n'}
    info "$client GET $path → HTTP $status, X-Instance: $instance, $body"
    if [[ $status == 200 && $instance =~ ^app[12]$ && $instance != "$previous" ]] &&
       dx "$client" jq -e --arg id "$instance" --arg msg "$message" \
         '.instance == $id and .message == $msg' <<<"$body" >/dev/null; then
      pass "HTTP 200, örnek kimliği, yanıt ve round_robin"
    else
      fail "$client GET $path yanıtı veya örnek sırası hatalı"
    fi
    previous=$instance
  done
done
summary
