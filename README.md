# Akıllı Kampüs Ağı — Bilgisayar Ağları 2026-2027

Bu depo, Bilgisayar Ağları dersi (2026-2027) proje çalışması kapsamında tek bir Linux makinesi üzerinde kurulan **Akıllı Kampüs Ağı** laboratuvar ortamını barındırır.

## Amaç

Kampüs web hizmeti (ters vekil + iki web uygulaması örneği) ve IoT sensör iletişimi (MQTT + TLS) bileşenlerini birbirinden yalıtılmış **üç Docker ağı** (`users`, `devices`, `backend`) üzerinde çalıştırmak; ağ erişim kurallarını, protokol güvenliğini, ağ bozulma profilleri altındaki davranışı ve yedeklilik (failover) mekanizmasını kanıtlarla doğrulamaktır.

## Sistem Gereksinimleri

| Bileşen | Gereksinim |
|---|---|
| İşletim sistemi | Linux veya Linux sanal makinesi (Windows/macOS için Ubuntu 24.04 LTS VM önerilir) |
| Konteyner motoru | Docker Engine 24+ ve Docker Compose v2 eklentisi (`docker compose`) |
| Temel araçlar | `bash`, `openssl` |
| Önerilen kaynak | 4 vCPU, 6 GB RAM, 20 GB boş disk alanı |

> **Not:** Windows/macOS üzerinde çalışırken projeyi paylaşılan klasör (vboxsf/hgfs) yerine doğrudan Linux sanal makinesinin kendi dosya sistemine klonlayın.

## Ekip İş Bölümü ve Yol Haritası

Proje modülleri 5 parçalık iş bölümüyle geliştirilmektedir:

1. **Kurulum ve Ağ Yalıtımı (Görev 1–2):** Docker Compose altyapısı, üç izole ağ (`users`, `devices`, `backend`), yaşam döngüsü betikleri, ağ inceleme ve erişim yalıtımı doğrulamaları, mimari dokümantasyon.
2. **Web Hizmeti, TLS ve DNS/Trafik Analizi (Görev 3–4):** Ters vekil (Caddy) ile HTTPS sonlandırma ve yük dağıtımı, iki web uygulaması örneği (`app1`, `app2`), gömülü DNS çözümleme ve trafik yakalama (PCAP) doğrulamaları.
3. **IoT / MQTT Güvenliği ve Yerel PKI (Görev 5):** Yerel CA ve sertifika/parola üretimi, Mosquitto TLS ve ACL yapılandırması, sensör ve veri toplayıcı servisleri ile erişim/güvenlik testleri.
4. **Ağ Koşullandırma, Deneyler ve Analiz (Görev 6–8):** `tc netem` bozulma profilleri (P0/P1/P2), HTTP, MQTT ve servis kesintisi (failover) deneyleri ile otomatik özet ve grafik üretimi.
5. **Raporlama, Kabul Kontrolü ve Teslim (Görev 9–10):** Hipotez değerlendirmesi, teknik rapor hazırlığı, uçtan uca kabul kontrolleri ve teslim paketi.

## Geliştirme Akışı ve Güvenlik

- Her modül ayrı bir özellik dalında (`feat/...`) geliştirilir ve inceleme sonrası Pull Request (PR) ile `main` dalına birleştirilir.
- `.env` ve `runtime/` altında yerelde üretilen parolalar, özel anahtarlar ve sertifikalar `.gitignore` kapsamındadır; depoya **asla** eklenmez.
- Ortam değişkenleri şablonu için `.env.example` dosyasını inceleyin.
