#!/usr/bin/env bash
# Görev 2 — yalnız çalışan hedeflere karşı ağ yalıtımı ve yönlendirme kontrolü.
. "$(dirname "$0")/../lib.sh"
require_env
start_log 03_isolation

# Ön koşul başarısızsa negatif denemeleri çalıştırma: bağlantı hatası kanıt olmaz.
precondition() {
  local description=$1
  shift
  printf '   $ %s\n' "$*"
  if "$@"; then pass "$description"
  else fail "$description"; die "ön koşul başarısız; yalıtım testleri başlatılmadı"; fi
}

# İç komut yalnız beklenen ağ hatasını 42 ve belirteçle bildirir. Böylece
# docker exec, eksik araç veya HTTP hatası yanlışlıkla yalıtım sayılmaz.
run_probe() {
  local source=$1 program=$2 output rc=0
  shift 2
  output=$(dx "$source" sh -c "$program" sh "$@" 2>&1) || rc=$?
  [[ -z $output ]] || printf '%s\n' "$output"
  if [[ $rc -eq 42 && ${output##*$'\n'} == ISOLATION_BLOCKED ]]; then return 42; fi
  if [[ $rc -eq 42 ]]; then return 90; fi
  return "$rc"
}

http_direct() {
  run_probe "$1" '
    curl -sS --noproxy "*" -m 3 -o /dev/null "http://$1:8080/health"
    rc=$?
    if [ "$rc" -eq 7 ] || [ "$rc" -eq 28 ]; then
      printf "ISOLATION_BLOCKED\n"
      exit 42
    fi
    exit "$rc"
  ' "$2"
}
tcp_open() {
  run_probe "$1" '
    nc -z -w 3 "$1" "$2"
    rc=$?
    if [ "$rc" -eq 1 ]; then
      printf "ISOLATION_BLOCKED\n"
      exit 42
    fi
    exit "$rc"
  ' "$2" "$3"
}

log "Ön koşullar: Docker, kaynaklar, araçlar ve izinli yollar"
precondition "Docker motoru erişilebilir" docker info --format '{{.ServerVersion}}'
for s in proxy app1 app2 broker client1 client2 sensor1 sensor2; do
  id=$(docker compose ps -q --status running "$s") || die "$s durumu okunamadı"
  precondition "$s çalışıyor" test -n "$id"
done
precondition "proxy içinde wget mevcut" dx proxy sh -c 'command -v wget >/dev/null'
for s in client1 client2 sensor1 sensor2; do
  precondition "$s içinde curl ve nc mevcut" dx "$s" sh -c \
    'command -v curl >/dev/null && command -v nc >/dev/null'
done
precondition "proxy → app1 ($IP_APP1:8080) /health" dx proxy wget -q -O /dev/null "http://$IP_APP1:8080/health"
precondition "proxy → app2 ($IP_APP2:8080) /health" dx proxy wget -q -O /dev/null "http://$IP_APP2:8080/health"
precondition "client1 → $PORTAL:443" dx client1 nc -z -w 3 "$PORTAL" 443
precondition "client2 → $PORTAL:443" dx client2 nc -z -w 3 "$PORTAL" 443
precondition "sensor1 → broker:8883" dx sensor1 nc -z -w 3 broker 8883
precondition "sensor2 → broker:8883" dx sensor2 nc -z -w 3 broker 8883

log "Yasak 1: client → app IP adresi"
expect_fail "client1 → app1 HTTP ($IP_APP1:8080)" 42 http_direct client1 "$IP_APP1"
expect_fail "client1 → app2 TCP ($IP_APP2:8080)" 42 tcp_open client1 "$IP_APP2" 8080
expect_fail "client2 → app1 HTTP ($IP_APP1:8080)" 42 http_direct client2 "$IP_APP1"
expect_fail "client2 → app2 TCP ($IP_APP2:8080)" 42 tcp_open client2 "$IP_APP2" 8080

log "Yasak 2: sensor → app IP adresi"
expect_fail "sensor1 → app1 HTTP ($IP_APP1:8080)" 42 http_direct sensor1 "$IP_APP1"
expect_fail "sensor1 → app2 TCP ($IP_APP2:8080)" 42 tcp_open sensor1 "$IP_APP2" 8080
expect_fail "sensor2 → app1 HTTP ($IP_APP1:8080)" 42 http_direct sensor2 "$IP_APP1"

log "Ek: segmentler arası diğer yollar"
expect_fail "client1 → broker devices IP ($IP_BROKER_DEV:8883)" 42 tcp_open client1 "$IP_BROKER_DEV" 8883
expect_fail "client1 → broker backend IP ($IP_BROKER_BACK:8883)" 42 tcp_open client1 "$IP_BROKER_BACK" 8883
expect_fail "sensor1 → proxy users IP ($IP_PROXY_USERS:443)" 42 tcp_open sensor1 "$IP_PROXY_USERS" 443

log "proxy ve broker IP yönlendiricisi değil"
for s in proxy broker; do
  v=$(dx "$s" cat /proc/sys/net/ipv4/ip_forward) || die "$s ip_forward okunamadı"
  expect_ok "$s net.ipv4.ip_forward=0 (okunan: $v)" test "$v" = 0
done

log "Deneme: client1 backend'e proxy üzerinden statik rota ekler"
route_added=0
cleanup() {
  if [[ $route_added -eq 1 ]]; then
    dxr client1 ip route del "${IP_APP1%.*}.0/24" via "$IP_PROXY_USERS" 2>/dev/null || return 1
    route_added=0
  fi
}
trap 'cleanup || true' EXIT
dxr client1 ip route add "${IP_APP1%.*}.0/24" via "$IP_PROXY_USERS" || die "statik rota eklenemedi"
route_added=1
dx client1 ip route
expect_fail "rota olsa bile client1 → app1 (proxy paket iletmez)" 42 http_direct client1 "$IP_APP1"
cleanup || die "test rotası kaldırılamadı"
dx client1 ip route
summary
