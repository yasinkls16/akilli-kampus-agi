#!/usr/bin/env bash
# Görev 1 kanıtı: Linux/araç sürümleri, compose kontrolü, imaj digest'leri, çalışan servisler.
. "$(dirname "$0")/lib.sh"; require_env
OUT=evidence/versions.txt
{
  echo "# Sürüm listesi — $(date -Is)"
  echo; echo "## Ana makine"
  uname -srmo
  (. /etc/os-release && echo "$PRETTY_NAME")
  echo "CPU: $(nproc) çekirdek | RAM: $(free -h | awk '/^Mem:/{print $2}') | boş disk: $(df -h . | awk 'NR==2{print $4}')"
  echo; echo "## Docker"
  docker version --format 'Engine {{.Server.Version}} | API {{.Server.APIVersion}} | Client {{.Client.Version}}'
  docker compose version
  echo; echo "## Compose yapılandırma kontrolü"
  docker compose config --quiet && echo "docker compose config: OK"
  echo; echo "## İmajlar (referans → yerel digest)"
  for img in $(docker compose config --images | sort -u); do
    printf '%-45s %s\n' "$img" "$(docker image inspect --format \
      '{{if .RepoDigests}}{{index .RepoDigests 0}}{{else}}yerel derleme {{.Id}}{{end}}' "$img" 2>/dev/null || echo yok)"
  done
  echo; echo "## Konteyner içi araçlar"
  dx proxy caddy version
  dx broker sh -c 'mosquitto -h 2>&1 | sed -n 1p'
  dx app1 python --version
  dx collector python -c 'import paho.mqtt, ssl; print("paho-mqtt", paho.mqtt.__version__, "|", ssl.OPENSSL_VERSION)'
  dx client1 sh -c 'curl --version | sed -n 1p; dig -v 2>&1; tcpdump --version 2>&1 | sed -n 1p; tshark --version 2>&1 | sed -n 1p; openssl version; tc -V'
  echo; echo "## Çalışan servisler"
  docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
} 2>&1 | tee "$OUT"
info "kaydedildi: $OUT"
