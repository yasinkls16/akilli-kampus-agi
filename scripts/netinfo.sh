#!/usr/bin/env bash
# Görev 2 kanıtı: ağ inceleme çıktıları, konteyner IP/rota tabloları, IP planı tablosu.
. "$(dirname "$0")/lib.sh"; require_env
OUT=evidence/network; mkdir -p "$OUT"

log "Ağlar (alt ağ, ağ geçidi, internal, üyeler)"
for n in "${NETWORKS[@]}"; do
  docker network inspect "$n" > "$OUT/inspect_$n.json"
  docker network inspect "$n" --format \
    '{{.Name}}: internal={{.Internal}} {{range .IPAM.Config}}subnet={{.Subnet}} gateway={{.Gateway}}{{end}}{{"\n"}}{{range .Containers}}   - {{.Name}} {{.IPv4Address}}{{"\n"}}{{end}}'
done | tee "$OUT/networks_summary.txt"

log "Projeye ait ağlar (ortak 'default' ağ olmamalı)"
docker network ls --filter label=com.docker.compose.project=smartcampus | tee "$OUT/project_networks.txt"

log "IP planı (docker inspect)"
{
  echo "| Servis | Ağ | IPv4 | Ağ geçidi |"
  echo "|---|---|---|---|"
  for s in "${SERVICES[@]}"; do
    container=$(docker compose ps -q "$s")
    [[ -n $container ]] || die "$s konteyneri bulunamadı"
    rows=$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}} {{$v.Gateway}}{{"\n"}}{{end}}' \
      "$container") || die "$s ağ adresleri okunamadı"
    [[ -n $rows ]] || die "$s için ağ adresi bulunamadı"
    while read -r net ip gw; do
      [[ -n $net ]] || continue
      [[ -n $ip ]] || die "$s için $net IPv4 adresi boş"
      [[ $gw != 'invalid IP' ]] || gw='— (internal; Docker gateway yok)'
      printf '| %s | %s | %s | %s |\n' "$s" "$net" "$ip" "${gw:-— (internal)}"
    done <<< "$rows"
  done
} | tee "$OUT/ip_plan.md"

log "Konteyner içi ip addr / ip route"
for s in "${SERVICES[@]}"; do
  { echo "### $s — ip addr show"; dx "$s" ip addr show; echo; echo "### $s — ip route"; dx "$s" ip route; } \
    > "$OUT/ip_$s.txt" 2>&1 || die "$s için ip addr/route okunamadı ($OUT/ip_$s.txt)"
  info "$OUT/ip_$s.txt"
done
echo; cat "$OUT/ip_client1.txt" "$OUT/ip_proxy.txt"

log "proxy ve broker IP yönlendiricisi değil"
for s in proxy broker; do
  v=$(dx "$s" cat /proc/sys/net/ipv4/ip_forward) || die "$s ip_forward okunamadı"
  echo "$s net.ipv4.ip_forward=$v"
done | tee "$OUT/ip_forward.txt"
