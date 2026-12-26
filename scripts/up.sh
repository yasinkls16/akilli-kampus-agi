#!/usr/bin/env bash
# =====================================================================
#  TEK KOMUTLA KURULUM + BAŞLATMA:   ./scripts/up.sh
#  Tarayıcı gösterimi (yalnız 127.0.0.1:8443 → proxy):  ./scripts/up.sh --browser
#  Not: ilk çalıştırmada imaj indirme/derleme için internet gerekir.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -eq 0 || $# -eq 1 && $1 == --browser ]] || { echo 'Kullanım: ./scripts/up.sh [--browser]' >&2; exit 2; }
[[ -f scripts/setup.sh ]] || { echo 'HATA: scripts/setup.sh bulunamadı' >&2; exit 1; }
bash scripts/setup.sh   # zip'te çalıştırma izni kaybolsa da çalışır

. scripts/lib.sh
require_env

FILES=(-f compose.yaml)
[[ "${1:-}" == "--browser" ]] && FILES+=(-f compose.browser.yaml)

log "Compose yapılandırma kontrolü"
docker compose "${FILES[@]}" config --quiet || die "Compose yapılandırması geçersiz"
info "OK"

broker_fingerprint() {
  local file
  for file in config/mosquitto/mosquitto.conf runtime/broker/acl runtime/broker/passwd \
              runtime/broker/broker.crt runtime/broker/broker.key runtime/broker/ca.crt; do
    [[ -s $file ]] || die "$file eksik veya boş"
    sha256sum "$file"
  done | sha256sum | awk '{print $1}'
}

current=$(broker_fingerprint) || die "broker dosyaları okunamadı"
applied_file=runtime/broker-applied.sha256
applied=
[[ ! -f $applied_file ]] || applied=$(cat "$applied_file")
before=$(docker compose "${FILES[@]}" ps -q --status running broker) || die "broker durumu okunamadı"

log "Broker başlatılıyor ve TLS dinleyicisi bekleniyor"
docker compose "${FILES[@]}" up -d broker || die "broker başlatılamadı"
after=$(docker compose "${FILES[@]}" ps -q --status running broker) || die "broker durumu okunamadı"
[[ -n $after ]] || die "broker çalışmıyor"
if [[ -n $before && $before == "$after" && $current != "$applied" ]]; then
  log "Broker yapılandırması, ACL, parola veya TLS dosyası değişti; broker yeniden başlatılıyor"
  docker compose "${FILES[@]}" restart broker || die "broker yeniden başlatılamadı"
fi
ready=0
for _ in {1..30}; do
  if docker compose "${FILES[@]}" exec -T broker sh -c \
    "awk '\$2 ~ /:22B3\$/ && \$4 == \"0A\" {found=1} END {exit !found}' /proc/net/tcp /proc/net/tcp6" \
    >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ $ready -eq 1 ]] || die "broker 8883/TCP dinleyicisi 30 saniyede hazır olmadı"
tmp_state=$(mktemp runtime/.broker-applied.XXXXXX)
printf '%s\n' "$current" > "$tmp_state"
chmod 600 "$tmp_state"
mv -f "$tmp_state" "$applied_file"

log "İmajlar derleniyor ve tüm servislerin sağlığı bekleniyor"
docker compose "${FILES[@]}" up -d --build --wait --wait-timeout 180 || die "servisler sağlıklı başlatılamadı"

log "Caddy yerel kök CA sertifikası istemci güven klasörüne kopyalanıyor (özel anahtar KOPYALANMAZ)"
mkdir -p runtime/trust
tmp_ca=$(mktemp runtime/trust/.caddy-root.XXXXXX)
cleanup_ca() { [[ ! -e ${tmp_ca:-} ]] || rm -f -- "$tmp_ca"; }
trap cleanup_ca EXIT
copied=0
for _ in {1..30}; do
  : > "$tmp_ca"
  if docker compose "${FILES[@]}" cp proxy:/data/caddy/pki/authorities/local/root.crt "$tmp_ca" \
      >/dev/null 2>&1 && [[ -s $tmp_ca ]] &&
      openssl x509 -in "$tmp_ca" -noout -checkend 86400 >/dev/null 2>&1; then
    copied=1
    break
  fi
  sleep 1
done
[[ $copied -eq 1 ]] || die "Caddy kök sertifikası alınamadı veya geçersiz (docker compose logs proxy)"
chmod 644 "$tmp_ca"
mv -f "$tmp_ca" runtime/trust/caddy-root.crt
trap - EXIT
openssl x509 -in runtime/trust/caddy-root.crt -noout -subject -enddate -fingerprint -sha256

log "Çalışan servisler"
docker compose "${FILES[@]}" ps --format 'table {{.Service}}\t{{.Status}}'
info "Doğrulama: ./scripts/versions.sh && ./scripts/netinfo.sh && ./scripts/tests/03_isolation.sh"
