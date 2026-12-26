# MQTT güvenlik kabul matrisi (Faz 5 test altyapısı)

Linux VM'de Docker motoru ve tüm servisler çalışırken:

```bash
./scripts/up.sh
./scripts/tests/04_mqtt.sh
```

`04_mqtt.sh` her çağrıda yeni deney kimliği üretir ve mevcut CSV'yi silmez. M01 iki izinli yayının PUBACK'ini ve collector teslimini, M02 iki sensörün 70'er mesajlık yaklaşık 70 saniyelik akışını, M03/M06 kimlik reddini, M04/M05/M10/M12 yayın ACL reddini, M07/M08 TLS zinciri ve ad hatalarını, M09 portları, M11 okumada teslim yokluğunu, M14 bozuk JSON reddinden sonraki sağlam teslimi, M13 broker yeniden başlatma sonrası aboneliği, M15 ağ yalıtımını denetler. Negatif testler ağ zaman aşımını veya eksik sertifika dosyasını başarı saymaz. Tam CSV kimliği ve sıra numarası kullanılır.

Kanıt logları `evidence/tests/` altına yazılır. M02 gönderici JSONL kayıtları da burada tutulur. Canlı kabul, Ubuntu 24.04 WSL dosya sistemindeki yalıtılmış `/tmp` kopyasında Docker Engine 29.8.2 ile 26 Aralık 2026 tarihinde yürütüldü. İlk koşu 21 PASS / 1 FAIL verdi: M15 ön koşulu, sensör imajında `curl` ve `nc` bulunmadığı için durdu. IoT Dockerfile'a `curl`, `netcat-openbsd` ve deneylerin `tc` aracı için `iproute2` eklendi. Sonraki koşuda M14 log araması zaman filtresi yüzünden aralıklı hata verdi; log sayısının koşu öncesi ve sonrası karşılaştırılmasıyla düzeltildi. Son iki ardışık tam koşu (`04_mqtt_20261226T125948.log`, `04_mqtt_20261226T130206.log`) **22 PASS / 0 FAIL** verdi; her birinin M15 alt testi **33 PASS / 0 FAIL**. M02'de her sensörün 70 mesajı, ayrı deney kimliğiyle collector CSV'sinde doğrulandı. Bu kayıtlar yalıtılmış test kopyasındadır; teslim kanıtları Faz 6'da seçilip sır denetiminden sonra depoya alınacaktır.

Tam sistemde `01_http_tls.sh` **14 PASS / 0 FAIL** verdi. `02_dns.sh` ise **4 PASS / 2 FAIL** verdi: Docker'ın `127.0.0.11` çözümleyicisi users ağından `app1.` ve `app2.` sorgularına üç saniyede yanıt vermedi (`dig` kodu 9). Önceki betik `set -e` yüzünden ilkinde sessizce duruyordu; artık iki sorguyu da açık FAIL olarak raporluyor. Bu iki DNS maddesi, yanıt alınana veya test ölçütü ekipçe yeniden değerlendirilene kadar tamamlanmış sayılmamalıdır. Ağ yalıtımı ayrıca M15'te 33 PASS ile doğrulanmıştır.
