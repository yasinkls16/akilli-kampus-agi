# Rapor Bölüm 5 taslağı — MQTT ve IoT güvenliği

## Amaç ve kurulum

Kampüs serası senaryosunda `sensor1` (pasif havalandırmalı Sera A) ve `sensor2` (termostatlı Sera B) saniyelik sıcaklık JSON'larını MQTT 5.0 ile yayımlar. Mosquitto broker yalnız TCP 8883 üzerinde TLS dinler; ana makineye broker portu yayınlanmaz. Sensörler `devices`, collector `backend` ağındadır. Broker iki ağa bağlıdır, `ip_forward=0` olduğu için yönlendirici değildir. İstemciler `broker` adına bağlanır; sunucu sertifikasının zincirini yerel MQTT CA'sı ve DNS SAN'ını doğrular. Sunucu sertifikası `broker` ile `broker.g02.test` adlarını kapsar. Caddy'nin HTTPS CA'sı MQTT CA'sından ayrıdır.

`setup.sh`, normal Linux kullanıcısıyla çalıştırıldığında CA, broker sertifikası ve üç ayrı rastgele parola üretir. CA özel anahtarı ve açık parolalar Git dışında `runtime/` altında kalır. Broker, `password_file` ve `acl_file` ile yalnız doğrulanmış kullanıcıları kabul eder. `sensor1` yalnız kendi sıcaklık konusuna, `sensor2` yalnız kendi konusuna yazabilir. Collector iki konuyu okuyabilir; yazma yetkisi yoktur. Anonim erişim kapalıdır. TLS yalnızca aktarımı korur; konu yetkisini ACL sağlar.

## Veri ve sağlık davranışı

JSON'daki zorunlu alanlar `sensor_id`, `seq`, `sent_at`, `value`'dur. Uygulama ayrıca şema, deney kimliği, tekrar, ağ profili ve QoS alanlarını kaydeder. Collector bozuk JSON'u, sonlu olmayan sayıyı ve konu ile sensör kimliği uyuşmazlığını CSV'ye almaz. Geçerli teslimleri `results/raw/mqtt_messages.csv` dosyasına ekler; aynı `(exp_id,sensor_id,seq)` tekrar gelirse ham satırı korur ve `duplicate=true` işaretler. Collector yalnız iki konu için olumlu QoS 1 SUBACK aldıktan sonra sağlıklı olur. Broker kopuşunda sağlık işaretini kaldırır; yeniden bağlanıp abone olur.

Sera A için 21 °C merkezli, 4 °C genlikli sinüs ve normal dağılımlı ölçüm gürültüsü; Sera B için 21,5/23,0 °C histerezisli ısıtıcı ve farklı gürültü kullanılır. Aynı sensör ve tohum aynı `value` dizisini üretir; gerçek `sent_at` zamanları yeniden üretilemez. `SENSOR_PERIOD_S=600` model döngüsüdür, yayın aralığı değildir. Deney üretimi monotonic saate bağlı 1 Hz takvim kullanır ve QoS 1 PUBACK beklemesi sonraki örneği geciktirmez. PUBACK, broker kabulüdür; collector'a teslim edildiği CSV ile ayrıca doğrulanır.

## Canlı kabul ve yorum

26 Aralık 2026'da Ubuntu 24.04 WSL dosya sistemindeki yalıtılmış Docker kopyasında `up.sh` tüm servisleri sağlıklı başlattı. Docker Engine 29.8.2, Compose 5.5.1, Mosquitto 2.0.20 ve Paho MQTT 2.1.0 kullanıldı. İki ardışık `04_mqtt.sh` koşusu **22 PASS / 0 FAIL** verdi. Her koşuda iki sensör 70'er mesaj yayımladı; tam `seq=1..70` dizisi ayrı deney kimliğiyle collector CSV'sinde doğrulandı. Bu, resmî 120 mesajlık 18 ağ bozulması koşusu değildir.

Yanlış parola ve anonim bağlantı MQTT CONNACK 135 ile reddedildi. Diğer sensör konusuna, collector ile yazmaya ve farklı grup konusuna yapılan QoS 1 yayınlar PUBACK 135 (`0x87`) ile reddedildi; izinli kontrol mesajları önce ve sonra collector'a ulaştı, yasak işaret ulaşmadı. Yanlış CA zincir doğrulamasında, broker IP'siyle bağlanma ise ad doğrulamasında durdu. 1883 kapalı, 8883 açıktı. Broker yeniden başlatıldığında collector tekrar abone oldu ve yeni kontrol mesajını aldı. Bozuk JSON loglandı, sonraki geçerli mesaj kaydedildi. M15 ağ yalıtımı her koşuda **33 PASS / 0 FAIL**, HTTPS/TLS regresyonu **14 PASS / 0 FAIL** verdi. [Seçilmiş testler](../evidence/tests/mqtt-phase5/manifest.json) ve [140 satırlık temel CSV](../results/raw/mqtt_phase5_baseline.csv) kanıttır.

DNS regresyonu, Docker Desktop'ın ağ dışı tek etiketli `app1.`/`app2.` sorgularını zaman aşımına uğratması nedeniyle ayrıca incelendi. Pozitif portal/proxy kayıtları çözüldü, backend içindeki app adları çözüldü, users ağında app üyeliği ve sistem çözümlemesi yoktu; güçlendirilmiş test **6 PASS / 0 FAIL** verdi. Zaman aşımı NXDOMAIN olarak sunulmaz. Bu sonuç MQTT güvenlik matrisinden ayrıdır.

## Rapor, video ve savunma için devir

Rapora mimari/ACL tablosunu, MQTT 5/TLS ayarlarını, sensör denklemlerini, iki başarılı matris özeti ile bir hata düzeltme örneğini koyun. Video akışında önce `docker compose ps`, sonra doğru TLS yayını ve collector CSV satırı, ardından yanlış parola ve yasak PUBACK 135, son olarak broker restart sonrası tekrar teslim gösterilebilir. Gerçek parola veya özel anahtar ekranda gösterilmemelidir. Savunmada “TLS kimliği ve kanalı doğrular; ACL kullanıcıya konu sınırı koyar; PUBACK collector teslimi değildir; ağ yalıtımı ayrı testtir” ayrımı korunmalıdır.

4. kişiye devir: `docs/mqtt-sensors.md` CLI'si ve CSV/sender alanları kullanılmalıdır. Kısa P0/QoS 0 ve P0/QoS 1 şema örneklerinde iki sensörün her biri 3/3 mesaj teslim etti; aynı tohumlar aynı sıcaklık değerlerini üretti. Bunlar şema denemesidir; 120 mesaj, 15 saniye son alım penceresi, P0/P1/P2 × QoS 0/1 × üç tekrar ve analiz hâlâ Görev 7 kapsamındadır. Yerel tutulması istenen dört çalışma belgesi Git'e eklenmez; hipotez sonuçları gerçek 18 koşu olmadan yazılmaz.
