#!/usr/bin/env bash
# Docker motoru olmadan up.sh sırası ve hata davranışları.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d "$ROOT/.test-up-XXXXXX")
cleanup_tmp() {
  local resolved
  resolved=$(realpath "$tmp") || return
  case "$resolved" in "$ROOT"/.test-up-*) rm -rf -- "$resolved";; *) return 1;; esac
}
trap cleanup_tmp EXIT
mkdir -p "$tmp/project/scripts" "$tmp/project/config/mosquitto" "$tmp/project/runtime/trust" "$tmp/bin"
cp "$ROOT/scripts/up.sh" "$ROOT/scripts/lib.sh" "$tmp/project/scripts/"
printf 'GROUP_ID=g02\n' > "$tmp/project/.env"
printf 'mock mosquitto config\n' > "$tmp/project/config/mosquitto/mosquitto.conf"
export MOCK_LOG="$tmp/docker.log" MOCK_CERT="$tmp/mock-root.crt" MOCK_STARTED="$tmp/broker-started"
export PATH="$tmp/bin:$PATH" MSYS2_ARG_CONV_EXCL='/CN='
openssl req -x509 -newkey rsa:2048 -noenc -keyout "$tmp/mock-root.key" \
  -out "$MOCK_CERT" -days 2 -subj '/CN=Mock Caddy Root' >/dev/null 2>&1

cat > "$tmp/project/scripts/setup.sh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p runtime/broker runtime/trust
for file in acl passwd broker.crt broker.key ca.crt; do
  [[ -e runtime/broker/$file ]] || printf 'initial %s\n' "$file" > "runtime/broker/$file"
done
if [[ ${MOCK_SETUP_CHANGE:-} == acl ]]; then printf 'changed acl\n' > runtime/broker/acl; fi
MOCK
cat > "$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ ${1:-} == compose ]] || exit 99
shift
while [[ ${1:-} == -f ]]; do shift 2; done
case "${1:-}" in
  config)
    echo config >> "$MOCK_LOG"
    [[ ${MOCK_CASE:-} != config_fail ]];;
  ps)
    if [[ ${2:-} == -q ]]; then
      echo ps >> "$MOCK_LOG"
      [[ ${MOCK_RUNNING:-0} != 1 && ! -f $MOCK_STARTED ]] || echo id-broker
    else echo 'mock services'; fi;;
  up)
    if [[ ${*: -1} == broker ]]; then echo up_broker >> "$MOCK_LOG"; : > "$MOCK_STARTED"
    else
      echo up_all >> "$MOCK_LOG"
      [[ ${MOCK_CASE:-} != wait_fail ]]
    fi;;
  restart) echo restart_broker >> "$MOCK_LOG";;
  exec)
    echo broker_probe >> "$MOCK_LOG"
    [[ ${*: -1} == *':22B3$'* ]] || exit 97
    [[ ${MOCK_CASE:-} != broker_not_ready ]];;
  cp)
    echo ca_copy >> "$MOCK_LOG"
    [[ ${MOCK_CASE:-} != cp_fail ]] || exit 1
    cp "$MOCK_CERT" "${*: -1}";;
  *) exit 99;;
esac
MOCK
cat > "$tmp/bin/sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$tmp/bin/"*

run_up() {
  local name=$1 expected=$2 rc=0
  shift 2
  : > "$MOCK_LOG"
  rm -f -- "$MOCK_STARTED"
  "$@" bash "$tmp/project/scripts/up.sh" > "$tmp/$name.log" 2>&1 || rc=$?
  if [[ $expected == pass && $rc -ne 0 || $expected == fail && $rc -eq 0 ]]; then
    cat "$tmp/$name.log" >&2
    echo "FAIL $name: exit=$rc expected=$expected" >&2
    exit 1
  fi
  echo "PASS $name: exit=$rc"
}

run_up config_fail fail env MOCK_CASE=config_fail MOCK_RUNNING=1
! grep -q 'up_broker\|up_all' "$MOCK_LOG" || exit 1

run_up first_existing pass env MOCK_RUNNING=1
[[ $(grep -c '^restart_broker$' "$MOCK_LOG") -eq 1 ]] || exit 1
restart_line=$(grep -n '^restart_broker$' "$MOCK_LOG" | cut -d: -f1)
wait_line=$(grep -n '^up_all$' "$MOCK_LOG" | cut -d: -f1)
[[ $restart_line -lt $wait_line ]] || exit 1

run_up cold_start pass env MOCK_RUNNING=0
! grep -q '^restart_broker$' "$MOCK_LOG" || exit 1

run_up unchanged pass env MOCK_RUNNING=1
! grep -q '^restart_broker$' "$MOCK_LOG" || exit 1

run_up acl_changed pass env MOCK_RUNNING=1 MOCK_SETUP_CHANGE=acl
[[ $(grep -c '^restart_broker$' "$MOCK_LOG") -eq 1 ]] || exit 1

printf 'changed password hash\n' > "$tmp/project/runtime/broker/passwd"
run_up password_changed pass env MOCK_RUNNING=1
[[ $(grep -c '^restart_broker$' "$MOCK_LOG") -eq 1 ]] || exit 1

printf 'changed certificate\n' > "$tmp/project/runtime/broker/broker.crt"
run_up certificate_changed pass env MOCK_RUNNING=1
[[ $(grep -c '^restart_broker$' "$MOCK_LOG") -eq 1 ]] || exit 1

printf 'changed config\n' > "$tmp/project/config/mosquitto/mosquitto.conf"
run_up config_changed pass env MOCK_RUNNING=1
[[ $(grep -c '^restart_broker$' "$MOCK_LOG") -eq 1 ]] || exit 1

run_up broker_not_ready fail env MOCK_RUNNING=1 MOCK_CASE=broker_not_ready
! grep -q '^up_all$' "$MOCK_LOG" || exit 1

run_up wait_fail fail env MOCK_RUNNING=1 MOCK_CASE=wait_fail
! grep -q '^ca_copy$' "$MOCK_LOG" || exit 1

cp "$MOCK_CERT" "$tmp/project/runtime/trust/caddy-root.crt"
before=$(sha256sum "$tmp/project/runtime/trust/caddy-root.crt")
run_up ca_copy_fail fail env MOCK_RUNNING=1 MOCK_CASE=cp_fail
after=$(sha256sum "$tmp/project/runtime/trust/caddy-root.crt")
[[ $before == "$after" ]] || exit 1

echo 'All startup ordering and CA export regressions passed.'
