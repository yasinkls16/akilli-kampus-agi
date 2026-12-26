# Akıllı Kampüs Ağı — Mimari

Bu belge rapordaki **2. Topoloji, IP planı ve erişim matrisi** ile **3. Kurulum** bölümlerinin
kaynağıdır. Adresler `.env` içindeki öneklerden türetilir; gerçek değerler
`scripts/netinfo.sh` çıktısıyla (`evidence/network/ip_plan.md`) doğrulanır.

## 1. Topoloji

```mermaid
flowchart LR
    subgraph USERS["users · 10.77.10.0/24 · gw .1"]
        C1["client1 · .21<br/>NET_ADMIN (deney)"]
        C2["client2 · .22<br/>kontrol istemcisi"]
    end

    PROXY["proxy · Caddy<br/>users .10 / backend .10<br/>portal.gXX.test<br/>ip_forward=0"]

    subgraph BACKEND["backend · 10.77.30.0/24 · internal: true"]
        A1["app1 · .11 · :8080"]
        A2["app2 · .12 · :8080"]
        COL["collector · .30<br/>→ results/raw/*.csv"]
    end

    BROKER["broker · Mosquitto<br/>devices .10 / backend .20<br/>:8883 TLS · ip_forward=0"]

    subgraph DEVICES["devices · 10.77.20.0/24 · gw .1"]
        S1["sensor1 · .21<br/>Sera A · NET_ADMIN"]
        S2["sensor2 · .22<br/>Sera B · NET_ADMIN"]
    end

    C1 -- "HTTPS 443" --> PROXY
    C2 -- "HTTPS 443" --> PROXY
    PROXY -- "HTTP 8080 (şifresiz)" --> A1
    PROXY -- "HTTP 8080 (şifresiz)" --> A2
    S1 -- "MQTTS 8883 · pub" --> BROKER
    S2 -- "MQTTS 8883 · pub" --> BROKER
    COL -- "MQTTS 8883 · sub" --> BROKER

    C1 -. "✗ engelli" .-> A1
    S1 -. "✗ engelli" .-> A2
```

Çok ağlı iki bileşen (proxy, broker) uygulama katmanında hizmet verir; IP paketlerini
ağlar arasında **iletmez**. Her ağın ağ geçidi (`.1`) ana makinedeki Docker köprüsüdür;
`backend` ağı `internal: true` olduğundan konteynerlerine varsayılan rota verilmez.

## 2. IP planı

| Servis | Ağ | IPv4 | Açıklama |
|---|---|---|---|
| proxy | users | 10.77.10.10 | DNS takma adı `portal.gXX.test` |
| client1 | users | 10.77.10.21 | deney istemcisi (NET_ADMIN) |
| client2 | users | 10.77.10.22 | kontrol istemcisi |
| broker | devices | 10.77.20.10 | sensörlerin gördüğü adres |
| sensor1 | devices | 10.77.20.21 | Sera A (pasif) |
| sensor2 | devices | 10.77.20.22 | Sera B (termostatlı) |
| proxy | backend | 10.77.30.10 | app'lere giden taraf |
| app1 | backend | 10.77.30.11 | web örneği 1 |
| app2 | backend | 10.77.30.12 | web örneği 2 |
| broker | backend | 10.77.30.20 | collector'ın gördüğü adres |
| collector | backend | 10.77.30.30 | MQTT → CSV |

Statik adresler deney tekrarlanabilirliği ve negatif testlerde "doğru hedefi"
garantilemek için kullanılır. Docker IPAM adresleri konteyner oluşturulurken atar
(DHCP yoktur). Çakışma durumunda `.env` içindeki üç önek değiştirilir.

## 3. Erişim matrisi

| Kaynak → hedef | Kural | Uygulandığı katman | Doğrulama |
|---|---|---|---|
| client → proxy TCP 443 | izinli | ağ üyeliği (users) | `01_http_tls.sh`: geçerli CA ile 200 |
| client → app IP:8080 | engelli | ağ yalıtımı (app yalnız backend'de) | `03_isolation.sh`: hedef ayaktayken curl/nc başarısız |
| sensor → broker TCP 8883 + kimlik | izinli | TLS + parola dosyası | `04_mqtt.sh`: bağlanır, kendi konusu ulaşır |
| sensor1 → sensor2 konusu | yazma yok | Mosquitto `acl_file` | `04_mqtt.sh`: PUBACK 0x87, CSV'de yok |
| sensor → app IP:8080 | engelli | ağ yalıtımı | `03_isolation.sh` |
| collector → broker | yalnız okuma | Mosquitto `acl_file` | `04_mqtt.sh`: yayın denemesi 0x87 |
| ek: client → broker | engelli | ağ yalıtımı | `03_isolation.sh` |
| ek: client → app (proxy üzerinden statik rota) | engelli | proxy `ip_forward=0` | `03_isolation.sh` |

Ağ yalıtımı (L3) ve konu ACL'si (L7) ayrı test edilir: sensor1 ile sensor2 aynı ağda
ve aynı broker'a bağlı olduğu hâlde birbirlerinin konusuna yazamamasının nedeni ağ değil ACL'dir.
Ana makine yöneticisinin erişimi bu politikaların kapsamı dışındadır.

## 4. Tasarım kararları

**Ağ yalıtımı.** Üç ayrı kullanıcı tanımlı köprü ağı vardır; her servis yalnız listelenen ağlara
bağlanır, Compose'un `default` ağı hiç oluşmaz. Docker, köprü ağları arasındaki trafiği kendi
izolasyon kurallarıyla düşürür; `backend` ayrıca `internal` olduğundan dışarıya da çıkamaz.
Uygulamalar ve broker ana makineye port yayınlamaz. Tarayıcı gösterimi gerekirse
`compose.browser.yaml` yalnız proxy'yi `127.0.0.1` üzerinde açar.

**Yönlendirici olmama.** proxy ve broker'da `net.ipv4.ip_forward=0` açıkça ayarlanır. Test, client1'e
backend için proxy üzerinden rota eklense bile paketlerin iletilmediğini gösterir.

**Servis keşfi.** İstemciler Docker'ın gömülü DNS'ini (`127.0.0.11`) kullanır. Ad çözümlemesi ağ
kapsamlıdır: users ağındaki istemciler `portal.g02.test` ve `proxy` adlarını çözdü; `app1/app2`
users ağına bağlı değildir ve burada sistem çözümleyicisi bu adlara adres döndürmedi. Docker
Desktop'taki doğrudan olumsuz `dig` sorguları NXDOMAIN yerine zaman aşımına uğradı; bu sonuç
NXDOMAIN kanıtı olarak kullanılmaz. `broker` adı devices ağında `10.77.20.10`, backend ağında
`10.77.30.20` olarak canlı doğrulandı. Bu bir yetkili DNS sunucusu değildir (bölge, SOA, NS yok).

**TLS ve güven çapaları.** İki ayrı CA vardır:
Caddy'nin yerel CA'sı (`tls internal`) HTTPS için kullanılır; kök anahtarı `caddy_data` hacminde kalır,
istemcilere yalnız `root.crt` kopyalanır. MQTT için `setup.sh` ayrı bir CA üretir; anahtarı
`runtime/pki/` dışına çıkmaz ve hiçbir konteynere bağlanmaz. Broker sertifikasının SAN'ı
`broker` ve `broker.gXX.test`'tir; MQTT istemcileri sertifika zincirini ve sunucu adını doğrular
(IP ile bağlanma denemesi bu yüzden başarısız olur). Hiçbir yerde `curl -k` kullanılmaz.
Dış bağlantı TLS ile korunur; **proxy → app trafiği düz HTTP'dir ve şifrelenmez**.

**MQTT.** MQTT 5.0, yalnız 8883/TLS dinleyicisi, `allow_anonymous false`, kullanıcı başına parola
(`mosquitto_passwd`, Mosquitto 2.0'da PBKDF2-SHA512) ve `acl_file` ile kullanıcı bazlı konu kuralları.
Deney koşullarını sabitlemek için `persistence false`, `retain_available false`, oturum süresi 0.
Collector QoS 1 ile abone olur (her iki yayın QoS'u için abonelik ≥ yayın) ve sağlık kontrolü
SUBACK'e bağlıdır; sensörler collector abone olduktan sonra başlar.

**Yük dağıtımı ve hizmet devamı.** Caddy `round_robin`; aktif sağlık kontrolü `/health`,
1 s aralık, 500 ms zaman aşımı, 1 hatada sağlıksız, 2 başarıda sağlıklı. Yapılandırmada
yeniden deneme ve sağlık zaman bütçeleri vardır; gerçek kesinti sırasındaki istemci gecikmesi
Görev 8'in üç tekrarlı deneyinde ölçülmelidir. Pasif kontrol gerçek istek hatalarında örneği
5 s devre dışı bırakır. Bu mekanizma ikinci sunucuya yönlendirmedir, yüksek
erişilebilirlik kümesi değildir (proxy'nin kendisi tek noktadır).

```mermaid
sequenceDiagram
    participant C as client1
    participant P as proxy (Caddy)
    participant A1 as app1
    participant A2 as app2
    Note over P,A2: health_interval 1s · health_fails 1 · health_passes 2
    C->>P: GET /ping (her 1 s, timeout 1 s)
    P->>A1: round robin
    Note over A1: t=30 s docker compose stop app1
    P--xA1: dial hatası
    P->>A2: lb_try_duration içinde yeniden dene
    A2-->>C: 200 (X-Instance: app2)
    Note over P: aktif kontrol app1'i sağlıksız işaretler
    Note over A1: t=60 s docker compose start app1
    P->>A1: /health 200 ×2 → yeniden sağlıklı
    P->>A1: trafik tekrar iki örneğe dağılır
```

**Asgari yetki.** Varsayılan Docker yetki kümesi NET_ADMIN içermez. NET_ADMIN yalnız tc netem
uygulanacak deney bileşenlerine (client1, sensor1, sensor2) verilir; client2 karşılaştırma için
yetkisizdir. Sensör ve collector süreçleri root olmayan kullanıcıyla çalışır; `tc` yalnız
`docker compose exec -u 0` ile uygulanır. Uygulama süreçleri `nobody` kullanıcısıyla çalışır.

**Zaman.** Bütün konteynerler aynı Linux ana makinesinin saatini paylaşır; bu yüzden
`recv_at − sent_at` tek yön gecikme olarak yorumlanabilir.

**Sırlar.** `.env`, `runtime/` (parolalar, MQTT CA ve broker anahtarları) ve TLS oturum anahtar
günlükleri `.gitignore` ile teslim paketinin dışında tutulur; her ekip üyesi bunları
`scripts/up.sh` ile yerelde üretir. Parolalar konteynerlere Compose `secrets` ile dosya olarak verilir.

## 5. Kullanım senaryosu (Görev 9 — ekip tarafından özelleştirilmeli)

Kampüs serası sıcaklık izleme. sensor1 (Sera A) pasif havalandırmalı bir serayı temsil eder:
sıkıştırılmış bir gün döngüsünde (`SENSOR_PERIOD_S`, varsayılan 600 s) 15–27 °C arasında yumuşak
değişim ve σ=0,25 °C gürültü. sensor2 (Sera B) termostatlı ısıtıcısı olan bir seradır: 20–23 °C
histerezis, dış ortama ısı kaybı, %1 olasılıkla kapı açılması (1,5–3 °C ani düşüş) ve σ=0,5 °C gürültü.
Dağılım parametreleri `src/iot/sensor.py` içindedir; ekip bunları kendi gerekçesiyle değiştirmelidir.

## 6. Bilinen sınırlılıklar

Docker gömülü DNS'i `127.0.0.11:53` sorgularını konteyner içinde iptables ile rastgele bir porta
yönlendirir; bu yüzden PCAP'te sorgu paketleri 53 dışında bir port gösterebilir
(`05_captures.sh` bu portları otomatik olarak DNS diye çözer). `tc netem` yalnız seçilen arayüzün
çıkış yönüne uygulanır; ters yön ve TCP yeniden iletimi sonuçları etkiler. Docker ağ yalıtımı ana
makinenin iptables/nftables kurallarına dayanır; ana makinede bu kuralları değiştiren bir güvenlik
duvarı yapılandırması varsa `03_isolation.sh` yeniden çalıştırılmalıdır.
