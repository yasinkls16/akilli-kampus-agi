# MQTT collector (Faz 4A)

`src/iot/collector.py`, MQTT 5 ile `broker:8883` adresine bağlanır. `paho-mqtt==2.1.0` sabitlenmiştir. `/trust/mqtt-ca.crt` ile sunucu zinciri ve `broker` adı doğrulanır; `tls_insecure_set(False)` kullanılır. Parola yalnız Compose secret dosyasından okunur. Clean Start açık, Session Expiry Interval sıfırdır. Her yeniden bağlantıda iki sensöre yeniden abonelik yapılır.

Collector, `campus/<GROUP_ID>/sensor1/temperature` ve `sensor2/temperature` için aynı SUBSCRIBE paketinde QoS 1 ister. `/tmp/collector.subscribed` yalnız iki olumlu ve QoS 1 SUBACK sonucundan sonra oluşturulur; kopma, yazma hatası ve kapanışta kaldırılır. Compose sağlık kontrolü bu işareti okur.

Geçerli şema ve konu eşleşmesi `docs/mqtt-veri-sozlesmesi.md` içinde tanımlıdır. JSON bozuksa, sayı sonlu değilse veya konu ile sensör kimliği uyuşmuyorsa mesaj CSV'ye yazılmaz ve hata loglanır. Geçerli her teslim `results/raw/mqtt_messages.csv` dosyasına eklenir; başlık yalnız bir kez yazılır. Aynı `(exp_id,sensor_id,seq)` tekrar gelirse satır korunur ve `duplicate=true` olur. `dup_flag`, MQTT teslim bayrağını ayrı gösterir. Süreç yeniden başladığında bellek içi duplicate kümesi sıfırlanır; tüm dosya için kesin duplicate hesabı analiz aşamasındadır.

Yerel birim denetimi:

```bash
python3 -m unittest src/iot/test_collector.py -v
```

Linux VM'de canlı kabul: `setup.sh` sonrası broker ve collector'ı başlatın; iki SUBACK'ten sonra `docker compose ps collector` sağlıklı görünmeli. TLS/ACL ve kontrollü yayın uçtan uca kanıtı sensör/probe dosyaları eklendiğinde alınacaktır. Bu fazdaki Windows çalışma ortamında Docker motoru bulunmadığından canlı konteyner testi yapılmamıştır.
