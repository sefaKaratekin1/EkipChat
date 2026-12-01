# EkipChat

Uçtan uca şifreli (E2EE) mesajlaşma, grup sohbeti, şifreli medya paylaşımı ve sesli/görüntülü arama (WebRTC) uygulaması. Apple Human Interface Guidelines (HIG) prensiplerine uygun olarak Flutter ile geliştirilmiştir ve %100 ücretsiz altyapı (Supabase Free Plan + Google STUN) üzerinde çalışır.

## Özellikler

- **Yalnızca Kullanıcı Adı & Şifre ile Kayıt:** E-posta veya telefon numarası doğrulaması gerektirmez.
- **Gerçek Uçtan Uca Şifreleme (E2EE):**
  - Kimlik anahtarları cihazda üretilir: **X25519** (anahtar değişimi) + **Ed25519** (mesaj imzalama).
  - Sıfır-bilgili şifreli anahtar kasası: Şifrenizden türetilen yerel KEK (`PBKDF2-HMAC-SHA256`) ile özel anahtarlarınız şifrelenerek saklanır; yeni cihazda kullanıcı adı + şifre ile açılır.
  - Mesajlar ve medya dosyaları (fotoğraf, dosya, sesli mesaj) istemci tarafında **HKDF-SHA256 + AES-256-GCM** ile şifrelenir ve Ed25519 ile imzalanır.
  - Grup sohbetlerinde üye eklendiğinde veya çıkarıldığında konuşma dönemi (Epoch) otomatik olarak yenilenir.
  - 60 haneli **Güvenlik Numarası (Safety Number)** doğrulaması.
- **Sesli & Görüntülü Aramalar (WebRTC):**
  - Birebir ve grup aramaları: **6 kişiye kadar görüntülü**, **10 kişiye kadar sesli** arama (DTLS-SRTP şifreli).
  - Mikrofon susturma, kamera aç/kapat, ön/arka kamera değiştirme, hoparlör ve arama geçmişi.
- **Apple Human Interface Guidelines (HIG) Arayüzü:**
  - `CupertinoTabBar`, Large Title `CupertinoSliverNavigationBar`, `CupertinoListSection.insetGrouped`, `CupertinoActionSheet`, `CupertinoContextMenu` ve otomatik Açık/Koyu tema.

---

## 1. Ücretsiz Supabase Kurulumu (5 Dakika)

1. [Supabase](https://supabase.com) üzerinde ücretsiz bir proje oluşturun.
2. **Authentication → Providers → Email** bölümüne girip **"Confirm email"** seçeneğini **KAPATIN** (böylece kullanıcı adı + şifre ile anında kayıt olunur).
3. Sol menüden **SQL Editor** ekranını açıp [`supabase/migrations/001_init.sql`](supabase/migrations/001_init.sql) dosyasının tamamını yapıştırıp **Run** tuşuna basın.
4. **Project Settings → API** altından şu iki değeri alın:
   - `Project URL` (`SUPABASE_URL`)
   - `anon public` anahtarı (`SUPABASE_ANON_KEY`)

---

## 2. GitHub Workflows ile Önce IPA, Sonra APK Üretimi

Depodaki [`.github/workflows/build.yml`](.github/workflows/build.yml) workflow'u sırasıyla:
1. `flutter analyze` ve `flutter test` çalıştırır.
2. **Önce macOS runner üzerinde `EkipChat-unsigned.ipa`** üretir (`build_ipa`).
3. **Ardından Ubuntu runner üzerinde `EkipChat.apk`** üretir (`build_apk`).

### GitHub Secrets (İsteğe Bağlı ama Önerilen)
GitHub deponuzda **Settings → Secrets and variables → Actions** altına ekleyebilirsiniz:
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- *(İsteğe bağlı ücretsiz TURN)* `TURN_URL`, `TURN_USERNAME`, `TURN_CREDENTIAL`

> **Not:** Secrets eklemeseniz bile uygulama açılışında yerleşik **Sunucu Ayarları** ekranı gelir ve bilgileri doğrudan uygulama içinden girebilirsiniz.

### IPA ve APK Kurulumu
- **Android (`EkipChat.apk`):** GitHub Actions → Artifacts altından indirip doğrudan kurabilirsiniz.
- **iOS (`EkipChat-unsigned.ipa`):** Ücretsiz Apple ID ile **AltStore**, **SideStore**, **Sideloadly** veya destekleyen cihazlarda **TrollStore** üzerinden kurabilirsiniz. (Ücretsiz Apple Developer hesabı sınırları nedeniyle uygulama tamamen kapatıldığında APNs push bildirimi çalışmaz; uygulama açıkken/arka planda yerel bildirimler aktiftir.)
