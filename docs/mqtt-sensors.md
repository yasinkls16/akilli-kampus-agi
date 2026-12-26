# MQTT sera sensörleri (Faz 4B)

`sensor1`, pasif havalandırmalı Sera A'nın 21 °C merkezli, 4 °C genlikli sentetik günlük eğrisini üretir. `sensor2`, Sera B'nin 21,5/23,0 °C histerezisli ısıtıcı modelini kullanır. Gürültü dağılımı ve durum denklemleri yerel `docs/sensor-senaryosu.md` tasarımıyla uyumludur. Bunlar gerçek ölçüm değildir. Model periyodu `SENSOR_PERIOD_S=600`, yayın aralığı ise varsayılan 1 saniyedir.

`SENSOR_AUTOSTART=1` canlı yayını açar: `exp_id=live`, `repeat=0`, `profile=live`. `SENSOR_AUTOSTART=0` konteyneri boşta tutar. Deney için iki sensörü aynı deney kimliğiyle ayrı süreçlerde çalıştırın:

```bash
docker compose exec -T sensor1 python sensor.py --run --exp-id g02-mqtt-P0-q1-r1-UNIQUE --repeat 1 --profile P0 --qos 1 --count 120 --interval 1 --seed 101
docker compose exec -T sensor2 python sensor.py --run --exp-id g02-mqtt-P0-q1-r1-UNIQUE --repeat 1 --profile P0 --qos 1 --count 120 --interval 1 --seed 202
```

Deney yürütücüsü iki komutu eşzamanlı başlatmalıdır. Üretim takvimi `time.monotonic()` ile kurulur; PUBACK beklemesi yeni örnek üretimini geciktirmez. Her üretilen mesaj için stdout'a tek nihai JSONL kaydı yazılır. QoS 0 için `ack_at`/`ack_reason` boştur. QoS 1'de `acknowledged`, broker PUBACK sonucunu gösterir; collector CSV'ye yazıldığının kanıtı değildir. Gönderilemeyen veya zaman aşımına uğrayan kayıtlar `failed` olur ve sonlu koşu sıfır dışı kodla biter. Gönderim bitince en çok 15 saniye ACK beklenir; collector'ın ayrıca 15 saniyelik alım penceresini deney yürütücüsü sağlamalıdır.

Yerel doğrulama: `python3 -m unittest src/iot/test_sensor.py src/iot/test_collector.py -v`. Faz 5'te tam `up.sh`, canlı TLS ve 70'er mesajlık temel akış Ubuntu 24.04 WSL/Docker kopyasında doğrulandı; seçilmiş kanıtlar `evidence/tests/mqtt-phase5/` altındadır.
