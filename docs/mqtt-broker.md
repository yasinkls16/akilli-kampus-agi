# MQTT broker ve yerel sertifika hazırlığı

Bu belge Görev 5'in broker/PKI bölümünü açıklar. Seçili imaj `.env.example` içinde `eclipse-mosquitto:2.0.20` olarak sabitlenmiştir. Faz 2 sırasında gerçek Docker motoru bu çalışma ortamında erişilebilir olmadığı için broker'ın canlı açılışı ve istemci yetkilendirmesi henüz kanıtlanmış değildir; bunlar IoT uygulamasıyla birlikte doğrulanacaktır.

## Yerel hazırlık

Linux VM'in kendi dosya sisteminde, normal kullanıcıyla:

```bash
./scripts/setup.sh
# İlk çağrı .env oluşturup çıkar; GROUP_ID=g02 olarak düzenleyin.
./scripts/setup.sh
```

İlk imaj indirme işlemi internet gerektirebilir. `setup.sh` çalışan kullanıcının UID/GID'sini `.env` ile karşılaştırır; `sudo` ile çalıştırılmaz. Aynı kurulum ikinci kez çağrıldığında sertifika veya parola yenilemez. Kısmi broker materyali, değişen grup kimliği veya uyuşmayan CA/anahtar açık hatadır. Eksik `runtime/trust/mqtt-ca.crt` kopyası mevcut CA'dan onarılır. ACL şablonu değişmişse ACL dosyası atomik olarak yenilenir; çalışan broker'ın yeni kuralları okuması için `./scripts/up.sh` kullanılır.

| Yerel yol | İçerik | Konteynere erişim |
|---|---|---|
| `runtime/pki/ca.key` | MQTT CA özel anahtarı | Hiçbir konteynere bağlanmaz |
| `runtime/pki/ca.crt` | MQTT CA sertifikası | Sadece hazırlık kaynağı |
| `runtime/broker/broker.key`, `broker.crt`, `ca.crt` | Broker TLS kimliği | Broker'a salt okunur bağlanır |
| `runtime/broker/passwd`, `acl` | Parola özetleri ve konu yetkileri | Broker'a salt okunur bağlanır |
| `runtime/secrets/{sensor1,sensor2,collector}.pw` | Ayrı rastgele açık parolalar | Compose her servise yalnız kendi dosyasını verir |
| `runtime/trust/mqtt-ca.crt` | İstemci güven çapası, yalnız sertifika | IoT istemcilerine salt okunur bağlanır |

CA sertifikası 10 yıl, broker sertifikası 825 gün için üretilir. Broker sertifikasında `DNS:broker` ve `DNS:broker.g02.test` SAN'ları bulunur. İstemciler varsayılan olarak `broker` adına bağlanır; FQDN SAN'ı tek başına Docker DNS takma adı yaratmaz. CA ve broker anahtarları 3072 bit RSA'dır. Sertifika doğrulaması `openssl verify -purpose sslserver` ve `openssl x509 -checkhost` ile yapılır. İstemciler CA zinciri ve bağlandıkları adın eşleşmesini ayrıca doğrulamalıdır.

`runtime/secrets/*.pw` yalnız host UID'si tarafından okunur; sensör/collector Compose'ta aynı UID ile çalışacak şekilde tanımlıdır. Broker materyali host kullanıcısı sahibi ve Mosquitto imajından okunan broker grubu tarafından okunabilir hazırlanır. Broker mount'u salt okunurdur. Linux VM'de gerçek izin ve açılış kontrolü aşağıdaki kabul adımlarında yeniden yapılmalıdır.

## Kimlik ve ACL

`mosquitto.conf` yalnız 8883/TLS dinleyicisi açar; Compose broker portunu ana makineye yayınlamaz. `allow_anonymous false` ve `password_file` kullanıcı/parola doğrulamasını zorunlu kılar. `require_certificate false` istemci sertifikası istemediğimiz anlamına gelir; sunucu TLS doğrulaması ve MQTT parolası gerekir. `tls_version tlsv1.2` alt sınırdır; uygun ortamda TLS 1.3 seçilebilir.

Hazırlık, aynı Mosquitto imajındaki `mosquitto_passwd -U` aracını **yalnız ilk kurulumda** geçici açık parola dosyasına uygular. [Mosquitto parola aracı kılavuzu](https://mosquitto.org/man/mosquitto_passwd-1.html) `-U` seçeneğinin zaten hashlenmiş dosyada tekrar kullanılmaması gerektiğini açıklar. Sonraki çağrılar hash dosyasını korur. Sırlar komut satırı argümanlarına veya Git'e yazılmaz.

Yerleşik `acl_file` yöntemi kullanıcı başına tam konu kuralları uygular:

| Kullanıcı | Yazma | Okuma |
|---|---|---|
| `sensor1` | `campus/g02/sensor1/temperature` | Yok |
| `sensor2` | `campus/g02/sensor2/temperature` | Yok |
| `collector` | Yok | İki sensör konusu |

Tablodaki `g02` örnektir; gerçek ACL `GROUP_ID` ile oluşturulur. Geniş `#` yazma kuralı yoktur. Mosquitto 2.0.20'nin yerleşik ACL uygulamasında yetkisiz bir aboneliğin SUBACK'i tek başına okuma reddi kanıtı olmayabilir; mesaj teslim edilmediği de gösterilmelidir. QoS 1 ile yasak PUBLISH için broker PUBACK `0x87` (`Not authorized`) verebilir. Bu davranışlar canlı testte protokol yanıtı ve collector verisiyle doğrulanacaktır. [Mosquitto 2.0.20 yapılandırma kılavuzu](https://raw.githubusercontent.com/eclipse-mosquitto/mosquitto/v2.0.20/man/mosquitto.conf.5.xml).

`persistence false`, `retain_available false` deney koşulları içindir. İstemci oturum süresi ve clean start ayarları sensör/collector kodu geldiğinde sabitlenmelidir. QoS 1 broker kabulü, collector'ın CSV'ye yazdığı anlamına gelmez.

## Faz 2 kabul sınırı

Bu fazda Compose yapılandırmasının sözdizimi, kabuk sözdizimi ve gerçek OpenSSL ile geçici proje kopyasında sertifika üretimi doğrulandı. Geçici test Docker/Mosquitto parola aracı ve sahiplik işlemini taklit ettiği için canlı güvenlik kanıtı sayılmaz.

Linux Docker ortamında yapılacak kalan doğrulama:

```bash
./scripts/setup.sh
docker compose config --quiet
docker compose up -d broker
docker compose logs --tail=50 broker
docker compose exec -T broker sh -c 'test -r /mosquitto/secure/broker.key && test -r /mosquitto/secure/passwd && test -r /mosquitto/secure/acl'
openssl verify -CAfile runtime/trust/mqtt-ca.crt -purpose sslserver runtime/broker/broker.crt
openssl x509 -in runtime/broker/broker.crt -noout -checkhost broker
```

Broker'ın iki ağdaki `broker` adının doğru IP'ye çözülmesi, 8883/TLS bağlantısı, yanlış CA/ad/parola, anonim erişim ve konu ACL'si daha sonraki entegrasyon testlerine aittir. `setup.sh` veya `compose.yaml` genel `up.sh` başarısını henüz garanti etmez; sensör ve collector kaynakları sonraki fazlarda eklenecektir.
