# EkipChat — Proje Devir & Teknik Özet Dokümanı (AI Handoff)

Bu dosya, projeyi sıfırdan devralacak bir yapay zeka asistanının (veya geliştiricinin) tüm mimariyi, geçmiş kararları, ortam gereksinimlerini, mevcut durumu ve yapılacak sıradaki işleri eksiksiz anlaması için hazırlanmıştır.

> **Güvenlik Notu:** Bu dosyada hiçbir gerçek API anahtarı, şifre veya `.jks` dosyası yer almaz. Gerçek gizli değerler GitHub Secrets içinde ve kullanıcının yerel masaüstündeki `.jks` dosyasındadır.

---

## 1. Proje Özeti ve Hedefler
- **Uygulama Adı:** EkipChat (`com.ekipchat.ekip_chat`)
- **Mevcut Sürüm:** `1.0.27+27` (`pubspec.yaml` ve `lib/config/app_config.dart`)
- **Teknoloji:** Flutter (Apple Human Interface Guidelines / `Cupertino` ağırlıklı tasarım, TR varsayılan + EN destekli, Sistem/Açık/Koyu tema) + Supabase (Ücretsiz Plan).
- **Temel Kurallar:**
  - Yalnızca **kullanıcı adı + şifre** ile kayıt/giriş (e-posta veya telefon doğrulaması yok).
  - Gerçek **Uçtan Uca Şifreleme (E2EE)**: Mesajlar, yanıtlar, düzenlemeler, fotoğraflar, dosyalar ve sesli notlar sunucuya şifreli gider.
  - **Ücretsiz altyapı:** Ücretli sunucu veya ücretli Apple Developer hesabı gerektirmez.
  - **Önce `.ipa`, sonra `.apk`:** GitHub Actions üzerinde sırayla derlenir.
  - **Placeholder yok:** Tüm butonlar uçtan uca çalışır.

---

## 2. Gerekli Programlar ve Hesaplar

### Geliştirici Bilgisayarında (Windows)
- **Git** (`git`) — Depoyu commit/push/tag yapmak için.
- **Node.js** (`node`) — Yerel statik import/sözdizimi kontrolleri için (isteğe bağlı).
- **Android Studio `keytool.exe`** — Kalıcı Android `.jks` imza anahtarı üretmek/yönetmek için (Android Studio içinde `jbr/bin/keytool.exe` olarak kurulu).
- **Not:** Bu Windows bilgisayarda **Flutter/Dart SDK kurulu değildir**. Tüm `flutter analyze`, `flutter test`, iOS `.ipa` ve Android `.apk` derlemeleri **GitHub Actions** üzerinde çalıştırılır.

### Harici Ücretsiz Servisler
1. **GitHub (Public Depo — `sefaKaratekin1/EkipChat`):**
   - Public seçilmesinin sebebi GitHub Actions `macos-15` runner dakikalarının ücretsiz ve sınırsız olmasıdır.
   - **GitHub Repository Secrets (`Settings → Secrets and variables → Actions`):**
     - `SUPABASE_URL`: Supabase Proje URL'si (`https://<project-ref>.supabase.co`)
     - `SUPABASE_ANON_KEY`: **Yalnızca** `Publishable` (`sb_publishable_...`) veya Legacy `anon` (`public`) anahtarı. *(KESİNLİKLE `service_role` veya `sb_secret_...` admin anahtarı kullanılmamalıdır.)*
     - `ANDROID_KEYSTORE_BASE64`: Kalıcı `.jks` keystore dosyasının Base64 metni (APK güncellemelerinin silinmeden üzerine yazılabilmesi için şarttır).
     - `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`: Keystore şifreleri ve alias (`ekipchat`).
     - `ANDROID_GOOGLE_SERVICES_JSON_BASE64`: Android anlık push bildirimleri (FCM) için Firebase `google-services.json` dosyasının Base64 metni.
     - *(İsteğe bağlı ücretsiz TURN)* `TURN_URL`, `TURN_USERNAME`, `TURN_CREDENTIAL`.
2. **Supabase (Ücretsiz Plan):**
   - **Authentication → Sign In / Providers:**
     - `User Signups` altında `Allow new users to sign up = ON`, **`Confirm email = OFF`** olmalıdır.
     - `Auth Providers → Email` altında `Enable email provider = ON` olmalıdır.
   - **SQL Migrations (`supabase/migrations/`):**
     - `001_init.sql`: Ana şema (tüm tablolar, RLS, RPC'ler, bucket'lar).
     - `002_updates_and_avatars.sql`: `profiles.avatar_url`, `avatars` bucket'ı, `app_releases` güncelleme tablosu.
     - `003_call_signaling.sql`: `call_signals` tablosu ve atomik `join_call` / `leave_call` RPC'leri.
     - `004_device_registration_lock.sql`: `profiles.device_id` kısmi `UNIQUE` indeksi ve `can_register_device` RPC'si.
     - `005_profanity_moderation.sql`: `conversations.profanity_filter_enabled`, `group_moderation_states`, mesaj RLS kısıtı, `set_group_profanity_filter`, `record_profanity_violation`, `clear_member_moderation`.
     - `006_security_hardening.sql`: `get_my_vault_salt()`, `profiles` sütun/immutability koruması, `conversation_members` rol yükseltme ve DM enjeksiyon engeli, admin-only `bump_conversation_epoch`, `conversation_key_envelopes` değişmezliği, `call_logs`/`call_signals`/`decline_call` sıkılaştırması, RPC boyut/varlık kontrolleri.
     - `007_message_reactions.sql`: E2EE şifreli mesaj tepkileri (`message_reactions` tablosu, RLS, `REPLICA IDENTITY FULL` ve Realtime).
     - `008_delivery_receipts.sql`: `conversation_members.last_delivered_at`, sunucu zamanlı `mark_conversation_read` / `mark_conversations_delivered` RPC'leri.
     - `009_user_blocks.sql`: `user_blocks` tablosu, `is_dm_blocked` fonksiyonu, DM mesaj/tepki/medya/arama engeli RLS & RPC zorlaması ve Realtime yayını.
     - `010_profile_member_numbers.sql`: `profiles.member_number` sırası/kolonu, mevcut kullanıcıların kayıt sırasına göre `#001, #002, ...` doldurulması, sunucu tarafı `BEFORE INSERT` atama ve değiştirilemezlik koruması.
     - `011_android_push_tokens.sql`: Android FCM push token tablosu (`user_push_tokens`) ve `register_push_token` / `unregister_push_token` RPC'leri.
     - `012_web_tickets_and_mods.sql`: `profiles.is_moderator` (`osman`, `afsin`, `sefa`), değişmezlik koruması, parametreli RPC tabanlı `support_tickets` / `support_ticket_messages` (`SET search_path = public, extensions`) ve tek kullanımlık `web_account_invites` sistemi.
     - `013_push_service_role_grants.sql`: `send-android-push` Edge Function için en az yetkili `service_role` tablo izinleri (`conversations`, `conversation_members`, `profiles`, `user_blocks`, `group_moderation_states`, `user_push_tokens`).
     - `014_nsfw_moderation_and_calls.sql`: Grup `nsfw_filter_enabled` kilidi & `set_group_nsfw_filter`, yönetici mesaj silme (`messages.deleted_by_admin` & `admin_delete_message`), kişiye özel `"Benden Sil"` (`message_hidden_for_users`) ve `leave_call` sonlandırma düzeltmesi.
      - `015_group_settings_reset_and_account.sql`: `"Benden Sil"` `UPDATE` RLS/izni düzeltmesi (`hidden_update_own`), sohbet gizleme/temizleme (`conversation_members.hidden_at`, `cleared_before_at`, `delete_conversation_for_me`), grup avatarı & granüler grup ayarları (`allow_member_name_edit`, `allow_member_desc_edit`, `allow_member_avatar_edit`, `allow_member_add_users`, `update_group_settings`, `update_group_details`), `password_reset_codes` + `mod_issue_password_reset_code` RPC'si ve `reset-password-with-code` / `delete-my-account` Edge Function'ları için en az yetkili `service_role` izinleri.
      - `016_mute_and_mentions.sql`: Sohbet/grup sessize alma (`conversation_members.muted_until`, `set_conversation_mute` RPC) ve E2EE uyumlu `@etiketleme` (`messages.mentioned_user_ids` + GIN indeksi); sessizdeki sohbetlerde etiketlenince Android FCM + uygulama içi bildirimlerin iletilmesi.
      - `017_social_feed_part1.sql`: Sosyal Medya Akışı Part 1 (`user_follows`, `close_friends`, `feed_posts`, `feed_likes`, `feed_comments`, `is_blocked_between`, `can_view_feed_post` 3 seviyeli görünürlük ve engelleme RLS koruması).
3. **iOS Kurulum Aracı (Ücretsiz Apple ID):**
   - Ücretli Apple Developer hesabı olmadığı için `EkipChat-unsigned.ipa` üretilir; kullanıcılar **AltStore / SideStore / Sideloadly / TrollStore** ile kurar.
   - Kısıt: Ücretsiz hesapla APNs / VoIP PushKit çalışmadığından uygulama tamamen kapatıldığında uzak push gelmez; uygulama açıkken/arka planda yerel bildirimler (`flutter_local_notifications`) çalışır.

---

## 3. Uygulama Mimarisi ve Kritik Dosyalar

- **Şifreleme (`lib/services/crypto_service.dart`, `lib/services/secure_key_store.dart`):**
  - Kullanıcı kayıtta cihazda `X25519` + `Ed25519` anahtar çifti üretir.
  - Auth parolası (`ekipchat:auth-salt:v1:<username>`) ve Vault Key Encryption Key (`vault_salt`) alan-ayrımlı PBKDF2 ile ayrı ayrı türetilir; sunucu hiçbir zaman ham şifreyi veya KEK'i görmez.
  - Her sohbet Epoch anahtarları kullanır (`conversation_key_envelopes`). Grup üyesi eklendiğinde/çıkarıldığında `bump_conversation_epoch` ile Epoch artar.
  - Mesajlar `HKDF-SHA256 + AES-256-GCM` ile şifrelenir ve `Ed25519` ile imzalanır. Medya dosyaları yüklenmeden önce cihazda şifrelenir (`encrypted-media` private bucket).
- **Cihaz Başına Tek Hesap Kilidi (`lib/services/device_id_service.dart`, `MainActivity.kt`, `AppDelegate.swift`):**
  - Android: `MethodChannel('com.ekipchat/device_id')` üzerinden `Settings.Secure.ANDROID_ID` okur.
  - iOS: `identifierForVendor` + `FlutterSecureStorage` (iOS Keychain — `SecureKeyStore.clearAll()` çıkışta bunu silmez).
  - Kayıt öncesi `can_register_device` RPC + `profiles.device_id` UNIQUE indeksi sunucuda kilit uygular.
- **Sesli & Görüntülü Arama (`lib/services/call_service.dart`, `lib/screens/call_screen.dart`):**
  - Mesh WebRTC (6 kişiye kadar görüntülü, 10 kişiye kadar sesli).
  - Supabase Realtime Broadcast yerine güvenilirlik için **`call_signals` Postgres tablosu** + `onPostgresChanges` + backlog fetch kullanılır.
  - `join_call` / `leave_call` atomik RPC'leri eşzamanlı katılımlarda `participant_ids` çakışmasını önler.
  - iOS ses yönlendirmesi için `Helper.setAppleAudioConfiguration` + `ICE candidate` kuyruklama uygulanmıştır.
- **Grup Küfür Filtresi & Moderasyon (`lib/services/profanity_filter_service.dart`, `lib/screens/chat_info_screen.dart`, `lib/screens/chat_room_screen.dart`):**
  - Sadece grup yöneticisi açabilir (`set_group_profanity_filter`).
  - Türkçe/İngilizce küfürleri ve boşluklu/noktalı kaçışları (`a.q`, `a m k` vb.) `#` ile gizler; masum kelimeleri (`klasik`, `fizik`, `amin`, `çocuk`, `götürmek`, `boksör`) bozmaz.
  - İhlal merdiveni: 1. Uyarı → 2. 1 saat Mute → 3. 3 saat Mute → 4. 1 saat Ban → 5. 6 saat Ban → 6. 24 saat Ban → 7.+ 72 saat Ban (Postgres RLS tarafından da zorlanır).
- **Medya, Avatar ve Güncelleyici:**
  - MP3/WAV/M4A/AAC/OGG/FLAC dosyaları sohbet balonu içinden (`VoiceNotePlayer` + `just_audio`) oynatılır; iOS'ta `UIFileSharingEnabled` ile **Dosyalar** uygulamasında görünür.
  - Profil fotoğrafları `avatars` bucket'ına yüklenir (`lib/screens/settings_screen.dart`).
  - `UpdateService` (`lib/services/update_service.dart`) açılışta `app_releases` tablosunu kontrol eder (`is_critical = true` ise atlanamaz).
- **CI/CD (`.github/workflows/build.yml`, `scripts/patch_android_gradle.py`, `scripts/patch_ios_project.py`):**
  - `flutter create` ile CI ortamında güncel Xcode/Gradle iskeletini üretip `rsync -a --ignore-existing` ile projedeki özel dosyaları (`Info.plist`, `Podfile`, `AppDelegate.swift`, `AndroidManifest.xml`, `MainActivity.kt`) korur.
  - iOS minimum target `16.0`, Android `compileSdk = 37`, `minSdk = 24`, Java `21`.
  - `analysis_options.yaml` içinde Flutter 3.47+ `cupertino.dart` deprecation `info`ları için `deprecated_member_use: ignore` tanımlıdır.

---

## 4. Şu Anki Tam Durum ve Son Güncelleme (`v1.0.26+26`)

- **`v1.0.26+26` Güncellemesi (Sosyal Medya Part 1):**
  - **Akış Sekmesi & Varsayılan Başlangıç:** Alt barda ve masaüstü sol çubukta **Akış** (`FeedScreen`) sekmesi eklendi; uygulama yine **Sohbetler** sekmesinde açılmaya devam eder.
  - **3 Seviyeli Metin Gönderileri:** Kullanıcılar yalnızca metin gönderileri paylaşabilir, **Herkese Açık**, **Takipçilerim** veya **Yakın Arkadaşlarım** görünürlüğünü seçebilir, gönderileri silebilir, beğenebilir ve yorum yapabilir.
  - **Takip & Yakın Arkadaşlarım Sistemi:** `Kişiler ve Yakın Arkadaşlar` ekranından kullanıcı arama (`@kullanıcı` veya `#001`), takip etme/bırakma ve gizli **Yakın Arkadaşlarım** listesi yönetimi eklendi; tüm sorgular engelleme kurallarını (`user_blocks` / `can_view_feed_post`) sunucu tarafında zorunlu kılar.

- **`v1.0.25+25` Güncellemesi:**
  - **Sohbet & Grup Sessize Alma (`muted_until`):** Sohbet listesinden (basılı tut / sağ tık) veya Sohbet/Grup Bilgisi ekranından 1 saat, 8 saat, 1 hafta veya süresiz sessize alma / sesi açma (`set_conversation_mute` RPC) eklendi; sessize alınan sohbetlerde `🔕` ikonu gösterilir.
  - **E2EE Uyumlu `@Etiketleme` (`mentioned_user_ids`) ve Sessizliği Delen Bildirimler:** Grup sohbetlerinde `@` yazınca canlı üye + `@herkes` seçici açılır, mesaj balonlarında `@etiket` vurgulanır ve grup sessizde olsa bile etiketlenen kişilere hem kapalı-uygulama Android FCM push (`send-android-push` v7) hem de uygulama içi/Web bildirimi gönderilir; sohbet listesinde etiketlenen gruplarda `@` rozeti gösterilir.
  - **Web `Enter` Gönderme & iOS Tarzı Geri Al Çubuğu:** Masaüstü Web'de `Enter` mesaj gönderip `Shift+Enter` alt satıra geçer; "Benden Sil" sonrası 3 saniyelik açık gri + iOS mavisi "Geri Al" çubuğu iyileştirildi.
  - **CI Dayanıklılığı:** `.github/workflows/build.yml` içine Gradle önbelleği, Google Maven Central aynası (`init.d/maven-mirrors.gradle`) ve Android APK derlemesi için 3 denemeli retry eklendi.

- **`v1.0.24+24` Güncellemesi:**
  - **"Benden Sil" `42501` Düzeltmesi ve 3 Saniyelik Geri Al:** `message_hidden_for_users` `UPDATE` izni/politikası eklendi (`015_group_settings_reset_and_account.sql`) ve mesajı kendinden sildikten sonra 3 saniye boyunca altta **"Bu mesaj sizden silindi"** + **"Geri Al"** çubuğu eklendi.
  - **Sohbet Silme ve PC Sağ Tık İmleç Menüsü:** `ChatsListScreen` üzerinden sohbet silme/gizleme (`delete_conversation_for_me`) ve masaüstü Web'de doğrudan sağ tık imleç konumunda açılan mesaj/sohbet bağlam menüsü (`HigContextMenu`) eklendi.
  - **Ticketlı "Şifremi Unuttum" (Hesaba Bağlı Tek Kullanımlık Kod):** Giriş ekranına "Şifremi Unuttum", ticket sistemine `[Şifre Sıfırlama]` kategorisi, Mod paneline `RST-XXXXXXXX` kod üretimi ve `reset-password-with-code` Edge Function'ı eklendi (kod yalnızca hedef kullanıcı adına bağlıdır ve 1 kez kullanılabilir).
  - **Grup Avatarı ve Yöneticiye Özel "Grup Ayarları":** Gruplar için avatar yükleme (`conversations.avatar_url`) ve yalnızca yöneticilerin erişebildiği "Grup Ayarları" menüsü (isim, açıklama, avatar, üye ekleme izinleri için `Yöneticiler` / `Herkes`) + sohbete otomatik sistem bildirim mesajı eklendi.
  - **Ayarlardan "Hesabımı Sil":** Geri alınamaz uyarı, şifre doğrulaması ve `delete-my-account` Edge Function'ı ile kalıcı hesap silme eklendi.

- **`v1.0.23+23` Güncellemesi:**
  - **Android Açılış Çökmesi ("EkipChat sürekli olarak duruyor") Düzeltmesi:** Açılıştaki erken `NsfwService.warmUp()` çağrısı kaldırılarak NSFW modeli yalnızca fotoğraf gönderirken lazy yüklemeye çekildi; TFLite/LiteRT ve JNI sınıfları için `android/app/proguard-rules.pro`, `AndroidManifest.xml` içine `android:extractNativeLibs="true"`, `patch_android_gradle.py` içine `noCompress` + `proguard-rules.pro` kablolaması eklendi ve `EkipChatFirebaseMessagingService` (`cancelActiveCallNotifications` / `ensureChannels`) `try/catch` ile korundu.

- **`v1.0.22+22` Güncellemesi:**
  - **Cihaz İçi NSFW Sorter & Bulanıklaştırma (`nsfw_detect`, `NsfwService`):** Özel ve grup sohbetlerinde gönderilen tüm görseller şifrelenmeden önce cihaz içinde taranır; grup yöneticisinin açtığı `NSFW Filtresi` açıkken uygunsuz görüntüler engellenir, kapalı olduğu tüm sohbetlerde ise `Bu görüntü bazı kullanıcıları rahatsız edebilir` uyarılı bulanıklaştırma ve `Göster/Gizle` katmanı gösterilir.
  - **Yönetici Mesaj Silme & Benden Sil:** Grup yöneticileri diğer üyelerin mesajlarını silebilir (`Bu mesaj bir yönetici tarafından silindi`); ayrıca her kullanıcı tüm sohbetlerde `"Benden Sil"` ile mesajları kalıcı olarak yalnızca kendinden gizleyebilir (`message_hidden_for_users`).
  - **Arama Bitişi & Mobil Arama Ekranı:** Karşı taraf kapattığında medya/PeerConnection hemen sonlandırılır (`CallPhase.ended`, `"Arama sona erdi"`); `CallScreen` artık kök `Overlay` üzerinde açıldığı için mobilde sohbet odasından geri çıkmaya gerek kalmaz.

- **`v1.0.21+21` Güncellemesi:**
  - **Android Kapalı-Uygulama FCM Bildirimleri & `İletildi` Düzeltmesi:** `send-android-push` Edge Function v6 üzerinde `notification` + `android.notification` (görünür başlık/gövde/kanal/öncelik), çift UTF-8 webhook gizli anahtarı doğrulaması (`verifyWebhookSecret`), `013_push_service_role_grants.sql` ile `service_role` yetkileri, `android-push-calls` `AFTER INSERT OR UPDATE` trigger'ı (`call_cancel` için), WhatsApp tarzı sürekli arama zili, `EkipChatFirebaseMessagingService.kt` içinde `call:<callId>` tag iptali, kapalıyken `last_delivered_at` (`İletildi`) güncellemesi ve Ayarlar ekranında canlı FCM durum/yeniden senkronizasyon.
  - **Web PWA, WebRTC Arama & Masaüstü HIG İyileştirmeleri:** Vercel SPA beyaz ekran/Service Worker yenileme döngüsü düzeltmesi (`vercel.json`, `ekip_sw.js`, `build_vercel.sh`), Web WebRTC arama düzeltmesi ve kamera donanım algılama (`CallService.hasCamera`), PC Web sağ tık mesaj menüsü ve `HigPointer`/`HigHoverSurface`/`HigListTile` (`lib/widgets/hig_hover.dart`) hover/imleç bileşenleri.
  - **Destek Ticket & Moderatör Bildirimleri:** Ticket `pgcrypto` `SET search_path = public, extensions` düzeltmesi, moderatörlere yeni ticket uyarısı (`"İlgilenmeniz gereken bir ticket var"`) ve `"Ticketiniz <mod> tarafından yanıtlandı"` yanıt durumu bandı.

- **`v1.0.18+18` Güncellemesi:**
  - **Web Sürümü (PWA + Vercel):** Masaüstü (`width >= 820` sol ray + split-pane sohbet) ve Mobil/iOS "Ana Ekrana Ekle" duyarlı arayüz, tarayıcı/PWA bildirimleri (`web_bridge`, `ekip_sw.js`), Web üzerinde doğrudan kayıt kapalı + Mod davet kodlu kayıt (`signUpWithWebInvite`), Web dosya indirme/ses oynatma/kayıt uyumluluğu (`vercel.json`, `scripts/build_vercel.sh`, CI `build_web`).
  - **Moderatör Rozetleri (`MOD`) & Destek Ticket Sistemi:** `osman`, `afsin`, `sefa` için sunucu korumalı `is_moderator` rolü ve profil rozeti (`ModBadge`), parametreli RPC ile SQL injection korumalı ticket sistemi (`[Web Hesap Oluşturma]`, `[Bağlantı]`, `[Hesap & Giriş]`, `[Hata Bildirimi]`, `[Arama & Medya]`, `[Diğer]`) ve Mod Ticket Paneli (`ModTicketsScreen`).
- **`v1.0.17+17` Güncellemesi:**
  - Yalnızca Android için anlık push bildirimleri (`011_android_push_tokens.sql`, `supabase/functions/send-android-push/index.ts`, `EkipChatFirebaseMessagingService.kt`, `MainActivity.kt`, `PushService`): E2EE gizliliğini bozmadan mesaj ve arama bildirimleri (uygulama kapalıyken dahil). iOS tarafına dokunulmadı.
- **`v1.0.16+16` Güncellemesi:**
  - Kayıt sırası profil hashtag'i (`010_profile_member_numbers.sql` + `001_init.sql` senkronu, `UserProfile.memberNumber` / `memberTag` / `handleWithTag`, `MemberTagBadge`, `AuthService.publicProfileColumns`, `ChatService.searchUsers`): İlk kayıt olan kullanıcıdan başlayarak `#001`, `#002`, ... otomatik numara ataması, profil/ayarlar/sohbet/grup ekranlarında gösterim ve `#001` ile kullanıcı arama.
- **`v1.0.15+15` Güncellemesi:**
  - `ChatService.blockUser` içinde `user_blocks` tablosunda `UPDATE` izni olmadan `.upsert()` kullanılmasından kaynaklanan engelleme hatası düzeltildi (`.insert()` + `23505` duplicate toleransı + açıklayıcı hata mesajları).
- **`v1.0.14+14` Güncellemesi:**
  - APK boyutu küçültme (ABI ayırma) sistemi çalışmadığı için şimdilik geri alındı (daha sonra tekrar denenecek); Android derlemesi tek evrensel `EkipChat.apk` dosyasına geri döndürüldü (`build.yml`, `MainActivity.kt`, `UpdateService`).
- **`v1.0.13+13` Güncellemesi:**
  - Kişi engelleme sistemi (`009_user_blocks.sql` + `001_init.sql` senkronu, `ChatService`, `CallService`, `ChatInfoScreen`, `ChatRoomScreen`): DM sohbetlerinde ve grup üye menüsünden engelleme/engel kaldırma, sunucu tarafı RLS/RPC mesaj/tepki/medya/arama engeli, canlı Realtime güncellemesi ve engellenen kişiye sohbet altında uyarı metni.
- **`v1.0.12+12` Güncellemesi:**
  - `.github/workflows/build.yml` içinde 3 ABI (`android-arm`, `android-arm64`, `android-x64`) için ayrı `--target-platform` APK derlemesi, `scripts/patch_android_gradle.py` içinde Android 15/16 `arm64-v8a` kurulum hatasını önlemek için `packaging { jniLibs { useLegacyPackaging = true } }`.
- **`v1.0.11+11` Güncellemesi:**
  - `scripts/patch_android_gradle.py` içine `targetSdk = 36`, `UpdateService` içine cihaz mimarisi gösterimi ve doğrulaması eklendi.
- **`v1.0.10+10` Güncellemesi:**
  - Android ABI'ye göre ayrılmış 3 APK üretimi (`--split-per-abi`: `EkipChat-armeabi-v7a.apk`, `EkipChat-arm64-v8a.apk`, `EkipChat-x86_64.apk`) ve `MainActivity.kt` + `UpdateService` ile cihaz mimarisine otomatik APK seçimi.
  - Teslim/Okundu bilgisi gerçek zamanlı + lifecycle + periyodik senkronizasyonu (`loadMessages`, `refreshConversationMembers`, `WidgetsBindingObserver`), ve `görüldü` göstergesinin düz 2D içi dolu yeşil daireye dönüştürülmesi (`DeliveryStatusDot`).
- **`v1.0.9+9` Güncellemesi:**
  - Mesajlarda daire/küre tabanlı gönderildi (gri içi boş daire), iletildi (içi dolu gri daire) ve görüldü (içi dolu mavi küre) durumu (`008_delivery_receipts.sql`, `DeliveryStatusDot`, `ChatsListScreen` ve `ChatRoomScreen`).
  - Sohbet ekranında mesaj barının üstünde animasyonlu üç noktalı yazıyor balonu (`TypingIndicatorBubble`) + sohbet listesinde canlı `yazıyor...` göstergesi.
- **`v1.0.8+8` Güncellemesi:**
  - WhatsApp tarzı basılı tutarak şifreli (E2EE) emoji tepki/ifade ekleme, değiştirme, kaldırma ve tepki detay sheet'i (`007_message_reactions.sql`, `CryptoService.encryptReaction`/`decryptReaction`, `ChatService.toggleReaction`, `MessageBubble`, `ChatRoomScreen`).
  - Mesajı tutup sağa kaydırarak doğrudan yanıtlama (`Swipe-to-Reply` + dokunsal geri bildirim + otomatik klavye odaklama).
- **`v1.0.7+7` Kritik Güvenlik Güncellemesi:**
  - `supabase/migrations/006_security_hardening.sql` (ve `001_init.sql` senkronu) ile RLS/RPC güvenlik açıkları kapatıldı.
  - İstemci tarafında PostgREST filtre enjeksiyonu temizliği (`ChatService.sanitizeSearchQuery`), HTTPS URL zorunluluğu (`AppConfig.isValidHttpsUrl`, `UpdateService.isAllowedDownloadUrl`), doğrulanmamış Ed25519 imza uyarısı (`MessageBubble`), dosya adı traversal koruması (`MessageBubble.sanitizeFileName`), `android:allowBackup="false"`, bellek önbellek temizliği ve regresyon testleri (`test/update_service_test.dart`, `test/security_hardening_test.dart`) eklendi.
