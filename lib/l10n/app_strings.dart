import 'package:flutter/widgets.dart';

/// Supported UI locales with Turkish as default and English supported.
enum AppLanguage { tr, en }

class AppStrings {
  final AppLanguage language;

  const AppStrings(this.language);

  bool get isTr => language == AppLanguage.tr;

  static AppStrings of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    if (locale != null && locale.languageCode == 'en') {
      return const AppStrings(AppLanguage.en);
    }
    return const AppStrings(AppLanguage.tr);
  }

  // App & Navigation
  String get appName => 'EkipChat';
  String get tabChats => isTr ? 'Sohbetler' : 'Chats';
  String get tabFeed => isTr ? 'Akış' : 'Feed';
  String get tabCalls => isTr ? 'Aramalar' : 'Calls';
  String get tabSupport => isTr ? 'Destek' : 'Support';
  String get tabSettings => isTr ? 'Ayarlar' : 'Settings';

  // Social Feed
  String get newPost => isTr ? 'Yeni Gönderi' : 'New Post';
  String get sharePost => isTr ? 'Paylaş' : 'Share';
  String get publicVisibility => isTr ? 'Herkese Açık' : 'Public';
  String get followersVisibility => isTr ? 'Takipçilerim' : 'Followers';
  String get closeFriendsVisibility =>
      isTr ? 'Yakın Arkadaşlarım' : 'Close Friends';
  String get follow => isTr ? 'Takip Et' : 'Follow';
  String get following => isTr ? 'Takiptesin' : 'Following';
  String get comments => isTr ? 'Yorumlar' : 'Comments';

  // Common Actions
  String get cancel => isTr ? 'İptal' : 'Cancel';
  String get save => isTr ? 'Kaydet' : 'Save';
  String get done => isTr ? 'Bitti' : 'Done';
  String get ok => isTr ? 'Tamam' : 'OK';
  String get delete => isTr ? 'Sil' : 'Delete';
  String get edit => isTr ? 'Düzenle' : 'Edit';
  String get copy => isTr ? 'Kopyala' : 'Copy';
  String get reply => isTr ? 'Yanıtla' : 'Reply';
  String get close => isTr ? 'Kapat' : 'Close';
  String get retry => isTr ? 'Tekrar Dene' : 'Retry';
  String get search => isTr ? 'Ara' : 'Search';
  String get create => isTr ? 'Oluştur' : 'Create';
  String get add => isTr ? 'Ekle' : 'Add';
  String get remove => isTr ? 'Çıkar' : 'Remove';
  String get back => isTr ? 'Geri' : 'Back';
  String get loading => isTr ? 'Yükleniyor...' : 'Loading...';
  String get errorTitle => isTr ? 'Hata' : 'Error';
  String get copied => isTr ? 'Panoya kopyalandı' : 'Copied to clipboard';

  // Auth & Setup
  String get welcomeSubtitle => isTr
      ? 'Uçtan uca şifreli sohbet, grup mesajlaşma, sesli ve görüntülü aramalar.'
      : 'End-to-end encrypted messaging, groups, voice and video calls.';
  String get signIn => isTr ? 'Giriş Yap' : 'Sign In';
  String get signUp => isTr ? 'Kayıt Ol' : 'Create Account';
  String get username => isTr ? 'Kullanıcı Adı' : 'Username';
  String get usernameHint => isTr ? 'ornek_kullanici' : 'john_doe';
  String get usernameRules => isTr
      ? '3-24 karakter, küçük harf, rakam, _ veya . kullanın'
      : '3-24 characters: lowercase letters, digits, _ or .';
  String get password => isTr ? 'Şifre' : 'Password';
  String get passwordConfirm => isTr ? 'Şifre (Tekrar)' : 'Confirm Password';
  String get passwordRules => isTr
      ? 'En az 6 karakter. Şifreniz E2EE anahtar kasanızı korur.'
      : 'At least 6 characters. Your password protects your E2EE key vault.';
  String get creatingKeys => isTr
      ? 'Uçtan uca şifreleme anahtarları oluşturuluyor...'
      : 'Generating end-to-end encryption keys...';
  String get unlockingVault => isTr
      ? 'Şifreli anahtar kasası açılıyor...'
      : 'Unlocking encrypted key vault...';
  String get serverSettings => isTr ? 'Sunucu Ayarları' : 'Server Settings';
  String get serverConfigRequired => isTr
      ? 'Başlamak için ücretsiz Supabase sunucu bilgilerinizi girin.'
      : 'Enter your free Supabase project details to get started.';
  String get supabaseUrlLabel => 'Supabase URL';
  String get supabaseAnonKeyLabel => 'Supabase Anon Key';
  String get turnOptionalHeader => isTr
      ? 'İsteğe Bağlı TURN Sunucusu (Ücretsiz)'
      : 'Optional Free TURN Server';
  String get turnUrlLabel => isTr ? 'TURN URL (ör. turn:openrelay.metered.ca:80)' : 'TURN URL';
  String get turnUsernameLabel => isTr ? 'TURN Kullanıcı Adı' : 'TURN Username';
  String get turnCredentialLabel => isTr ? 'TURN Şifresi' : 'TURN Credential';

  // Chats List & Creation
  String get noChatsTitle => isTr ? 'Henüz Sohbet Yok' : 'No Chats Yet';
  String get noChatsBody => isTr
      ? 'Sağ üstteki kalem simgesine dokunarak kullanıcı adı ile yeni bir şifreli sohbet veya grup başlatın.'
      : 'Tap the compose button at the top right to start an encrypted chat or group.';
  String get newChat => isTr ? 'Yeni Sohbet' : 'New Chat';
  String get newGroup => isTr ? 'Yeni Grup' : 'New Group';
  String get searchUsersHint =>
      isTr ? 'Kullanıcı adı ile ara...' : 'Search by username...';
  String get noUsersFound =>
      isTr ? 'Eşleşen kullanıcı bulunamadı' : 'No matching users found';
  String get groupName => isTr ? 'Grup Adı' : 'Group Name';
  String get groupDescription =>
      isTr ? 'Açıklama (İsteğe bağlı)' : 'Description (Optional)';
  String get selectMembers => isTr ? 'Üyeleri Seç' : 'Select Members';
  String get membersCount => isTr ? 'üye' : 'members';
  String get e2eeBanner => isTr
      ? 'Mesajlar ve aramalar uçtan uca şifrelidir. Sunucu dahil kimse okuyamaz.'
      : 'Messages and calls are end-to-end encrypted. No one outside this chat can read them.';
  String get encryptedMessagePreview => isTr ? 'Şifreli mesaj' : 'Encrypted message';
  String get photoPreview => isTr ? 'Fotoğraf' : 'Photo';
  String get filePreview => isTr ? 'Dosya' : 'File';
  String get audioPreview => isTr ? 'Sesli mesaj' : 'Voice message';
  String get callPreview => isTr ? 'Arama' : 'Call';
  String get deletedMessage =>
      isTr ? 'Bu mesaj silindi' : 'This message was deleted';
  String get deletedByAdminMessage => isTr
      ? 'Bu mesaj bir yönetici tarafından silindi'
      : 'This message was deleted by an admin';
  String get deleteForEveryone => isTr ? 'Herkesten Sil' : 'Delete for Everyone';
  String get deleteForMe => isTr ? 'Benden Sil' : 'Delete for Me';
  String get deletedForMeToast =>
      isTr ? 'Bu mesaj sizden silindi' : 'This message was deleted for you';
  String get undo => isTr ? 'Geri Al' : 'Undo';
  String get deleteChat => isTr ? 'Sohbeti Sil' : 'Delete Chat';
  String get deleteChatConfirm => isTr
      ? 'Bu sohbeti cihaz listenizden silmek istediğinize emin misiniz?'
      : 'Delete this conversation from your chat list?';
  String get forgotPassword => isTr ? 'Şifremi Unuttum' : 'Forgot Password';
  String get groupSettings => isTr ? 'Grup Ayarları' : 'Group Settings';
  String get muteNotifications => isTr ? 'Bildirimleri Sessize Al' : 'Mute Notifications';
  String get unmuteNotifications => isTr ? 'Bildirimlerin Sesini Aç' : 'Unmute Notifications';
  String get notificationsMuted => isTr ? 'Bildirimler Sessizde' : 'Notifications Muted';
  String get mute1Hour => isTr ? '1 Saat' : '1 Hour';
  String get mute8Hours => isTr ? '8 Saat' : '8 Hours';
  String get mute1Week => isTr ? '1 Hafta' : '1 Week';
  String get muteAlways => isTr ? 'Süresiz' : 'Always';
  String get deleteAccount => isTr ? 'Hesabımı Sil' : 'Delete My Account';
  String get editedTag => isTr ? 'düzenlendi' : 'edited';
  String get typingText => isTr ? 'yazıyor...' : 'typing...';
  String get onlineText => isTr ? 'çevrimiçi' : 'online';

  // Chat Room
  String get messagePlaceholder => isTr ? 'Şifreli mesaj...' : 'Encrypted message...';
  String get editingMessage => isTr ? 'Mesajı Düzenle' : 'Edit Message';
  String get replyingTo => isTr ? 'Yanıtlanan' : 'Replying to';
  String get sendPhotoGallery => isTr ? 'Fotoğraf Seç' : 'Choose Photo';
  String get takePhotoCamera => isTr ? 'Kamera ile Çek' : 'Take Photo';
  String get sendFile => isTr ? 'Dosya Gönder' : 'Send File';
  String get recordingAudio => isTr ? 'Ses kaydediliyor...' : 'Recording voice note...';
  String get downloadingDecrypting =>
      isTr ? 'İndiriliyor ve deşifre ediliyor...' : 'Downloading & decrypting...';
  String get uploadingEncrypting =>
      isTr ? 'Şifreleniyor ve yükleniyor...' : 'Encrypting & uploading...';
  String get signatureVerified =>
      isTr ? 'İmza doğrulandı' : 'Signature verified';
  String get signatureUnverified =>
      isTr ? 'İmza doğrulanamadı' : 'Unverified signature';
  String get reactionsTitle => isTr ? 'Tepkiler' : 'Reactions';
  String get tapToRemove => isTr ? 'Kaldırmak için dokun' : 'Tap to remove';
  String get chooseReaction => isTr ? 'Tepki Seç' : 'Choose Reaction';
  String get decryptionError =>
      isTr ? 'Mesaj çözülemedi (anahtar bekleniyor)' : 'Unable to decrypt (awaiting key)';

  // Group Management & Info
  String get chatInfo => isTr ? 'Sohbet Bilgisi' : 'Chat Info';
  String get groupInfo => isTr ? 'Grup Bilgisi' : 'Group Info';
  String get addMember => isTr ? 'Üye Ekle' : 'Add Member';
  String get leaveGroup => isTr ? 'Gruptan Ayrıl' : 'Leave Group';
  String get leaveGroupConfirm => isTr
      ? 'Bu gruptan ayrılmak istediğinize emin misiniz? Yeni mesajları göremezsiniz.'
      : 'Are you sure you want to leave this group? You will no longer receive messages.';
  String get removeMemberConfirm => isTr
      ? 'Bu üyeyi gruptan çıkarmak istiyor musunuz? Güvenlik için grup şifreleme anahtarı yenilenecek.'
      : 'Remove this member? The group encryption key will rotate automatically.';
  String get adminBadge => isTr ? 'Yönetici' : 'Admin';
  String get makeAdmin => isTr ? 'Yönetici Yap' : 'Make Admin';
  String get safetyNumbers => isTr ? 'Güvenlik Numarası (E2EE)' : 'Safety Number (E2EE)';
  String get safetyNumberDesc => isTr
      ? 'Karşı tarafla aynı 60 haneli güvenlik kodunu gördüğünüzü doğrulayarak ortadaki adam saldırılarına karşı emin olabilirsiniz.'
      : 'Verify that this 60-digit fingerprint matches on your contact\'s device.';
  String get editGroupDetails => isTr ? 'Grubu Düzenle' : 'Edit Group';

  // Calls (WebRTC)
  String get voiceCall => isTr ? 'Sesli Arama' : 'Voice Call';
  String get videoCall => isTr ? 'Görüntülü Arama' : 'Video Call';
  String get calling => isTr ? 'Aranıyor...' : 'Calling...';
  String get ringing => isTr ? 'Çalıyor...' : 'Ringing...';
  String get incomingCall => isTr ? 'Gelen Arama' : 'Incoming Call';
  String get incomingVideoCall => isTr ? 'Gelen Görüntülü Arama' : 'Incoming Video Call';
  String get incomingVoiceCall => isTr ? 'Gelen Sesli Arama' : 'Incoming Voice Call';
  String get accept => isTr ? 'Yanıtla' : 'Accept';
  String get decline => isTr ? 'Reddet' : 'Decline';
  String get endCall => isTr ? 'Bitir' : 'End';
  String get mute => isTr ? 'Sessiz' : 'Mute';
  String get unmute => isTr ? 'Sesi Aç' : 'Unmute';
  String get cameraOn => isTr ? 'Kamera Açık' : 'Camera On';
  String get cameraOff => isTr ? 'Kamera Kapalı' : 'Camera Off';
  String get speaker => isTr ? 'Hoparlör' : 'Speaker';
  String get switchCamera => isTr ? 'Çevir' : 'Flip';
  String get noCallsTitle => isTr ? 'Arama Geçmişi Boş' : 'No Call History';
  String get noCallsBody => isTr
      ? 'Sohbet ekranındaki telefon veya kamera simgesiyle uçtan uca şifreli sesli ve görüntülü arama başlatabilirsiniz.'
      : 'Start an encrypted voice or video call from any chat.';
  String get groupCallVideoLimitNote => isTr
      ? 'Grup aramasında 6 kişiye kadar görüntülü, 10 kişiye kadar sesli katılım desteklenir.'
      : 'Group calls support up to 6 video participants and up to 10 voice participants.';
  String get callEnded => isTr ? 'Arama sonlandı' : 'Call ended';
  String get callEndedBanner => isTr ? 'Arama sona erdi' : 'Call ended';
  String get callMissed => isTr ? 'Cevapsız arama' : 'Missed call';
  String get callDeclined => isTr ? 'Reddedildi' : 'Declined';
  String get callActive => isTr ? 'Bağlandı' : 'Connected';

  // Settings
  String get profileSection => isTr ? 'Profil' : 'Profile';
  String get displayName => isTr ? 'Görünen Ad' : 'Display Name';
  String get bio => isTr ? 'Hakkımda' : 'Bio';
  String get appearanceSection => isTr ? 'Görünüm ve Dil' : 'Appearance & Language';
  String get themeLabel => isTr ? 'Tema' : 'Theme';
  String get themeSystem => isTr ? 'Sistem' : 'System';
  String get themeLight => isTr ? 'Açık' : 'Light';
  String get themeDark => isTr ? 'Koyu' : 'Dark';
  String get languageLabel => isTr ? 'Dil' : 'Language';
  String get notificationsLabel => isTr ? 'Yerel Bildirimler' : 'Local Notifications';
  String get securitySection => isTr ? 'Uçtan Uca Şifreleme ve Güvenlik' : 'E2EE & Security';
  String get myKeyFingerprint => isTr ? 'Anahtar Parmak İzim' : 'My Key Fingerprint';
  String get changePassword => isTr ? 'Şifre Değiştir' : 'Change Password';
  String get currentPassword => isTr ? 'Mevcut Şifre' : 'Current Password';
  String get newPassword => isTr ? 'Yeni Şifre' : 'New Password';
  String get passwordChangedSuccess => isTr
      ? 'Şifreniz güncellendi ve şifreli anahtar kasanız yeniden mühürlendi.'
      : 'Password updated and key vault re-encrypted.';
  String get signOut => isTr ? 'Çıkış Yap' : 'Sign Out';
  String get signOutConfirm => isTr
      ? 'Oturumu kapatmak istediğinize emin misiniz? Tekrar girmek için kullanıcı adı ve şifreniz gerekecektir.'
      : 'Sign out of EkipChat? You will need your username and password to sign back in.';

  // External Links
  String get leavingAppTitle =>
      isTr ? 'Uygulamadan Ayrılıyorsunuz' : 'Leaving EkipChat';
  String get leavingAppWarning => isTr
      ? 'Uygulamadan ayrılıyorsunuz. EkipChat uygulama dışında gizliliğinizi taahhüt etmez.'
      : 'You are leaving the app. EkipChat does not guarantee your privacy outside the app.';
  String get openLinkAction => isTr ? 'Devam Et' : 'Continue';
  String get linkOpenFailed =>
      isTr ? 'Bağlantı açılamadı.' : 'Could not open the link.';

  // Errors
  String get tapForTechnicalDetails =>
      isTr ? 'Teknik detay için dokunun' : 'Tap for technical details';
  String get tapToHideDetails =>
      isTr ? 'Detayı gizlemek için dokunun' : 'Tap to hide details';

  // Support, Moderation & Shared UI
  String get supportAndModerationSection =>
      isTr ? 'Destek ve Moderasyon' : 'Support & Moderation';
  String get supportTicketsTitle =>
      isTr ? 'Destek & Ticket Sistemi' : 'Support & Tickets';
  String get modTicketPanelTitle =>
      isTr ? 'Mod Ticket Paneli' : 'Mod Ticket Panel';
  String get deleteAccountSubtitle => isTr
      ? 'Hesabınızı ve tüm verilerinizi kalıcı olarak siler'
      : 'Permanently deletes your account and all data';
  String get selectChatPrompt => isTr
      ? 'Sohbet seçin veya yeni bir mesaj başlatın.'
      : 'Select a chat or start a new message.';
  String get changePhoto => isTr ? 'Fotoğrafı Değiştir' : 'Change Photo';
  String get removePhoto => isTr ? 'Fotoğrafı Kaldır' : 'Remove Photo';
  String get blockUser => isTr ? 'Kişiyi Engelle' : 'Block User';
  String get unblockUser => isTr ? 'Engeli Kaldır' : 'Unblock User';

  String localizePushStatus(String raw) {
    final trimmed = raw.trim();
    if (isTr || trimmed.isEmpty) return trimmed;
    return switch (trimmed) {
      'Firebase yapılandırılmadı' => 'Firebase is not configured',
      'Android bildirim izni kapalı' => 'Android notification permission is off',
      'FCM token alınamadı (Play Services / internet)' =>
        'Could not fetch FCM token (Play Services / internet)',
      'Push servisi başlatılamadı (tekrar denenecek)' =>
        'Push service could not start (will retry)',
      'Bildirimler kapalı' => 'Notifications are off',
      'iOS arka plan bildirimi için Ana Ekrana Ekle gerekli' =>
        'Add to Home Screen is required for iOS background notifications',
      'Bu tarayıcı arka plan Web Push desteklemiyor' =>
        'This browser does not support background Web Push',
      'Tarayıcı bildirim izni engellendi' =>
        'Browser notification permission is blocked',
      'Arka plan bildirimi için bildirim iznini açın' =>
        'Enable notification permission for background alerts',
      'Web Push sunucu anahtarı hazır değil' =>
        'Web Push server key is not ready',
      'Web Push aboneliği oluşturulamadı' =>
        'Could not create Web Push subscription',
      'Web Push abonelik verisi geçersiz' =>
        'Web Push subscription data is invalid',
      'Web Push anahtarları doğrulanamadı' =>
        'Could not verify Web Push keys',
      'Web Push kaydı başarısız (tekrar deneyin)' =>
        'Web Push registration failed (please retry)',
      'Anlık arka plan bildirimi aktif (FCM)' =>
        'Instant background notifications active (FCM)',
      'Token kayıtlı — Android bildirim izni kapalı' =>
        'Token registered — Android notification permission is off',
      'Push kaydı başarısız (tekrar denenecek)' =>
        'Push registration failed (will retry)',
      'Push kaydı başarısız (tekrar deneyin)' =>
        'Push registration failed (please retry)',
      _ => trimmed,
    };
  }
}
