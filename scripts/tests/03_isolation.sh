#!/usr/bin/env bash
# Görev 2 — Doğrudan erişim yasakları (hedefler AYAKTAYKEN), yönlendirici olmama kanıtı.
. "$(dirname "$0")/../lib.sh"; require_env; start_log 03_isolation
http_direct() { dx "$1" curl -sS -m 3 -o /dev/null "http://$2:8080/health"; }
tcp_open()    { dx "$1" nc -z -w 3 "$2" "$3"; }

log "Ön koşul: hedefler çalışıyor"
expect_ok "proxy → app1 ($IP_APP1:8080) /health" dx proxy wget -q -O /dev/null "http://$IP_APP1:8080/health"
expect_ok "proxy → app2 ($IP_APP2:8080) /health" dx proxy wget -q -O /dev/null "http://$IP_APP2:8080/health"
expect_ok "izinli yol: client1 → $PORTAL:443"   tcp_open client1 "$PORTAL" 443
expect_ok "izinli yol: sensor1 → broker:8883"    tcp_open sensor1 broker 8883

log "Yasak 1: client → app IP adresi"
expect_fail "client1 → app1 HTTP ($IP_APP1:8080)" http_direct client1 "$IP_APP1"
expect_fail "client1 → app2 TCP  ($IP_APP2:8080)" tcp_open client1 "$IP_APP2" 8080
expect_fail "client2 → app1 HTTP ($IP_APP1:8080)" http_direct client2 "$IP_APP1"
expect_fail "client2 → app2 TCP  ($IP_APP2:8080)" tcp_open client2 "$IP_APP2" 8080

log "Yasak 2: sensor → app IP adresi"
expect_fail "sensor1 → app1 HTTP ($IP_APP1:8080)" http_direct sensor1 "$IP_APP1"
expect_fail "sensor1 → app2 TCP  ($IP_APP2:8080)" tcp_open sensor1 "$IP_APP2" 8080
expect_fail "sensor2 → app1 HTTP ($IP_APP1:8080)" http_direct sensor2 "$IP_APP1"

log "Ek: segmentler arası diğer yollar"
expect_fail "client1 → broker devices IP ($IP_BROKER_DEV:8883)" tcp_open client1 "$IP_BROKER_DEV" 8883
expect_fail "client1 → broker backend IP ($IP_BROKER_BACK:8883)" tcp_open client1 "$IP_BROKER_BACK" 8883
expect_fail "sensor1 → proxy users IP ($IP_PROXY_USERS:443)"    tcp_open sensor1 "$IP_PROXY_USERS" 443

log "proxy ve broker IP yönlendiricisi değil"
for s in proxy broker; do
  v=$(dx "$s" cat /proc/sys/net/ipv4/ip_forward)
  expect_ok "$s net.ipv4.ip_forward=0 (okunan: $v)" test "$v" = 0
done

log "Deneme: client1 backend'e proxy üzerinden statik rota ekler"
cleanup() { dxr client1 ip route del "${IP_APP1%.*}.0/24" via "$IP_PROXY_USERS" 2>/dev/null || true; }
trap cleanup EXIT
dxr client1 ip route add "${IP_APP1%.*}.0/24" via "$IP_PROXY_USERS"
dx client1 ip route
expect_fail "rota olsa bile client1 → app1 (proxy paket iletmez)" http_direct client1 "$IP_APP1"
cleanup
dx client1 ip route
summary
