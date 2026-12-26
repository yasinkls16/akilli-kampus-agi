#!/usr/bin/env bash
# Docker gerektirmeyen Faz 1 regresyonları: kısa ömürlü sahte proje kopyası.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d "$ROOT/.test-network-XXXXXX")
cleanup_tmp() {
  local resolved
  resolved=$(realpath "$tmp") || return
  case "$resolved" in
    "$ROOT"/.test-network-*) rm -rf -- "$resolved" ;;
    *) echo "unsafe test cleanup path: $resolved" >&2; return 1 ;;
  esac
}
trap cleanup_tmp EXIT
mkdir -p "$tmp/project/scripts/tests" "$tmp/bin"
cp "$ROOT/scripts/lib.sh" "$ROOT/scripts/netinfo.sh" "$tmp/project/scripts/"
cp "$ROOT/scripts/tests/03_isolation.sh" "$tmp/project/scripts/tests/"
printf 'GROUP_ID=g02\n' > "$tmp/project/.env"

cat > "$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'info --format')
    [[ ${MOCK_CASE:-ok} != daemon_error ]] || exit 1
    echo 'mock-engine';;
  'compose ps')
    service=${*: -1}
    [[ ${MOCK_CASE:-ok} != stopped || $service != sensor2 ]] || exit 0
    echo "id-$service";;
  'compose exec')
    shift 2
    if [[ $1 == -T ]]; then shift; fi
    if [[ $1 == -u ]]; then shift 2; fi
    service=$1; shift
    if [[ $1 == sh && $2 == -c ]]; then
      if [[ ${MOCK_CASE:-ok} == missing_tool && $service == sensor1 && $3 == *'command -v'* ]]; then exit 127; fi
      if [[ ${MOCK_CASE:-ok} == exec_error && $3 == *ISOLATION_BLOCKED* ]]; then exit 1; fi
      if [[ ${MOCK_CASE:-ok} == missing_during_probe && $3 == *ISOLATION_BLOCKED* ]]; then exit 127; fi
      if [[ ${MOCK_CASE:-ok} == false_marker && $3 == *ISOLATION_BLOCKED* ]]; then echo 'exec failed'; exit 42; fi
      "$@"
    elif [[ $1 == cat && $2 == /proc/sys/net/ipv4/ip_forward ]]; then echo 0
    elif [[ $1 == ip ]]; then
      [[ ${MOCK_CASE:-ok} != ip_error ]] || exit 1
      echo 'mock route/address'
    else "$@"; fi;;
  'network inspect')
    if [[ ${3:-} == --format ]]; then echo 'mock network'; else echo '{}'; fi;;
  'network ls') echo 'mock networks';;
  'inspect -f')
    [[ ${MOCK_CASE:-ok} != inspect_error ]] || exit 1
    [[ ${MOCK_CASE:-ok} != empty_network ]] || exit 0
    printf 'campus_backend 10.77.30.11 10.77.30.1\n\n';;
  *) echo "unexpected docker call: $*" >&2; exit 99;;
esac
MOCK
cat > "$tmp/bin/nc" <<'MOCK'
#!/usr/bin/env bash
host=${*: -2:1}
case "$host" in broker|portal.*) exit 0;; *) exit 1;; esac
MOCK
cat > "$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
exit 7
MOCK
cat > "$tmp/bin/wget" <<'MOCK'
#!/usr/bin/env bash
[[ ${MOCK_CASE:-ok} != target_down ]] || exit 1
exit 0
MOCK
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" GROUP_ID=g02

check_case() {
  local name=$1 expected=$2 pattern=$3 result=0
  shift 3
  "$@" > "$tmp/$name.log" 2>&1 || result=$?
  if [[ $expected == pass && $result -ne 0 || $expected == fail && $result -eq 0 ]]; then
    cat "$tmp/$name.log" >&2
    echo "FAIL: $name exit=$result, expected=$expected" >&2
    exit 1
  fi
  if [[ -n $pattern ]] && ! grep -Fq -- "$pattern" "$tmp/$name.log"; then
    cat "$tmp/$name.log" >&2
    echo "FAIL: $name missing $pattern" >&2
    exit 1
  fi
  echo "PASS: $name (exit=$result)"
}

check_case netinfo_blank pass 'proxy net.ipv4.ip_forward=0' \
  bash "$tmp/project/scripts/netinfo.sh"
[[ $(grep -c '^| ' "$tmp/project/evidence/network/ip_plan.md") -eq 10 ]] ||
  { echo 'FAIL: IP plan missing service rows' >&2; exit 1; }
MOCK_CASE=inspect_error check_case netinfo_inspect_error fail '' \
  bash "$tmp/project/scripts/netinfo.sh"
MOCK_CASE=empty_network check_case netinfo_empty_network fail 'ağ adresi bulunamadı' \
  bash "$tmp/project/scripts/netinfo.sh"
MOCK_CASE=ip_error check_case netinfo_ip_error fail 'ip addr/route okunamadı' \
  bash "$tmp/project/scripts/netinfo.sh"

check_case isolation_ok pass '0 FAIL' bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=daemon_error check_case isolation_daemon fail 'ön koşul başarısız' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=stopped check_case isolation_stopped fail 'sensor2 çalışıyor' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=target_down check_case isolation_target_down fail 'ön koşul başarısız' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=missing_tool check_case isolation_missing_tool fail 'sensor1 içinde curl ve nc mevcut' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=exec_error check_case isolation_exec_error fail 'çıkış kodu 1, beklenen 42' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=missing_during_probe check_case isolation_probe_tool_error fail 'çıkış kodu 127, beklenen 42' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"
MOCK_CASE=false_marker check_case isolation_false_marker fail 'çıkış kodu 90, beklenen 42' \
  bash "$tmp/project/scripts/tests/03_isolation.sh"

echo 'All network helper regressions passed.'
