#!/usr/bin/env bash
# Docker motoru olmadan setup akışı, sertifikalar ve tekrar çalıştırma kontrolü.
# Mosquitto parola aracı ve UID/chown işlemi burada SAHTEDİR; broker kanıtı değildir.
set -euo pipefail
trap 'echo "setup mock test failed at line $LINENO" >&2' ERR
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d "$ROOT/.test-setup-XXXXXX")
cleanup_tmp() {
  local resolved
  resolved=$(realpath "$tmp") || return
  case "$resolved" in "$ROOT"/.test-setup-*) rm -rf -- "$resolved";; *) return 1;; esac
}
trap cleanup_tmp EXIT
mkdir -p "$tmp/project/scripts" "$tmp/project/config/mosquitto" "$tmp/bin"
cp "$ROOT/scripts/setup.sh" "$tmp/project/scripts/"
cp "$ROOT/.env.example" "$tmp/project/"
cp "$ROOT/config/mosquitto/acl.template" "$tmp/project/config/mosquitto/"

cat > "$tmp/bin/uname" <<'MOCK'
#!/usr/bin/env bash
echo Linux
MOCK
cat > "$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case " $* " in
  *' info --format '*) echo mock-engine; exit 0;;
  *' --entrypoint id '*) echo 1883; exit 0;;
  *' --entrypoint mosquitto_passwd '*)
    for arg in "$@"; do
      case "$arg" in type=bind,src=*,dst=/work) path=${arg#type=bind,src=}; path=${path%,dst=/work}/passwd;; esac
    done
    [[ -n ${path:-} && -s $path ]] || exit 1
    awk -F: '{print $1 ":$7$MOCK"}' "$path" > "$path.converted"
    mv "$path.converted" "$path"
    exit 0;;
  *' --entrypoint sh '*) exit 0;;
esac
echo "unexpected docker call" >&2
exit 99
MOCK
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" MSYS2_ARG_CONV_EXCL='/CN='
project="$tmp/project"

expect_failure() {
  local text=$1 output rc=0
  output=$(bash "$project/scripts/setup.sh" 2>&1) || rc=$?
  [[ $rc -ne 0 && $output == *"$text"* ]] || {
    printf 'Expected failure: %s; got rc=%s\n%s\n' "$text" "$rc" "$output" >&2
    exit 1
  }
}

expect_failure '.env oluşturuldu'
[[ -s $project/.env ]] || { echo '.env not created' >&2; exit 1; }
sed -i 's/^GROUP_ID=gXX$/GROUP_ID=g02/' "$project/.env"
if ! bash "$project/scripts/setup.sh" > "$tmp/first.log" 2>&1; then
  cat "$tmp/first.log" >&2
  exit 1
fi
[[ -s $project/runtime/broker/passwd && -s $project/runtime/trust/mqtt-ca.crt ]] || exit 1
[[ ! -e $project/runtime/trust/ca.key && ! -e $project/runtime/broker/ca.key ]] || exit 1
[[ $(grep -c '^user ' "$project/runtime/broker/acl") -eq 3 ]] || exit 1

files=(runtime/pki/ca.key runtime/pki/ca.crt runtime/broker/broker.key
       runtime/broker/broker.crt runtime/broker/passwd runtime/secrets/sensor1.pw
       runtime/secrets/sensor2.pw runtime/secrets/collector.pw)
before=$(for f in "${files[@]}"; do sha256sum "$project/$f"; done)
bash "$project/scripts/setup.sh" > "$tmp/second.log"
after=$(for f in "${files[@]}"; do sha256sum "$project/$f"; done)
[[ $before == "$after" ]] || { echo 'setup changed existing identities' >&2; exit 1; }

rm "$project/runtime/trust/mqtt-ca.crt"
bash "$project/scripts/setup.sh" > "$tmp/trust-repair.log"
cmp -s "$project/runtime/pki/ca.crt" "$project/runtime/trust/mqtt-ca.crt" || exit 1
after=$(for f in "${files[@]}"; do sha256sum "$project/$f"; done)
[[ $before == "$after" ]] || { echo 'trust repair rotated identities' >&2; exit 1; }

sed -i 's/^GROUP_ID=g02$/GROUP_ID=g03/' "$project/.env"
expect_failure 'GROUP_ID mevcut MQTT kimliğiyle uyuşmuyor'
sed -i 's/^GROUP_ID=g03$/GROUP_ID=g02/' "$project/.env"
printf 'tamper\n' > "$project/runtime/broker/acl"
bash "$project/scripts/setup.sh" > "$tmp/acl-refresh.log"
grep -q 'MQTT ACL şablondan yenilendi' "$tmp/acl-refresh.log" || exit 1
grep -q 'campus/g02/sensor1/temperature' "$project/runtime/broker/acl" || exit 1
after=$(for f in "${files[@]}"; do sha256sum "$project/$f"; done)
[[ $before == "$after" ]] || { echo 'ACL refresh rotated identities' >&2; exit 1; }
rm "$project/runtime/secrets/sensor1.pw"
expect_failure 'MQTT dosyaları kısmi'

echo 'PASS: first setup, TLS verification, idempotency, CA export/ACL refresh, group/partial-state detection'
