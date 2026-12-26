#!/usr/bin/env bash
# Ortak yardımcılar — diğer betikler tarafından `source` edilir.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [[ -f .env ]]; then set -a; . ./.env; set +a; fi

# ---- adres planı (compose.yaml ile aynı) ----
U=${NET_USERS_PREFIX:-10.77.10}; D=${NET_DEVICES_PREFIX:-10.77.20}; B=${NET_BACKEND_PREFIX:-10.77.30}
IP_PROXY_USERS="$U.10"; IP_CLIENT1="$U.21"; IP_CLIENT2="$U.22"
IP_BROKER_DEV="$D.10";  IP_SENSOR1="$D.21"; IP_SENSOR2="$D.22"
IP_PROXY_BACK="$B.10";  IP_APP1="$B.11";    IP_APP2="$B.12"; IP_BROKER_BACK="$B.20"; IP_COLLECTOR="$B.30"
PORTAL="portal.${GROUP_ID:-gXX}.test"
SERVICES=(proxy app1 app2 broker collector sensor1 sensor2 client1 client2)
NETWORKS=(campus_users campus_devices campus_backend)
export IP_PROXY_USERS IP_CLIENT1 IP_CLIENT2 IP_BROKER_DEV IP_SENSOR1 IP_SENSOR2 \
       IP_PROXY_BACK IP_APP1 IP_APP2 IP_BROKER_BACK IP_COLLECTOR PORTAL

dc()  { docker compose "$@"; }
dx()  { docker compose exec -T "$@"; }        # konteynerde komut (servisin kendi kullanıcısıyla)
dxr() { docker compose exec -T -u 0 "$@"; }   # root olarak (tc, ip neigh, tcpdump)

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then B1=$'\033[1;34m'; G1=$'\033[1;32m'; R1=$'\033[1;31m'; X0=$'\033[0m'
else B1=; G1=; R1=; X0=; fi
log()  { printf '\n%s== %s%s\n' "$B1" "$*" "$X0"; }
info() { printf '   %s\n' "$*"; }
die()  { printf '%sHATA:%s %s\n' "$R1" "$X0" "$*" >&2; exit 1; }

PASS=0; FAIL=0
pass() { printf '%s[PASS]%s %s\n' "$G1" "$X0" "$*"; PASS=$((PASS + 1)); }
fail() { printf '%s[FAIL]%s %s\n' "$R1" "$X0" "$*"; FAIL=$((FAIL + 1)); }

# expect_ok   "açıklama" komut...  → komut BAŞARILI olmalı
# expect_fail "açıklama" beklenen_kod komut... → yalnız belirtilen kod kabul edilir.
expect_ok() {
  local d=$1; shift; printf '   $ %s\n' "$*"
  if "$@"; then pass "$d"; else fail "$d"; fi
}
expect_fail() {
  local d=$1 expected=$2 rc
  shift 2
  [[ $expected =~ ^[0-9]+$ && $expected -gt 0 && $expected -lt 126 && $# -gt 0 ]] ||
    die "expect_fail: beklenen hata kodu (1..125) ve komut gerekli"
  printf '   $ %s\n' "$*"
  if "$@"; then
    fail "$d — beklenmedik şekilde başarılı"
  else
    rc=$?
    if [[ $rc -eq $expected ]]; then pass "$d — beklenen çıkış kodu: $rc"
    else fail "$d — çıkış kodu $rc, beklenen $expected"; fi
  fi
}
summary() {
  printf '\nSonuç: %s%d PASS%s, %s%d FAIL%s\n' "$G1" "$PASS" "$X0" "$R1" "$FAIL" "$X0"
  [[ $FAIL -eq 0 ]]
}

# start_log <ad>: çıktıyı hem ekrana hem evidence/tests/<ad>_<zaman>.log dosyasına yazar
start_log() {
  mkdir -p evidence/tests
  LOGFILE="evidence/tests/$1_$(date +%Y%m%dT%H%M%S).log"
  exec > >(tee -a "$LOGFILE") 2>&1
  info "$(date -Is) — log: $LOGFILE"
}

require_env() {
  [[ "${GROUP_ID:-}" =~ ^g[0-9]{2}$ ]] || die ".env yok veya GROUP_ID geçersiz — önce ./scripts/up.sh"
}

# container_ip <servis> <docker-ağ-adı>
container_ip() {
  docker inspect -f "{{with index .NetworkSettings.Networks \"$2\"}}{{.IPAddress}}{{end}}" \
    "$(docker compose ps -q "$1")"
}
