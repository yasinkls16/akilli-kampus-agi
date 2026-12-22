#!/usr/bin/env bash
# Servisleri durdurur ve kaldırır. Caddy CA hacmi, sırlar ve sonuçlar KORUNUR.
. "$(dirname "$0")/lib.sh"
docker compose down --remove-orphans
