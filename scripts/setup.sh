#!/usr/bin/env bash
# Yerel MQTT PKI, kullanıcı sırları ve broker ACL'sini tekrar çalıştırılabilir kurar.
# Gerçek parolalar ve özel anahtarlar yalnız runtime/ altında kalır.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
umask 077

die() { printf 'HATA: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 gerekli"; }

[[ $(uname -s) == Linux ]] || die "setup.sh Linux makinesinde/VM'de çalıştırılmalı"
for tool in docker openssl id mktemp sed cmp awk wc realpath cp mv; do need "$tool"; done
[[ $(id -u) -ne 0 ]] || die "setup.sh normal kullanıcıyla çalıştırılmalı (sudo kullanmayın)"

if [[ ! -f .env ]]; then
  cp .env.example .env
  sed -i "s/^HOST_UID=.*/HOST_UID=$(id -u)/; s/^HOST_GID=.*/HOST_GID=$(id -g)/" .env
  chmod 600 .env
  die ".env oluşturuldu. GROUP_ID=g02 gibi gerçek grup numaranızı yazıp yeniden çalıştırın"
fi

set -a
# Bu dosya yalnız yerel proje sahibi tarafından düzenlenir; up.sh de aynı dosyayı source eder.
. ./.env
set +a
[[ ${GROUP_ID:-} =~ ^g[0-9]{2}$ ]] || die "GROUP_ID gXX değil, g02 biçiminde gerçek grup numarası olmalı"
[[ ${HOST_UID:-} =~ ^[0-9]+$ && ${HOST_GID:-} =~ ^[0-9]+$ ]] || die "HOST_UID/HOST_GID sayısal olmalı"
[[ $HOST_UID -eq $(id -u) && $HOST_GID -eq $(id -g) ]] || die "HOST_UID/HOST_GID, çalışan kullanıcıyla uyuşmuyor"
[[ ${MOSQUITTO_IMAGE:-} ]] || die "MOSQUITTO_IMAGE .env içinde tanımlı olmalı"

docker info --format '{{.ServerVersion}}' >/dev/null || die "Docker motoruna erişilemiyor"
# İmaj yoksa ilk çalıştırmada indirilir. Aynı sürümün mosquitto_passwd aracını kullanırız.
broker_gid=$(docker run --rm --entrypoint id "$MOSQUITTO_IMAGE" -g mosquitto) || die "Mosquitto imajı/grubu okunamadı"
[[ $broker_gid =~ ^[0-9]+$ ]] || die "Mosquitto grup kimliği geçersiz"

mkdir -p runtime
chmod 700 runtime
shopt -s nullglob
leftovers=(runtime/.mqtt-setup.*)
[[ ${#leftovers[@]} -eq 0 ]] || die "önceki MQTT hazırlığından geçici dizin kaldı; içeriğini güvenle inceleyip kaldırın"
for path in runtime/pki runtime/broker runtime/secrets runtime/trust; do
  [[ ! -L $path ]] || die "$path sembolik bağ olamaz"
done
assets=(
  runtime/pki/ca.key runtime/pki/ca.crt runtime/pki/group_id
  runtime/broker/ca.crt runtime/broker/broker.crt runtime/broker/broker.key
  runtime/broker/passwd runtime/broker/acl
  runtime/secrets/sensor1.pw runtime/secrets/sensor2.pw runtime/secrets/collector.pw
)
count=0
for file in "${assets[@]}"; do [[ ! -e $file ]] || count=$((count + 1)); done
[[ $count -eq 0 || $count -eq ${#assets[@]} ]] || die "MQTT dosyaları kısmi: ${count}/${#assets[@]}. Yedekleyip onarın; setup otomatik üzerine yazmaz"

verify_material() {
  [[ $(cat runtime/pki/group_id) == "$GROUP_ID" ]] || die "GROUP_ID mevcut MQTT kimliğiyle uyuşmuyor; sırları sessizce döndürmüyoruz"
  for file in "${assets[@]}"; do [[ -s $file ]] || die "$file boş"; done
  openssl x509 -in runtime/pki/ca.crt -noout -checkend 86400 >/dev/null || die "MQTT CA sertifikası geçersiz/süresi doluyor"
  openssl x509 -in runtime/broker/broker.crt -noout -checkend 86400 >/dev/null || die "broker sertifikası geçersiz/süresi doluyor"
  openssl verify -CAfile runtime/pki/ca.crt -purpose sslserver runtime/broker/broker.crt >/dev/null || die "broker sertifika zinciri geçersiz"
  openssl x509 -in runtime/broker/broker.crt -noout -checkhost broker >/dev/null || die "broker DNS SAN eksik"
  openssl x509 -in runtime/broker/broker.crt -noout -checkhost "broker.$GROUP_ID.test" >/dev/null || die "broker FQDN SAN eksik"
  cmp -s runtime/pki/ca.crt runtime/broker/ca.crt || die "broker CA sertifikası uyuşmuyor"
  cmp -s runtime/pki/ca.crt runtime/trust/mqtt-ca.crt || die "istemci CA sertifikası eksik veya uyuşmuyor"
  local ca_pub cert_pub server_pub server_cert_pub
  ca_pub=$(openssl pkey -in runtime/pki/ca.key -pubout 2>/dev/null | openssl dgst -sha256) || die "CA anahtarı okunamadı"
  cert_pub=$(openssl x509 -in runtime/pki/ca.crt -pubkey -noout | openssl dgst -sha256) || die "CA sertifikası okunamadı"
  [[ $ca_pub == "$cert_pub" ]] || die "CA anahtarı/sertifikası eşleşmiyor"
  server_pub=$(openssl pkey -in runtime/broker/broker.key -pubout 2>/dev/null | openssl dgst -sha256) || die "broker anahtarı okunamadı"
  server_cert_pub=$(openssl x509 -in runtime/broker/broker.crt -pubkey -noout | openssl dgst -sha256) || die "broker sertifikası okunamadı"
  [[ $server_pub == "$server_cert_pub" ]] || die "broker anahtarı/sertifikası eşleşmiyor"
  for user in sensor1 sensor2 collector; do
    [[ -s runtime/secrets/$user.pw ]] || die "$user parola dosyası boş"
    awk -F: -v user="$user" '$1==user && $2 ~ /^\$7\$/ {found++} END {exit found==1 ? 0 : 1}' \
      runtime/broker/passwd || die "$user parola özeti eksik/geçersiz"
  done
  [[ $(wc -l < runtime/broker/passwd) -eq 3 ]] || die "beklenmeyen MQTT hesabı var"
  [[ -r runtime/broker/broker.key && -r runtime/secrets/sensor1.pw ]] || die "host dosya izinleri geçersiz"
}

render_acl() { sed "s/@GROUP_ID@/$GROUP_ID/g" config/mosquitto/acl.template; }

if [[ $count -eq 0 ]]; then
  [[ ! -e runtime/pki && ! -e runtime/broker && ! -e runtime/secrets ]] ||
    die "kısmi MQTT dizini bulundu; önce yedekleyip inceleyin"
  stage=$(mktemp -d "$ROOT/runtime/.mqtt-setup.XXXXXX")
  cleanup_stage() {
    local resolved
    resolved=$(realpath "$stage") || return
    case "$resolved" in "$ROOT"/runtime/.mqtt-setup.*) rm -rf -- "$resolved";; *) die "geçersiz geçici dizin: $resolved";; esac
  }
  trap cleanup_stage EXIT
  mkdir -m 700 "$stage/pki" "$stage/broker" "$stage/secrets"

  printf '%s\n' "$GROUP_ID" > "$stage/pki/group_id"
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$stage/pki/ca.key" >/dev/null 2>&1 ||
    die "MQTT CA anahtarı üretilemedi"
  openssl req -new -x509 -sha256 -days 3650 -key "$stage/pki/ca.key" \
    -out "$stage/pki/ca.crt" -subj "/CN=Smart Campus MQTT CA $GROUP_ID" \
    -addext 'basicConstraints=critical,CA:TRUE' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' >/dev/null 2>&1 || die "MQTT CA sertifikası üretilemedi"
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$stage/broker/broker.key" >/dev/null 2>&1 ||
    die "broker anahtarı üretilemedi"
  openssl req -new -key "$stage/broker/broker.key" -out "$stage/broker/broker.csr" -subj '/CN=broker' >/dev/null 2>&1 ||
    die "broker sertifika isteği üretilemedi"
  cat > "$stage/broker/broker.ext" <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:broker,DNS:broker.$GROUP_ID.test
EXT
  openssl x509 -req -sha256 -days 825 -in "$stage/broker/broker.csr" \
    -CA "$stage/pki/ca.crt" -CAkey "$stage/pki/ca.key" -CAcreateserial \
    -extfile "$stage/broker/broker.ext" -out "$stage/broker/broker.crt" >/dev/null 2>&1 ||
    die "broker sertifikası imzalanamadı"
  cp "$stage/pki/ca.crt" "$stage/broker/ca.crt"
  render_acl > "$stage/broker/acl"
  for user in sensor1 sensor2 collector; do
    openssl rand -hex 24 > "$stage/secrets/$user.pw"
    printf '%s:%s\n' "$user" "$(cat "$stage/secrets/$user.pw")" >> "$stage/broker/passwd"
  done
  # -U düz metin geçici dosyayı aynı imajın PBKDF2 parola özeti biçimine çevirir.
  docker run --rm --user "$HOST_UID:$HOST_GID" \
    --mount "type=bind,src=$stage/broker,dst=/work" --entrypoint mosquitto_passwd \
    "$MOSQUITTO_IMAGE" -U /work/passwd >/dev/null || die "parola özeti üretilemedi"
  rm -f "$stage/broker/broker.csr" "$stage/broker/broker.ext" "$stage/pki/ca.srl"
  openssl verify -CAfile "$stage/pki/ca.crt" -purpose sslserver "$stage/broker/broker.crt" >/dev/null ||
    die "üretilen broker sertifikası doğrulanamadı"
  openssl x509 -in "$stage/broker/broker.crt" -noout -checkhost broker >/dev/null ||
    die "üretilen broker DNS adı doğrulanamadı"
  openssl x509 -in "$stage/broker/broker.crt" -noout -checkhost "broker.$GROUP_ID.test" >/dev/null ||
    die "üretilen broker FQDN adı doğrulanamadı"
  [[ $(wc -l < "$stage/broker/passwd") -eq 3 ]] || die "parola dosyasında üç kullanıcı yok"
  # Broker root olmayan mosquitto kullanıcısı olarak dosyaları grup izniyle okur.
  docker run --rm --user 0:0 --mount "type=bind,src=$stage/broker,dst=/work" \
    --entrypoint sh "$MOSQUITTO_IMAGE" -eu -c '
      chown -R "$1:$2" /work
      chmod 750 /work
      chmod 640 /work/*
    ' sh "$HOST_UID" "$broker_gid" >/dev/null || die "broker dosya izinleri ayarlanamadı"
  chmod 700 "$stage/pki" "$stage/secrets"
  chmod 600 "$stage/pki/ca.key" "$stage/secrets/"*.pw
  mv "$stage/pki" "$stage/broker" "$stage/secrets" runtime/
  echo "MQTT CA, broker sertifikası ve üç ayrı kullanıcı ilk kez üretildi."
fi

mkdir -p runtime/trust
chmod 755 runtime/trust
[[ ! -L runtime/trust/mqtt-ca.crt ]] || die "istemci CA sertifikası sembolik bağ olamaz"
if [[ ! -e runtime/trust/mqtt-ca.crt ]]; then
  # Yarım kalmış yalnız CA dışa aktarımı, kimlikler döndürülmeden onarılabilir.
  cp runtime/pki/ca.crt runtime/trust/.mqtt-ca.crt.tmp
  chmod 644 runtime/trust/.mqtt-ca.crt.tmp
  mv runtime/trust/.mqtt-ca.crt.tmp runtime/trust/mqtt-ca.crt
fi
verify_material
expected_acl=$(render_acl)
actual_acl=$(cat runtime/broker/acl)
if [[ $actual_acl != "$expected_acl" ]]; then
  acl_tmp=$(mktemp "$ROOT/runtime/broker/.acl.XXXXXX")
  render_acl > "$acl_tmp"
  docker run --rm --user 0:0 --mount "type=bind,src=$ROOT/runtime/broker,dst=/work" \
    --entrypoint sh "$MOSQUITTO_IMAGE" -eu -c '
      chown "$1:$2" "/work/$3"
      chmod 640 "/work/$3"
    ' sh "$HOST_UID" "$broker_gid" "${acl_tmp##*/}" >/dev/null || {
      rm -f -- "$acl_tmp"
      die "yeni ACL dosyasının broker izinleri ayarlanamadı"
    }
  mv -f "$acl_tmp" runtime/broker/acl || {
    rm -f -- "$acl_tmp"
    die "yeni ACL dosyası yerleştirilemedi"
  }
  echo "MQTT ACL şablondan yenilendi; çalışan broker için ./scripts/up.sh çağırın."
fi
openssl x509 -in runtime/broker/broker.crt -noout -subject -enddate -fingerprint -sha256
echo "MQTT kurulum doğrulandı; mevcut parolalar ve anahtarlar korundu."
