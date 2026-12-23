#!/usr/bin/env bash
source "$(dirname "$0")/../lib.sh"
require_env
start_log 05_captures
mkdir -p evidence/pcap
pcap="portal_$(date +%Y%m%dT%H%M%S).pcap"

# any hem DNS loopback trafiğini hem de users arayüzünü içerir.
dxr client1 sh -eu -s -- "$IP_PROXY_USERS" > "evidence/pcap/$pcap" <<'CAPTURE'
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tcpdump -Z root -i any -U -s 0 -w "$tmp/web.pcap"   "(udp and host 127.0.0.11) or (tcp port 443 and host $1)" 2>"$tmp/log" &
pid=$!
trap 'kill -INT "$pid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
for i in $(seq 1 50); do
  grep -q 'listening on' "$tmp/log" && break
  sleep 0.1
done
grep -q 'listening on' "$tmp/log" || { cat "$tmp/log" >&2; exit 1; }
dig @127.0.0.11 +short "$PORTAL_HOST." A >&2
curl -fsS --max-time 5 --cacert /trust/caddy-root.crt "https://$PORTAL_HOST/ping" -o /dev/null
sleep 2
kill -INT "$pid"
wait "$pid"
trap 'rm -rf "$tmp"' EXIT
cat "$tmp/web.pcap"
CAPTURE

info "evidence/pcap/$pcap"
read_packets() {
  dx client1 tshark -n -r "/evidence/pcap/$pcap" "$@"
}
# Docker DNAT sonrasında sorgunun hedef portu 53 olmayabilir.
ports=$(read_packets -Y 'ip.dst == 127.0.0.11 && udp' -T fields -e udp.dstport | sort -u)
decode=()
for port in $ports; do
  [[ $port == 53 ]] || decode+=(-d "udp.port==$port,dns")
done
check_packets() {
  local frames
  frames=$(read_packets "${decode[@]}" -Y "$2" -T fields -e frame.number)
  if [[ -n $frames ]]; then pass "$1 — paket no: ${frames//$'\n'/, }"
  else fail "$1 bulunamadı"; fi
}
check_packets "DNS sorgusu" "dns.flags.response == 0 && dns.qry.name == \"$PORTAL\""
check_packets "DNS yanıtı" "dns.qry.name == \"$PORTAL\" && dns.a == $IP_PROXY_USERS"
check_packets "TCP SYN" "ip.dst == $IP_PROXY_USERS && tcp.flags.syn == 1 && tcp.flags.ack == 0"
check_packets "TLS ClientHello ve SNI" "tls.handshake.type == 1 && tls.handshake.extensions_server_name == \"$PORTAL\""
check_packets "TLS ServerHello" "tls.handshake.type == 2"
check_packets "Şifreli TLS kayıtları" "tls.app_data"
summary
