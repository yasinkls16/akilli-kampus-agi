#!/usr/bin/env bash
# Temizlik.
#   ./scripts/clean.sh          → konteynerler, ağlar ve hacimler (Caddy CA dahil) silinir
#   ./scripts/clean.sh --all    → + runtime/ (parolalar, MQTT CA) + yerel imajlar
#                                  (temiz kurulum gösterimi: clean.sh --all && up.sh)
# results/ ve evidence/ HİÇBİR durumda silinmez.
. "$(dirname "$0")/lib.sh"
docker compose down -v --remove-orphans
if [[ "${1:-}" == "--all" ]]; then
  if [[ -d runtime/broker ]]; then   # uid 1883'e ait dosyalar → konteyner içinden silinir
    docker run --rm -v "$ROOT/runtime:/r" --entrypoint /bin/sh "${MOSQUITTO_IMAGE:?}" -c 'rm -rf /r/broker'
  fi
  rm -rf runtime
  docker image rm smartcampus/app:1.0 smartcampus/iot:1.0 smartcampus/client:1.0 2>/dev/null || true
  info "runtime/ ve yerel imajlar silindi"
fi
