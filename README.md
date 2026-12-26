# Akıllı Kampüs Ağı — Bilgisayar Ağları 2026-2027

Bu depo, Bilgisayar Ağları dersi (2026-2027) proje çalışması kapsamında tek bir Linux makinesi üzerinde kurulan **Akıllı Kampüs Ağı** laboratuvar ortamını barındırır.

- Mimari, ağ topolojisi, IP planı, erişim matrisi ve tasarım kararları: **[docs/architecture.md](docs/architecture.md)**
- MQTT broker ayarları ve yerel sertifika hazırlığı: **[docs/mqtt-broker.md](docs/mqtt-broker.md)**
- MQTT collector veri ve sağlık davranışı: **[docs/mqtt-collector.md](docs/mqtt-collector.md)**
- MQTT sera sensörleri ve deney komutu: **[docs/mqtt-sensors.md](docs/mqtt-sensors.md)**
- MQTT güvenlik kabul testleri: **[docs/mqtt-security-tests.md](docs/mqtt-security-tests.md)**
- MQTT rapor Bölüm 5 taslağı ve ekip devri: **[docs/mqtt.md](docs/mqtt.md)**, **[contributions.md](contributions.md)**

## Amaç

Kampüs web hizmeti (Caddy ters vekil + iki web uygulaması örneği) ve IoT sensör iletişimi (Mosquitto MQTT 5 + TLS) bileşenlerini birbirinden yalıtılmış **üç Docker ağı** (`users`, `devices`, `backend`) üzerinde çalıştırmak; ağ erişim kurallarını, protokol güvenliğini, ağ bozulma profilleri altındaki davranışı ve yedeklilik (failover) mekanizmasını kanıtlarla doğrulamaktır.

## Sistem Gereksinimleri

| Bileşen | Gereksinim |
|---|---|
| İşletim sistemi | Linux veya Linux sanal makinesi (Windows/macOS için Ubuntu Server 24.04 LTS VM önerilir) |
| Konteyner motoru | Docker Engine 24+ ve Docker Compose v2.20+ eklentisi (`docker compose`) |
| Temel araçlar | `bash`, `openssl`, `awk` |
| Önerilen kaynak | 4 vCPU, 6 GB RAM, 20 GB boş disk alanı |
| İnternet | Yalnız ilk imaj indirme ve derleme sırasında |

### Windows / macOS: Linux Sanal Makinesi Hazırlığı

1. VirtualBox veya VMware ile Ubuntu Server 24.04 LTS kurun (4 vCPU, 6 GB RAM, 25 GB disk).
2. Resmî depodan Docker Engine ve Compose eklentisini kurun, ardından kullanıcınızı `docker` grubuna ekleyin:

   ```bash
   sudo usermod -aG docker "$USER" && newgrp docker
   sudo apt install -y openssl
   ```

3. Depoyu paylaşılan klasör (`vboxsf`/`hgfs`) yerine doğrudan **VM'in kendi dosya sistemine** klonlayın (paylaşılan klasörlerde dosya sahipliği ve izinleri değiştirilemediği için sır dosyaları ve çalıştırma izinleri sorun çıkarır).
4. Windows üzerinden kopyalanan dosyalarda çalıştırma izni kaybolduysa bir kez verin:

   ```bash
   chmod +x scripts/*.sh scripts/tests/*.sh
   ```

## Hızlı Başlangıç (Görev 1 ve 2)

Broker, collector ve iki sensörün tam `./scripts/up.sh` akışı Ubuntu 24.04 WSL/Docker test kopyasında doğrulandı. Gerçek kurulumda Linux dosya sistemi ve çalışan Docker motoru kullanın. Web bileşenlerini ayrıca doğrulamak için aşağıdaki **Web hizmetini bağımsız çalıştırma** bölümü kullanılabilir.

```bash
./scripts/up.sh                  # ilk çalıştırmada .env oluşturur ve GROUP_ID ayarlamanızı ister
nano .env                        # GROUP_ID=g07 gibi kendi grup numaranızı yazın
./scripts/up.sh                  # yapılandırma kontrolü, derleme, başlatma ve Caddy kök CA aktarımı
./scripts/versions.sh            # Görev 1 kanıtı → evidence/versions.txt
./scripts/netinfo.sh             # Görev 2 ağ inceleme ve IP planı → evidence/network/
./scripts/tests/03_isolation.sh  # Görev 2 erişim yalıtımı ve ip_forward=0 testleri → evidence/tests/
```

`scripts/up.sh` önce zorunlu `setup.sh` ile yerel MQTT kimliklerini hazırlar (`.env` yoksa şablondan oluşturup `HOST_UID`/`HOST_GID` değerlerini doldurur), ardından `docker compose config --quiet` ile yapılandırmayı doğrular. Broker yapılandırması, ACL, parola veya TLS dosyaları değiştiyse çalışan broker'ı yeniden başlatır ve 8883/TCP dinleyicisini sınırlı süre bekler. Sonra tüm servislerin sağlık kontrollerini bekler. Caddy yerel kök CA sertifikasını doğrulayıp atomik olarak `runtime/trust/caddy-root.crt` yoluna aktarır; aktarım başarısızsa hata verir.

Temiz kurulum doğrulaması:

```bash
./scripts/clean.sh --all && ./scripts/up.sh
```

## Web hizmetini bağımsız çalıştırma (Görev 3–4)

IoT modülü eklenene kadar yalnızca web bileşenlerini başlatmak için depo kökünde aşağıdaki komutları kullanın. Mevcut `.env` korunur. Dosyada `GROUP_ID=g02` olduğunu kontrol edin.

```bash
test -f .env || sed 's/^GROUP_ID=gXX$/GROUP_ID=g02/' .env.example > .env
mkdir -p runtime/trust
docker compose build app1 client1
docker compose up -d --no-build --wait --wait-timeout 180 app1 app2 proxy client1 client2
docker compose cp proxy:/data/caddy/pki/authorities/local/root.crt runtime/trust/caddy-root.crt
chmod 644 runtime/trust/caddy-root.crt
./scripts/tests/01_http_tls.sh
./scripts/tests/02_dns.sh
./scripts/tests/05_captures.sh
```

`config/caddy/Caddyfile` HTTPS bağlantısını sonlandırır ve istekleri iki `src/app/` örneğine HTTP üzerinden iletir. `/`, `/ping` ve `/health` JSON döndürür. Yanıttaki `X-Instance` başlığı isteği işleyen örneği gösterir.

- **HTTPS** testi güvenilmeyen sertifikanın reddini, sertifika zincirini, alan adını, `/`, `/health` ve `/ping` için HTTP 200 yanıtlarını ve iki istemcide sırayla değişen örnekleri kontrol eder. Test sırasında portala başka istek göndermeyin.
- **DNS** testi portal ve proxy adreslerini denetler. Uygulama adlarının backend içinde çözüldüğünü kontrol eder. Users ağında olumsuz sorgu zaman aşımına uğrarsa, başarılı DNS kontrollerine ek olarak app ağ üyeliğinin yokluğu ve sistem çözümleyicisinde adres çıkmaması birlikte aranır. Zaman aşımı veya SERVFAIL, NXDOMAIN olarak yorumlanmaz.
- **Trafik** testi client1 üzerinde iki kısa kayıt üretir. `evidence/pcap/dns_*.pcap` Docker DNS sorgusunu ve yanıtını içerir. İkinci kayıtta istemcinin users arayüzündeki komşu önbelleği temizlenir. `portal_*.pcap` aynı ağdaki proxy için ARP isteğini ve yanıtını, TCP üçlü el sıkışmasını (SYN, SYN-ACK, ACK), TLS ClientHello ve ServerHello mesajlarını ve şifreli trafiği gösterir. TShark ile belirlenen paket numaraları ve test sonuçları `evidence/tests/` altında yer alır. Bu yakalama proxy ile uygulamalar arasındaki HTTP bağlantısını içermez.

## Komutlar (Görev 1–4)

| Komut | Görev | Ne yapar |
|---|---|---|
| `./scripts/up.sh [--browser]` | 1 | Ortam kontrolü, derleme ve başlatma (`--browser`: `proxy` yalnız `127.0.0.1:8443` üzerinde açılır) |
| `./scripts/down.sh` | 1 | Servisleri durdurur; Caddy CA hacmi, yerel sırlar ve sonuçlar korunur |
| `./scripts/clean.sh [--all]` | 1 | Konteyner, ağ ve hacimleri siler; `--all` ayrıca `runtime/` ve yerel imajları temizler (`evidence/` ve `results/` korunur) |
| `./scripts/pin-digests.sh` | 1 | `.env` içindeki imaj etiketlerini yerel `@sha256` digest değerleriyle sabitler |
| `./scripts/versions.sh` | 1 | Ana makine, Docker, Compose ve imaj sürüm bilgilerini `evidence/versions.txt` dosyasına kaydeder |
| `./scripts/netinfo.sh` | 2 | Docker ağ inceleme çıktıları, konteyner `ip addr`/`ip route` dökümleri, `ip_forward` kontrolü ve IP planı → `evidence/network/` |
| `./scripts/tests/03_isolation.sh` | 2 | Hedefler ayaktayken segmentler arası doğrudan erişim yasaklarını ve `proxy`/`broker` için `ip_forward=0` kuralını doğrular |
| `./scripts/tests/02_dns.sh` | 3 | İstemcinin DNS ayarlarını, A ve SOA yanıtlarını gösterir. Portal ve proxy adreslerini çalışan konteynerin IP adresiyle karşılaştırır |
| `./scripts/tests/05_captures.sh` | 3 | DNS ve ARP/TCP/TLS trafiğini iki PCAP dosyasına kaydeder ve paket numaralarını doğrular |
| `./scripts/tests/01_http_tls.sh` | 4 | Sertifika, HTTP durumu, JSON gövdesi ve iki uygulamanın sırayla yanıt verdiğini kontrol eder |

## Dosya Yapısı (Mevcut Dosyalar)

```text
compose.yaml                  servisler, üç izole ağ (users, devices, backend), hacimler ve sır tanımları
compose.browser.yaml          isteğe bağlı tarayıcı erişimi (yalnız proxy → 127.0.0.1:8443)
.env.example                  örnek ortam değişkenleri (.env depoya eklenmez)
.gitignore                    sırlar, anahtarlar ve yerel çıktılar için hariç tutma kuralları
.gitattributes                metin ve kabuk betikleri için LF satır sonu kuralları
README.md                     proje özeti, kurulum, komutlar ve sorun giderme
docs/architecture.md          ağ topolojisi, IP planı, erişim matrisi ve tasarım kararları
docs/mqtt-broker.md           MQTT 5/TLS, yerel PKI ve kullanıcı ACL tasarımı
config/mosquitto/             TLS broker ayarı ve grup bazlı ACL şablonu
scripts/setup.sh              yerel MQTT kimliklerini üretir ve doğrular
config/caddy/Caddyfile        HTTPS, yerel CA, yük dağıtımı ve sağlık kontrolleri
src/app/Dockerfile            app1 ve app2 için ortak Python imajı ve iproute2
src/app/server.py             /, /health ve /ping yanıtları ile X-Instance başlığı
src/client/Dockerfile         test istemcisi imajı (curl, dig, nc, tcpdump, tshark, iproute2, openssl)
scripts/lib.sh                ortak kabuk yardımcıları, ağ/IP değişkenleri ve test çıktı çerçevesi
scripts/up.sh                 yapılandırma kontrolü, servis başlatma ve Caddy kök CA dışa aktarımı
scripts/down.sh               servisleri durdurma (hacimler ve sonuçlar korunur)
scripts/clean.sh              hacim ve isteğe bağlı runtime/imaj temizliği
scripts/pin-digests.sh        .env imajlarını @sha256 digest ile sabitleme
scripts/versions.sh           sürüm ve ortam kanıtı → evidence/versions.txt
scripts/netinfo.sh            ağ inceleme ve IP planı → evidence/network/
scripts/tests/01_http_tls.sh  HTTPS ve yük dağıtımı testi
scripts/tests/02_dns.sh       Docker DNS ve ağ kapsamı testi
scripts/tests/05_captures.sh  iki trafik kaydı ve TShark kontrolleri → evidence/pcap/ ve evidence/tests/
scripts/tests/03_isolation.sh ağ yalıtımı ve yönlendirici olmama testi → evidence/tests/
evidence/                     sürüm, ağ inceleme ve test kanıtları (.gitkeep)
results/raw/                  ham ölçüm verileri dizini (.gitkeep)
results/figures/              grafikler dizini (.gitkeep)
runtime/                      YEREL üretilen güven sertifikaları ve sırlar (.gitignore ile hariç)
```

## Ekip İş Bölümü ve Yol Haritası

Proje modülleri 5 parçalık iş bölümüyle ayrı özellik dallarında geliştirilir ve inceleme sonrası Pull Request (PR) ile `main` dalına birleştirilir:

1. **Kurulum ve Ağ Yalıtımı (Görev 1–2 — main ile birleştirildi):** Docker Compose altyapısı, üç izole ağ (`users`, `devices`, `backend`), yaşam döngüsü betikleri, ağ inceleme ve erişim yalıtımı doğrulamaları, mimari dokümantasyon.
2. **Web Hizmeti, TLS ve DNS/Trafik Analizi (Görev 3–4 — main ile birleştirildi):** Ters vekil (Caddy) yapılandırması ile HTTPS sonlandırma ve yük dağıtımı, iki web uygulaması örneği (`app1`, `app2`), gömülü DNS çözümleme ve trafik yakalama (PCAP) doğrulamaları.
3. **IoT / MQTT Güvenliği, Sensör Senaryosu ve Hipotezler (Görev 5 ve 9 — uygulama ve canlı güvenlik testleri tamamlandı):** Yerel CA ve sertifika/parola üretimi, Mosquitto TLS ve ACL yapılandırması, sensör ve veri toplayıcı servisleri, güvenlik testleri, özgün senaryo ve iki deney öncesi hipotez. Çalışma belgeleri yerel olarak tutulur; deney sonuçları ölçülüp incelendikçe paylaşılır.
4. **Ağ Bozulması, Deneyler ve Veri Analizi (Görev 6–7 — planlanan):** `tc netem` P0/P1/P2 profilleri, HTTP ve MQTT deney matrisleri, ham ölçümler, grafikler ve hipotez sonuçlarının yorumlanması. MQTT için 3. kişinin veri sözleşmesi kullanılır.
5. **Sunucu Kesintisi ve Final Paketleme (Görev 8 ve 10 — planlanan):** app1 kesinti/toparlanma deneyi, final rapor, kabul kontrolü, teslim paketi ve video. Her kişi kendi rapor/video bölümünü sağlar; sonuç değerlendirmesi 3. ve 4. kişinin birlikte doğruladığı ölçümlere dayanır.

Görev 5'in broker, sensör, collector ve MQTT güvenlik testleri eklenmiştir. Yalıtılmış Linux test kopyasında iki ardışık canlı MQTT kabul koşusu 22 PASS / 0 FAIL vermiştir. Seçilmiş sır denetimli loglar ve 140 satırlık temel CSV `evidence/tests/mqtt-phase5/` ve `results/raw/` altındadır. Resmî 18 koşuluk MQTT ağ bozulması deneyleri ve hipotez sonuçları Görev 7/9 analiz aşamasına bağlıdır.

## Sorun Giderme

| Belirti | Neden / Çözüm |
|---|---|
| `Permission denied: ./scripts/up.sh` | Çalıştırma izni eksik: `chmod +x scripts/*.sh scripts/tests/*.sh` |
| `$'\r': command not found` | Dosyalar Windows ortamında CRLF satır sonuna dönmüş: `sed -i 's/\r$//' scripts/*.sh scripts/tests/*.sh` |
| `Pool overlaps with other one on this address space` | Mevcut Docker/VPN alt ağıyla çakışma var: `.env` içindeki `NET_USERS_PREFIX`, `NET_DEVICES_PREFIX` ve `NET_BACKEND_PREFIX` değerlerini değiştirip gerekçeyi rapora yazın |
| `permission denied while trying to connect to the Docker daemon socket` | Kullanıcı `docker` grubunda değil: `sudo usermod -aG docker "$USER" && newgrp docker` |
| Paylaşılan klasörde (`vboxsf`/`hgfs`) izin veya sahiplik hatası | Windows/macOS paylaşılan klasörleri Linux izinlerini desteklemez; projeyi Linux VM'in kendi diskine klonlayıp çalıştırın |

## Güvenlik Notları

- Gerçek parola, özel anahtar veya kişisel veri depoda yer almaz; `.env` ve `runtime/` dizini `.gitignore` ile sürüm kontrolü dışında tutulur.
- İstemci konteynerlerine yalnız güven çapası olan CA **sertifikaları** (`/trust:ro`, ör. `runtime/trust/caddy-root.crt`) salt-okunur bağlanır; Caddy kök anahtarı `caddy_data` hacminde kalır ve özel anahtarlar istemcilere kopyalanmaz.
- Uygulama sunucuları ve broker ana makineye port yayınlamaz; tarayıcı gösterimi gerektiğinde `compose.browser.yaml` yalnız `proxy` servisini `127.0.0.1:8443` adresinde açar.
- `backend` ağı `internal: true` olarak tanımlıdır ve çok ağlı `proxy` ile `broker` konteynerlerinde `net.ipv4.ip_forward=0` zorunludur.
- `NET_ADMIN` yetkisi asgari yetki ilkesiyle yalnız deney bileşenlerine (`client1`, `sensor1`, `sensor2`) verilir; `client2` yetkisiz kontrol istemcisidir.
