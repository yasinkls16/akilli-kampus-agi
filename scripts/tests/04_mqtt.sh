#!/usr/bin/env bash
# MQTT 5/TLS and ACL acceptance. Requires a working Linux Docker installation.
source "$(dirname "$0")/../lib.sh"
require_env
start_log 04_mqtt

for service in broker collector sensor1 sensor2; do
  [[ -n $(docker compose ps -q --status running "$service") ]] || die "$service çalışmıyor"
done
docker compose exec -T collector test -f /tmp/collector.subscribed || die "collector iki SUBACK alıp hazır olmadı"
run_id="mqtt-test-$(date -u +%Y%m%dT%H%M%S)-$$"

probe() {
  local service=$1 expected=$2
  shift 2
  timeout 20 docker compose exec -T "$service" python mqtt_probe.py --expect "$expected" --timeout 5 "$@"
}

payload() {
  printf '{"schema_version":1,"exp_id":"%s","repeat":0,"profile":"live","qos":1,"sensor_id":"%s","seq":1,"sent_at":%s,"value":21.5}' "$1" "$2" "$(date -u +%s)"
}

count_exact() {
  local exp=$1 sensor=$2 expected=$3
  timeout 10 docker compose exec -T collector python mqtt_probe.py \
    --csv-count /data/mqtt_messages.csv "$exp" "$sensor" 1 --count-expect "$expected"
}

wait_count() {
  local exp=$1 sensor=$2 expected=$3
  for _ in {1..10}; do
    if count_exact "$exp" "$sensor" "$expected" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  return 1
}

check() {
  local label=$1
  shift
  if "$@"; then pass "$label"; else fail "$label"; fi
}

allowed() {
  local service=$1 sensor=$2 exp=$3
  probe "$service" puback-ok --topic "campus/$GROUP_ID/$sensor/temperature" --payload "$(payload "$exp" "$sensor")" &&
    wait_count "$exp" "$sensor" 1
}

log "M01: iki izinli TLS yayını ve collector teslimi"
check M01_sensor1 allowed sensor1 sensor1 "$run_id-m01-s1"
check M01_sensor2 allowed sensor2 sensor2 "$run_id-m01-s2"

log "M02: en az 65 saniyelik iki sensör temel akışı"
pids=()
for sensor in sensor1 sensor2; do
  seed=101; [[ $sensor != sensor2 ]] || seed=202
  timeout 100 docker compose exec -T "$sensor" python sensor.py --run \
    --exp-id "$run_id-m02" --repeat 1 --profile P0 --qos 1 \
    --count 70 --interval 1 --seed "$seed" > "evidence/tests/${run_id}_${sensor}.jsonl" 2>&1 &
  pids+=("$!")
done
for i in 0 1; do
  if wait "${pids[$i]}"; then pass "M02_sender_$i"; else fail "M02_sender_$i"; fi
done
for sensor in sensor1 sensor2; do
  found=0
  for _ in {1..15}; do
    if timeout 15 docker compose exec -T collector python mqtt_probe.py \
      --csv-range /data/mqtt_messages.csv "$run_id-m02" "$sensor" --count-expect 70 >/dev/null 2>&1; then
      found=1; break
    fi
    sleep 1
  done
  if [[ $found -eq 1 ]]; then pass "M02_csv_$sensor"; else fail "M02_csv_$sensor"; fi
done

log "M03-M08: kimlik ve TLS hata sınıfları"
check M03_wrong_password probe sensor1 auth-reject --password-override definitely-wrong-mqtt-password
check M06_anonymous probe sensor1 auth-reject --anonymous
check M07_wrong_CA probe sensor1 tls-chain --ca /etc/ssl/certs/ca-certificates.crt
check M08_wrong_hostname probe sensor1 tls-hostname --host "$IP_BROKER_DEV"

log "M04/M05/M10/M12: broker PUBACK ret kodu ve teslim yokluğu"
negative_publish() {
  local service=$1 target=$2 exp=$3
  allowed sensor1 sensor1 "$exp-before" || return 1
  probe "$service" puback-denied --topic "campus/$GROUP_ID/$target/temperature" --payload "$(payload "$exp" "$target")" || return 1
  allowed sensor1 sensor1 "$exp-after" || return 1
  sleep 2
  count_exact "$exp" "$target" 0 >/dev/null
}
check M04_sensor1_cross_write negative_publish sensor1 sensor2 "$run_id-m04"
check M05_collector_write negative_publish collector sensor1 "$run_id-m05"
check M10_sensor2_cross_write negative_publish sensor2 sensor1 "$run_id-m10"
check M12_other_group probe sensor1 puback-denied --topic campus/g99/sensor1/temperature --payload "$(payload "$run_id-m12" sensor1)"

log "M11: yetkisiz abonelikte mesaj teslim edilmez"
read_denied() {
  local marker="/tmp/${run_id}-m11.ready" read_pid ready=0
  probe sensor1 no-delivery --subscribe --topic "campus/$GROUP_ID/sensor2/temperature" \
    --ready-file "$marker" --timeout 12 > "evidence/tests/${run_id}_m11.json" 2>&1 &
  read_pid=$!
  for _ in {1..30}; do
    if docker compose exec -T sensor1 test -f "$marker" >/dev/null 2>&1; then ready=1; break; fi
    sleep 0.1
  done
  if [[ $ready -ne 1 ]]; then wait "$read_pid" || true; return 1; fi
  allowed sensor2 sensor2 "$run_id-m11-control" || { wait "$read_pid" || true; return 1; }
  wait "$read_pid"
}
check M11_no_read read_denied

log "M09: 1883 kapalı, 8883 açık"
check M09_port_1883_closed timeout 10 docker compose exec -T sensor1 python -c \
  'import socket,sys; s=socket.socket(); s.settimeout(3); sys.exit(1 if s.connect_ex(("broker",1883))==0 else 0)'
check M09_port_8883_open timeout 10 docker compose exec -T sensor1 python -c \
  'import socket,sys; s=socket.socket(); s.settimeout(3); sys.exit(0 if s.connect_ex(("broker",8883))==0 else 1)'

log "M14: bozuk JSON reddi, sonraki izinli mesajın teslimi"
rejections_before=$(docker compose logs collector | grep -c 'Rejected MQTT payload' || true)
check M14_malformed_publish probe sensor1 puback-ok --topic "campus/$GROUP_ID/sensor1/temperature" --payload '{bad-json'
check M14_valid_after allowed sensor1 sensor1 "$run_id-m14-after"
rejection_logged() {
  local observed
  for _ in {1..10}; do
    observed=$(docker compose logs collector | grep -c 'Rejected MQTT payload' || true)
    [[ $observed -le $rejections_before ]] || return 0
    sleep 1
  done
  return 1
}
check M14_rejection_logged rejection_logged

log "M13: broker yeniden başlar, collector yeniden abone olur"
reconnect_check() {
  local before observed ready=0
  before=$(docker compose logs collector | grep -c 'MQTT disconnected' || true)
  docker compose restart broker || return 1
  for _ in {1..30}; do
    if docker compose exec -T collector test -f /tmp/collector.subscribed >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  [[ $ready -eq 1 ]] || return 1
  observed=$(docker compose logs collector | grep -c 'MQTT disconnected' || true)
  [[ $observed -gt $before ]] || return 1
  allowed sensor1 sensor1 "$run_id-m13-after"
}
check M13_reconnect reconnect_check

log "M15: ağ yalıtım regresyonu"
check M15_isolation bash scripts/tests/03_isolation.sh

summary
