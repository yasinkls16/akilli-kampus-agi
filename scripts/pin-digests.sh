#!/usr/bin/env bash
# Temel imajları çekip .env'deki etiketleri etiket@sha256:digest biçimine sabitler.
# Çok mimarili imajlarda kaydedilen digest manifest listesine aittir.
. "$(dirname "$0")/lib.sh"; require_env
for var in CADDY_IMAGE MOSQUITTO_IMAGE PYTHON_IMAGE; do
  ref=${!var}; base=${ref%%@*}
  docker pull -q "$base" >/dev/null
  digest=$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$base" \
           | sed -n 's/.*@\(sha256:[0-9a-f]\{64\}\).*/\1/p' | sed -n 1p)
  [[ -n $digest ]] || die "$base için digest bulunamadı"
  sed -i "s|^${var}=.*|${var}=${base}@${digest}|" .env
  echo "${var}=${base}@${digest}"
done
info ".env güncellendi; aynı değerleri .env.example'a da yazabilirsiniz."
