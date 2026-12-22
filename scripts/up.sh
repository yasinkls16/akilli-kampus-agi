#!/usr/bin/env bash
# =====================================================================
#  TEK KOMUTLA KURULUM + BAŞLATMA:   ./scripts/up.sh
#  Tarayıcı gösterimi (yalnız 127.0.0.1:8443 → proxy):  ./scripts/up.sh --browser
#  Not: ilk çalıştırmada imaj indirme/derleme için internet gerekir.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
# Broker'ın açılışta okuduğu dosyalar (ACL, sertifika) değişirse çalışan broker yeniden başlatılmalı
broker_sum() { { cat runtime/pki/acl runtime/pki/broker.crt 2>/dev/null || true; } | cksum; }
sum_before=$(broker_sum)

if [[ -f scripts/setup.sh ]]; then
  bash scripts/setup.sh   # `bash` ile: zip'ten çıkan dosyalarda çalıştırma izni kaybolmuş olabilir
elif [[ ! -f .env ]]; then
  cp .env.example .env
  sed -i "s/^HOST_UID=.*/HOST_UID=$(id -u)/; s/^HOST_GID=.*/HOST_GID=$(id -g)/" .env
  echo ".env oluşturuldu. Lütfen .env içindeki GROUP_ID değerini (ör. g07) ayarlayıp tekrar çalıştırın."
  exit 1
fi

. scripts/lib.sh
require_env

FILES=(-f compose.yaml)
[[ "${1:-}" == "--browser" ]] && FILES+=(-f compose.browser.yaml)

log "Compose yapılandırma kontrolü"
docker compose "${FILES[@]}" config --quiet && info "OK"

log "İmajlar derleniyor ve servisler başlatılıyor"
broker_was_running=$(docker compose ps -q --status running broker 2>/dev/null || true)
docker compose "${FILES[@]}" up -d --build --wait --wait-timeout 180
if [[ -n $broker_was_running && $sum_before != "$(broker_sum)" ]]; then
  log "ACL veya broker sertifikası değişti → broker yeniden başlatılıyor"
  docker compose restart broker
  docker compose "${FILES[@]}" up -d --wait --wait-timeout 120
fi

log "Caddy yerel kök CA sertifikası istemci güven klasörüne kopyalanıyor (özel anahtar KOPYALANMAZ)"
mkdir -p runtime/trust
for _ in $(seq 1 30); do
  docker compose cp proxy:/data/caddy/pki/authorities/local/root.crt runtime/trust/caddy-root.crt \
    >/dev/null 2>&1 && break
  sleep 1
done
[[ -s runtime/trust/caddy-root.crt ]] || die "Caddy kök sertifikası alınamadı (docker compose logs proxy)"
chmod 644 runtime/trust/caddy-root.crt
openssl x509 -in runtime/trust/caddy-root.crt -noout -subject -enddate -fingerprint -sha256

log "Çalışan servisler"
docker compose ps --format 'table {{.Service}}\t{{.Status}}'
info "Doğrulama: ./scripts/versions.sh && ./scripts/netinfo.sh && ./scripts/tests/03_isolation.sh"
