import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import '../theme/hig_theme.dart';
import 'crypto_service.dart';
import 'device_id_service.dart';
import 'image_metadata_stripper.dart';
import 'push_service.dart';
import 'secure_key_store.dart';

class AuthExceptionFriendly implements Exception {
  final String message;
  const AuthExceptionFriendly(this.message);

  @override
  String toString() => message;
}

class AuthService extends ChangeNotifier {
  AuthService();

  SupabaseClient get _client => Supabase.instance.client;

  UserProfile? _currentProfile;
  PrivateKeyBundle? _identityBundle;
  bool _isBusy = false;
  String? _statusMessage;

  UserProfile? get currentProfile => _currentProfile;
  PrivateKeyBundle? get identityBundle => _identityBundle;
  bool get isAuthenticated =>
      _currentProfile != null && _identityBundle != null;
  bool get isBusy => _isBusy;
  String? get statusMessage => _statusMessage;

  static final RegExp usernameRegex = RegExp(r'^[a-z0-9_.]{3,24}$');
  static const int maxAvatarBytes = 5 * 1024 * 1024;
  static const String publicProfileColumns =
      'id, username, display_name, bio, avatar_color, avatar_url, '
      'member_number, is_moderator, school_code, is_private, identity_dh_pub, identity_sign_pub, last_seen_at, created_at';

  String _pickRandomAvatarColor() {
    const list = HigTheme.avatarPaletteHex;
    return list[Random.secure().nextInt(list.length)];
  }

  /// Attempts to restore an existing authenticated session and locally cached Keychain bundle.
  Future<bool> tryRestoreSession() async {
    final session = _client.auth.currentSession;
    final user = _client.auth.currentUser;
    if (session == null || user == null) return false;

    final bundle = await SecureKeyStore.loadIdentityBundle(user.id);
    if (bundle == null) {
      // Session exists, but private keys are not on device -> require password unlock
      await _client.auth.signOut();
      return false;
    }

    try {
      final profileRow = await _client
          .from('profiles')
          .select(publicProfileColumns)
          .eq('id', user.id)
          .maybeSingle();
      if (profileRow == null) {
        await signOut();
        return false;
      }
      _currentProfile = UserProfile.fromMap(profileRow);
      _identityBundle = bundle;
      await _touchLastSeen();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Registers a brand-new account using username + password + school.
  Future<void> signUpWithUsername({
    required String username,
    required String password,
    required String schoolCode,
    required String creatingKeysLabel,
  }) =>
      _createEncryptedAccount(
        username: username,
        password: password,
        schoolCode: schoolCode,
        creatingKeysLabel: creatingKeysLabel,
      );

  /// Registers a Web account using a moderator-approved one-time invite code.
  Future<void> signUpWithWebInvite({
    required String inviteCode,
    required String username,
    required String password,
    required String schoolCode,
    required String creatingKeysLabel,
  }) =>
      _createEncryptedAccount(
        username: username,
        password: password,
        schoolCode: schoolCode,
        creatingKeysLabel: creatingKeysLabel,
        inviteCode: inviteCode,
      );

  Future<void> _createEncryptedAccount({
    required String username,
    required String password,
    required String schoolCode,
    required String creatingKeysLabel,
    String? inviteCode,
  }) async {
    final normalized = CryptoService.normalizeUsername(username);
    if (!usernameRegex.hasMatch(normalized)) {
      throw const AuthExceptionFriendly(
        'Kullanıcı adı 3-24 karakter olmalı; yalnızca küçük harf, rakam, "_" ve "." içerebilir.',
      );
    }
    if (password.length < 6) {
      throw const AuthExceptionFriendly(
        'Şifre en az 6 karakter olmalıdır.',
      );
    }
    final cleanSchool = schoolCode.trim().toLowerCase();
    if (cleanSchool.isEmpty) {
      throw const AuthExceptionFriendly('Lütfen okulunuzu seçin.');
    }
    final cleanInvite = inviteCode?.trim().toUpperCase();
    if (inviteCode != null && (cleanInvite == null || cleanInvite.isEmpty)) {
      throw const AuthExceptionFriendly('Geçerli bir davet kodu girin.');
    }

    _isBusy = true;
    _statusMessage = creatingKeysLabel;
    notifyListeners();

    try {
      if (cleanInvite != null) {
        final inviteOk = await _client.rpc<bool>(
          'validate_web_invite',
          params: {'p_code': cleanInvite, 'p_username': normalized},
        );
        if (inviteOk != true) {
          throw const AuthExceptionFriendly(
            'Davet kodu geçersiz, süresi dolmuş veya bu kullanıcı adına tanımlı değil.',
          );
        }
      }

      final available = await _client.rpc<bool>(
        'is_username_available',
        params: {'p_username': normalized},
      );
      if (available != true) {
        throw const AuthExceptionFriendly(
          'Bu kullanıcı adı zaten alınmış. Başka bir kullanıcı adı seçin.',
        );
      }

      final deviceId = await DeviceIdService.getDeviceId();
      if (cleanInvite == null) {
        // Enforce 1 account created per device before creating auth.users record
        final canRegister = await _client.rpc<bool>(
          'can_register_device',
          params: {'p_device_id': deviceId},
        );
        if (canRegister != true) {
          throw const AuthExceptionFriendly(
            'Bu cihazda daha önce bir hesap oluşturulmuş. Her cihazdan yalnızca 1 hesap açılabilir.',
          );
        }
      }

      final authPassword = await CryptoService.deriveAuthPassword(
        username: normalized,
        password: password,
      );
      final internalEmail = CryptoService.internalAuthEmail(normalized);

      final authRes = await _client.auth.signUp(
        email: internalEmail,
        password: authPassword,
      );
      final user = authRes.user;
      if (user == null) {
        throw const AuthExceptionFriendly('Hesap oluşturulamadı.');
      }
      if (authRes.session == null) {
        throw const AuthExceptionFriendly(
          'Supabase Auth ayarlarında "Confirm email" kapalı olmalıdır. Lütfen Supabase Dashboard -> Auth -> Providers -> Email altından kapatın.',
        );
      }

      // Generate E2EE X25519 + Ed25519 identity keys on-device
      final bundle = await CryptoService.generateIdentityKeys();
      final vaultSalt = CryptoService.randomBytes(16);
      final vault = await CryptoService.encryptKeyVault(
        bundle: bundle,
        password: password,
        vaultSalt: vaultSalt,
      );
      final avatarColor = _pickRandomAvatarColor();

      final profileData = {
        'id': user.id,
        'username': normalized,
        'display_name': normalized,
        'bio': '',
        'avatar_color': avatarColor,
        'school_code': cleanSchool,
        'device_id': deviceId,
        'identity_dh_pub': bundle.dhPublicB64,
        'identity_sign_pub': bundle.signPublicB64,
        'vault_salt': base64Encode(vaultSalt),
      };

      await _client.from('profiles').insert(profileData);
      await _client.from('user_key_vaults').insert({
        'user_id': user.id,
        'encrypted_bundle': vault.encryptedBundle,
        'nonce': vault.nonce,
        'kdf_iterations': CryptoService.vaultKdfIterations,
        'version': 1,
      });

      if (cleanInvite != null) {
        await _client.rpc<bool>(
          'consume_web_invite',
          params: {'p_code': cleanInvite},
        );
      }

      await SecureKeyStore.saveIdentityBundle(user.id, bundle);

      final insertedProfile = await _client
          .from('profiles')
          .select(publicProfileColumns)
          .eq('id', user.id)
          .single();
      _currentProfile = UserProfile.fromMap(insertedProfile);
      _identityBundle = bundle;
    } on AuthException catch (e) {
      throw AuthExceptionFriendly(_mapSupabaseAuthError(e.message));
    } on PostgrestException catch (e) {
      if (e.code == '23505' &&
          e.message.toLowerCase().contains('device_id')) {
        try {
          await _client.auth.signOut();
        } catch (_) {}
        throw const AuthExceptionFriendly(
          'Bu cihazda daha önce bir hesap oluşturulmuş. Her cihazdan yalnızca 1 hesap açılabilir.',
        );
      }
      throw AuthExceptionFriendly(e.message);
    } finally {
      _isBusy = false;
      _statusMessage = null;
      notifyListeners();
    }
  }

  /// One-time school assignment for existing users whose `school_code` is null.
  Future<void> setInitialSchool(String schoolCode) async {
    final profile = _currentProfile;
    if (profile == null) {
      throw const AuthExceptionFriendly('Oturum açık değil.');
    }
    final cleanSchool = schoolCode.trim().toLowerCase();
    if (cleanSchool.isEmpty) {
      throw const AuthExceptionFriendly('Lütfen bir okul seçin.');
    }
    final updated = await _client
        .from('profiles')
        .update({'school_code': cleanSchool})
        .eq('id', profile.id)
        .select(publicProfileColumns)
        .single();
    _currentProfile = UserProfile.fromMap(updated);
    notifyListeners();
  }

  /// Moderator-only helper to fix any user's school selection.
  Future<void> modSetUserSchool({
    required String userId,
    required String schoolCode,
  }) async {
    final cleanSchool = schoolCode.trim().toLowerCase();
    final updatedCode = await _client.rpc<String>(
      'mod_set_user_school',
      params: {
        'p_user_id': userId,
        'p_school_code': cleanSchool,
      },
    );
    if (_currentProfile?.id == userId) {
      _currentProfile = _currentProfile!.copyWith(schoolCode: updatedCode);
      notifyListeners();
    }
  }

  /// Signs in with username + password and unlocks the zero-knowledge E2EE key vault.
  Future<void> signInWithUsername({
    required String username,
    required String password,
    required String unlockingLabel,
  }) async {
    final normalized = CryptoService.normalizeUsername(username);
    if (!usernameRegex.hasMatch(normalized)) {
      throw const AuthExceptionFriendly('Geçerli bir kullanıcı adı girin.');
    }
    if (password.isEmpty) {
      throw const AuthExceptionFriendly('Şifrenizi girin.');
    }

    _isBusy = true;
    _statusMessage = unlockingLabel;
    notifyListeners();

    try {
      final authPassword = await CryptoService.deriveAuthPassword(
        username: normalized,
        password: password,
      );
      final internalEmail = CryptoService.internalAuthEmail(normalized);

      final authRes = await _client.auth.signInWithPassword(
        email: internalEmail,
        password: authPassword,
      );
      final user = authRes.user;
      if (user == null) {
        throw const AuthExceptionFriendly('Kullanıcı adı veya şifre hatalı.');
      }

      final profileRow = await _client
          .from('profiles')
          .select(publicProfileColumns)
          .eq('id', user.id)
          .single();
      final vaultRow = await _client
          .from('user_key_vaults')
          .select()
          .eq('user_id', user.id)
          .single();
      final vaultSaltB64 = await _client.rpc<String?>('get_my_vault_salt');
      if (vaultSaltB64 == null || vaultSaltB64.isEmpty) {
        throw const AuthExceptionFriendly(
          'Anahtar kasası tuzu bulunamadı.',
        );
      }

      final vaultSalt = base64Decode(vaultSaltB64);
      final bundle = await CryptoService.decryptKeyVault(
        encryptedBundleB64: vaultRow['encrypted_bundle'] as String,
        nonceB64: vaultRow['nonce'] as String,
        password: password,
        vaultSalt: Uint8List.fromList(vaultSalt),
        iterations: (vaultRow['kdf_iterations'] as num?)?.toInt() ??
            CryptoService.vaultKdfIterations,
      );

      await SecureKeyStore.saveIdentityBundle(user.id, bundle);
      _currentProfile = UserProfile.fromMap(profileRow);
      _identityBundle = bundle;
      await _touchLastSeen();
    } on AuthException catch (e) {
      throw AuthExceptionFriendly(_mapSupabaseAuthError(e.message));
    } on PostgrestException catch (e) {
      throw AuthExceptionFriendly(e.message);
    } catch (e) {
      if (e is AuthExceptionFriendly) rethrow;
      throw const AuthExceptionFriendly(
        'Kullanıcı adı, şifre veya şifreli anahtar kasası doğrulanamadı.',
      );
    } finally {
      _isBusy = false;
      _statusMessage = null;
      notifyListeners();
    }
  }

  /// Uploads a new profile photo to Supabase `avatars` bucket and returns its public URL.
  Future<String> uploadAvatar(Uint8List imageBytes) async {
    final profile = _currentProfile;
    if (profile == null) {
      throw const AuthExceptionFriendly('Oturum açık değil.');
    }
    final cleanBytes = ImageMetadataStripper.strip(imageBytes);
    if (cleanBytes.isEmpty || cleanBytes.length > maxAvatarBytes) {
      throw const AuthExceptionFriendly(
        'Profil fotoğrafı boş olamaz ve 5 MB sınırını aşamaz.',
      );
    }

    final filePath =
        '${profile.id}/avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';
    try {
      await _client.storage.from('avatars').uploadBinary(
            filePath,
            cleanBytes,
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              upsert: true,
            ),
          );
    } on StorageException catch (e) {
      if (e.statusCode == '404' ||
          e.message.toLowerCase().contains('bucket not found')) {
        throw const AuthExceptionFriendly(
          'Supabase Storage içinde "avatars" bucket bulunamadı. Lütfen Supabase SQL Editor\'de 002_updates_and_avatars.sql dosyasını çalıştırın.',
        );
      }
      throw AuthExceptionFriendly(e.message);
    }

    final publicUrl = _client.storage.from('avatars').getPublicUrl(filePath);
    await _client.from('profiles').update({
      'avatar_url': publicUrl,
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', profile.id);

    _currentProfile = profile.copyWith(
      avatarUrl: publicUrl,
      lastSeenAt: DateTime.now(),
    );
    notifyListeners();
    return publicUrl;
  }

  /// Updates user's display name, bio, avatar color, or clears avatar photo.
  Future<void> updateProfile({
    required String displayName,
    required String bio,
    required String avatarColor,
    bool clearAvatar = false,
  }) async {
    final profile = _currentProfile;
    if (profile == null) return;

    final trimmedName = displayName.trim();
    if (trimmedName.isEmpty) {
      throw const AuthExceptionFriendly('Görünen ad boş olamaz.');
    }

    final updates = <String, dynamic>{
      'display_name': trimmedName,
      'bio': bio.trim(),
      'avatar_color': avatarColor,
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (clearAvatar) {
      updates['avatar_url'] = null;
    }

    await _client.from('profiles').update(updates).eq('id', profile.id);

    _currentProfile = profile.copyWith(
      displayName: trimmedName,
      bio: bio.trim(),
      avatarColor: avatarColor,
      clearAvatar: clearAvatar,
      lastSeenAt: DateTime.now(),
    );
    notifyListeners();
  }

  /// Switches the current user's account privacy between Private and Public.
  /// When switching to Public, pending follow requests are auto-accepted server-side.
  Future<void> setAccountPrivacy(bool isPrivate) async {
    final profile = _currentProfile;
    if (profile == null) return;
    await _client.rpc(
      'set_account_privacy',
      params: {'p_is_private': isPrivate},
    );
    _currentProfile = profile.copyWith(isPrivate: isPrivate);
    notifyListeners();
  }

  /// Verifies current password, updates Supabase auth password, and re-encrypts the E2EE key vault.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final profile = _currentProfile;
    final bundle = _identityBundle;
    if (profile == null || bundle == null) {
      throw const AuthExceptionFriendly('Oturum açık değil.');
    }
    if (profile.username.toLowerCase() == 'embarko_judge') {
      throw const AuthExceptionFriendly(
        'Demo hesabının şifresi değiştirilemez.',
      );
    }
    if (newPassword.length < 6) {
      throw const AuthExceptionFriendly('Yeni şifre en az 6 karakter olmalı.');
    }

    // Verify current password by decrypting vault
    final vaultSaltB64 = await _client.rpc<String?>('get_my_vault_salt');
    if (vaultSaltB64 == null || vaultSaltB64.isEmpty) {
      throw const AuthExceptionFriendly('Anahtar kasası tuzu alınamadı.');
    }
    final vaultRow = await _client
        .from('user_key_vaults')
        .select()
        .eq('user_id', profile.id)
        .single();

    final oldSalt = base64Decode(vaultSaltB64);
    try {
      await CryptoService.decryptKeyVault(
        encryptedBundleB64: vaultRow['encrypted_bundle'] as String,
        nonceB64: vaultRow['nonce'] as String,
        password: currentPassword,
        vaultSalt: Uint8List.fromList(oldSalt),
        iterations: (vaultRow['kdf_iterations'] as num?)?.toInt() ??
            CryptoService.vaultKdfIterations,
      );
    } catch (_) {
      throw const AuthExceptionFriendly('Mevcut şifreniz yanlış.');
    }

    // Re-seal vault with a fresh salt + new password
    final newSalt = CryptoService.randomBytes(16);
    final newVault = await CryptoService.encryptKeyVault(
      bundle: bundle,
      password: newPassword,
      vaultSalt: newSalt,
    );
    final newAuthPassword = await CryptoService.deriveAuthPassword(
      username: profile.username,
      password: newPassword,
    );

    await _client.auth.updateUser(UserAttributes(password: newAuthPassword));
    await _client.from('profiles').update({
      'vault_salt': base64Encode(newSalt),
    }).eq('id', profile.id);
    await _client.from('user_key_vaults').update({
      'encrypted_bundle': newVault.encryptedBundle,
      'nonce': newVault.nonce,
      'kdf_iterations': CryptoService.vaultKdfIterations,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('user_id', profile.id);
  }

  /// Resets an account password using a moderator-issued single-use account-bound code,
  /// rotates the E2EE identity bundle + key vault, and signs the user in.
  Future<void> resetPasswordWithModCode({
    required String username,
    required String resetCode,
    required String newPassword,
    required String creatingKeysLabel,
    required String unlockingLabel,
  }) async {
    final normalized = CryptoService.normalizeUsername(username);
    if (!usernameRegex.hasMatch(normalized)) {
      throw const AuthExceptionFriendly('Geçerli bir kullanıcı adı girin.');
    }
    final cleanCode = resetCode.trim().toUpperCase();
    if (!RegExp(r'^RST-[A-Z0-9]{8}$').hasMatch(cleanCode)) {
      throw const AuthExceptionFriendly(
        'Geçerli bir moderatör sıfırlama kodu girin (ör. RST-XXXXXXXX).',
      );
    }
    if (newPassword.length < 6) {
      throw const AuthExceptionFriendly('Yeni şifre en az 6 karakter olmalı.');
    }

    _isBusy = true;
    _statusMessage = creatingKeysLabel;
    notifyListeners();

    try {
      final newBundle = await CryptoService.generateIdentityKeys();
      final vaultSalt = CryptoService.randomBytes(16);
      final sealedVault = await CryptoService.encryptKeyVault(
        bundle: newBundle,
        password: newPassword,
        vaultSalt: vaultSalt,
      );
      final newAuthPassword = await CryptoService.deriveAuthPassword(
        username: normalized,
        password: newPassword,
      );

      final response = await _client.functions.invoke(
        'reset-password-with-code',
        body: {
          'username': normalized,
          'resetCode': cleanCode,
          'newAuthPassword': newAuthPassword,
          'identityDhPub': base64Encode(newBundle.dhPublicKey),
          'identitySignPub': base64Encode(newBundle.signPublicKey),
          'vaultSalt': base64Encode(vaultSalt),
          'encryptedBundle': sealedVault.encryptedBundle,
          'nonce': sealedVault.nonce,
          'kdfIterations': CryptoService.vaultKdfIterations,
        },
      );

      if (response.status >= 400) {
        throw AuthExceptionFriendly(
          _extractFunctionError(response.data, 'Şifre sıfırlanamadı.'),
        );
      }

      _isBusy = false;
      _statusMessage = null;

      await signInWithUsername(
        username: normalized,
        password: newPassword,
        unlockingLabel: unlockingLabel,
      );
    } on FunctionException catch (e) {
      throw AuthExceptionFriendly(
        _extractFunctionError(e.details, 'Şifre sıfırlanamadı.'),
      );
    } finally {
      _isBusy = false;
      _statusMessage = null;
      notifyListeners();
    }
  }

  /// Permanently deletes the signed-in user's account after verifying current password.
  Future<void> deleteMyAccount({required String currentPassword}) async {
    final profile = _currentProfile;
    if (profile == null) {
      throw const AuthExceptionFriendly('Oturum açık değil.');
    }
    if (currentPassword.isEmpty) {
      throw const AuthExceptionFriendly('Mevcut şifrenizi girin.');
    }

    final authPassword = await CryptoService.deriveAuthPassword(
      username: profile.username,
      password: currentPassword,
    );

    try {
      final response = await _client.functions.invoke(
        'delete-my-account',
        body: {'authPassword': authPassword},
      );
      if (response.status >= 400) {
        throw AuthExceptionFriendly(
          _extractFunctionError(response.data, 'Hesap silinemedi.'),
        );
      }
    } on FunctionException catch (e) {
      throw AuthExceptionFriendly(
        _extractFunctionError(e.details, 'Hesap silinemedi.'),
      );
    }

    await PushService.clearTokenOnSignOut();
    await SecureKeyStore.clearAll();
    try {
      await _client.auth.signOut();
    } catch (_) {}
    _currentProfile = null;
    _identityBundle = null;
    notifyListeners();
  }

  /// Returns active eAuth OAuth 2.0 applications connected to this account.
  Future<List<Map<String, dynamic>>> getConnectedOAuthApps() async {
    final res = await _client.rpc<dynamic>('get_my_connected_oauth_apps');
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Revokes an eAuth OAuth 2.0 application grant and all its active tokens.
  Future<void> revokeConnectedOAuthApp(String clientId) async {
    await _client.rpc<bool>(
      'revoke_oauth_grant',
      params: {'p_client_id': clientId},
    );
  }

  String _extractFunctionError(dynamic data, String fallback) {
    if (data is Map && data['error'] is String) {
      final msg = (data['error'] as String).trim();
      if (msg.isNotEmpty) return msg;
    }
    if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map && decoded['error'] is String) {
          return decoded['error'] as String;
        }
      } catch (_) {}
      return data.trim();
    }
    return fallback;
  }

  Future<void> _touchLastSeen() async {
    final profile = _currentProfile;
    if (profile == null) return;
    try {
      await _client.from('profiles').update({
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', profile.id);
    } catch (_) {}
  }

  Future<void> signOut() async {
    await PushService.clearTokenOnSignOut();
    await SecureKeyStore.clearAll();
    try {
      await _client.auth.signOut();
    } catch (_) {}
    _currentProfile = null;
    _identityBundle = null;
    notifyListeners();
  }

  String _mapSupabaseAuthError(String msg) {
    final lower = msg.toLowerCase();
    if (lower.contains('invalid login credentials')) {
      return 'Kullanıcı adı veya şifre hatalı.';
    }
    if (lower.contains('already registered') || lower.contains('user already')) {
      return 'Bu kullanıcı adı zaten kayıtlı.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Supabase Dashboard -> Auth -> Providers -> Email içinden "Confirm email" seçeneğini kapatın.';
    }
    return msg;
  }
}
