#!/usr/bin/env bash
source "$(dirname "$0")/../lib.sh"
require_env
start_log 02_dns

live=$(container_ip proxy campus_users)
[[ -n $live ]] || die "proxy için campus_users adresi bulunamadı"
info "proxy campus_users IP: $live"
dx client1 cat /etc/resolv.conf
dx client1 dig @127.0.0.11 +time=3 +tries=1 "$PORTAL." SOA
for name in "$PORTAL" proxy; do
  reply=$(dx client1 dig @127.0.0.11 +time=2 +tries=1 +noall +comments +answer "$name." A)
  echo "$reply"
  answer=$(awk '$4=="A" {print $5}' <<<"$reply")
  if [[ $answer == "$live" ]]; then pass "$name → $answer"
  else fail "$name → $answer, beklenen $live"; fi
done

for name in app1 app2; do
  expect_ok "backend içinde $name çözülüyor" dx app1 python -c     'import socket,sys; ip=socket.gethostbyname(sys.argv[1]); print(ip); sys.exit(ip!=sys.argv[2])'     "$name" "$B.1${name#app}"
  rc=0
  reply=$(dx client1 dig @127.0.0.11 +time=3 +tries=1 +noall +comments +answer "$name." A 2>&1) || rc=$?
  echo "$reply"
  if [[ $rc -ne 0 ]]; then
    # Docker Desktop tek etiketli, ağ dışında kalan adları dış çözümleyiciye
    # yönlendirebilir. Zaman aşımını tek başına yalıtım kanıtı saymayız:
    # aynı sunucudaki pozitif adlar üstte çözülmüş olmalı, hedef bu ağa bağlı
    # olmamalı ve sistem çözümleyicisi de hiçbir adres döndürmemelidir.
    users_ip=$(container_ip "$name" campus_users) || die "$name ağ üyeliği okunamadı"
    if [[ $rc -eq 9 && $reply == *'timed out'* && -z $users_ip ]] &&
       ! timeout 10 docker compose exec -T client1 getent ahostsv4 "$name" >/dev/null 2>&1; then
      pass "users içinde $name çözülmedi; ağ üyeliği yok (Docker DNS zaman aşımı, NXDOMAIN değil)"
    else
      fail "users içinde $name DNS sorgusu yanıt vermedi (dig çıkış kodu $rc)"
    fi
    continue
  fi
  if [[ $reply =~ status:\ (NXDOMAIN|NOERROR|SERVFAIL), && $reply == *"ANSWER: 0,"* ]]; then
    pass "users içinde $name için A kaydı dönmedi"
  else fail "Beklenmeyen DNS yanıtı"; fi
done
summary
