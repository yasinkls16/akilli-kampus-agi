# Görev paylaşımı ve devir

| Kişi | Sorumluluk | Çıktı/devir |
|---|---|---|
| 1 | Görev 1–2: kurulum, üç ağ ve yalıtım | `compose.yaml`, ağ betikleri, mimari; tam sistemde yalıtım yeniden doğrulandı. |
| 2 | Görev 3–4: web, HTTPS/TLS, Docker DNS, PCAP | Caddy, web ve DNS testleri; HTTPS geçti. Docker Desktop'ta olumsuz DNS sorgusu zaman aşımı gözlemi raporda ayrıldı. |
| 3 | Görev 5 ve 9: MQTT/TLS/ACL, iki sera sensörü, collector, hipotez hazırlığı | `src/iot`, Mosquitto ayarı, setup, `04_mqtt.sh`, Bölüm 5 taslağı ve [kanıt manifesti](evidence/tests/mqtt-phase5/manifest.json). İki canlı güvenlik koşusu geçti. Hipotez sonuçları henüz ölçülmedi. |
| 4 | Görev 6–7: `tc netem`, 18 MQTT koşusu ve analiz | [Sensör CLI](docs/mqtt-sensors.md) ve [CSV kanıt örneği](results/raw/mqtt_phase5_baseline.csv) devredildi. Resmî 120 mesaj/koşu ve 15 s alım penceresi uygulanmalı. |
| 5 | Görev 8 ve 10: failover, paket ve final kabul | Kesinti deneyinde Caddy zaman iddiası ölçülmeli; PDF/zip/video final kontrolü ayrı yapılmalı. |

Bu belge kişisel katkı imzası yerine modül sorumluluğunu gösterir. İsimler ve gerçek çalışma saatleri ekip üyelerince final teslimden önce eklenmelidir. Yerel tutulması istenen dört çalışma belgesi Git'e yüklenmez.
