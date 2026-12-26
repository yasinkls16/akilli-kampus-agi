# Bulunan hatalar ve düzeltmeler

| Bulgu | Önceki davranış ve kanıt | Düzeltme ve doğrulama |
|---|---|---|
| Başlatma sırası ve broker dosyaları | Eski `up.sh`, broker'ın kullandığı `runtime/broker` yerine farklı dosyaları hashliyordu; tüm servislerin sağlık beklemesi broker restart'ından önceydi. | `e2a292b`: gerçek ACL/parola/TLS/config hash'i izlenir, restart collector beklemesinden önce gelir. Mock regresyon ve canlı `up.sh` geçti. |
| Caddy CA aktarımı | Başarısız kopya, eski sertifika dosyası varsa başarılı sanılabiliyordu. | `e2a292b`: yeni sertifika geçici dosyada doğrulanıp atomik aktarılır; başarısız kopya mock testinde reddedildi. |
| Ağ yardımcıları | Boş inspect satırı erken çıkışa, yanlış negatif ağ testi altyapı hatasını PASS saymaya yol açabiliyordu. | `1d89f88`: regresyon testleri; tam sistemde `03_isolation.sh` 33 PASS / 0 FAIL. |
| IoT imajı araçları | İlk canlı MQTT matrisi 21 PASS / 1 FAIL: M15 ön koşulu sensörde `curl`/`nc` bulamadı. | `c89b6c2`: IoT imajına `curl`, `netcat-openbsd`, `iproute2` eklendi; iki sonraki tam matris 22 PASS / 0 FAIL. |
| M14 log araması | Bir canlı koşuda bozuk JSON gerçekten reddedildiği hâlde `--since` zaman filtresi nedeniyle M14 aralıklı FAIL verdi. | `c89b6c2`: collector ret logunun koşu öncesi/sonrası sayısı karşılaştırılır; iki ardışık başarılı koşuda geçti. |
| DNS negatif sorgusu | Eski `02_dns.sh`, `dig` kodu 9 ile ilk zaman aşımında `set -e` yüzünden özet vermeden çıkıyordu. | `0a04b65` hatayı açık FAIL yaptı. Faz 6'da olumlu resolver kontrolleri, Docker ağ üyeliği ve users içi sistem çözümlemesi birlikte denetlendi; test 6 PASS / 0 FAIL verdi. Docker'ın zaman aşımı NXDOMAIN diye yorumlanmaz. |
| Ağ kanıtı biçimi | İlk canlı `netinfo.sh` kanıtında backend gateway `invalid IP` göründü; Caddy'nin BusyBox `ip -br` çağrısı başarı koduyla yardım metni yazdı. | Faz 6 düzeltmesi `ip addr show` kullanır, internal gateway değerini açık etiketler; dokuz servisin IP/rota dosyaları yeniden üretildi. |

Kanıtlar ve hash'ler [manifestte](../evidence/tests/mqtt-phase5/manifest.json). Failover için belgede yer alan 500 ms davranışı ölçülmüş garanti değildir; üç tekrarlı kesinti deneyi 5. kişinin görevidir. Hipotezleri karara bağlayacak P0/P1/P2 × QoS deneyleri 4. kişinin görevidir. Bu iki görev için sonuç uydurulmamıştır.
