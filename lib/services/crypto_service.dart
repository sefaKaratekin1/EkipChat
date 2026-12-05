import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';

import '../models/models.dart';

/// Pure End-to-End Encryption (E2EE) Engine for EkipChat.
///
/// Primitives:
/// - Identity Key Exchange: X25519
/// - Identity Message Authentication: Ed25519
/// - Key Derivation: PBKDF2-HMAC-SHA256 (for password auth & zero-knowledge key vault)
///                   HKDF-SHA256 (for per-message keys & wrapped epoch keys)
/// - Authenticated Encryption: AES-256-GCM (256-bit key, 96-bit random nonce, 128-bit tag)
class CryptoService {
  CryptoService._();

  static final X25519 _x25519 = X25519();
  static final Ed25519 _ed25519 = Ed25519();
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final Random _secureRandom = Random.secure();

  static const int vaultKdfIterations = 120000;
  static const int authKdfIterations = 100000;

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  static String normalizeUsername(String username) =>
      username.trim().toLowerCase();

  /// Maps normalized username to an internal auth identifier without ever requiring real email.
  static String internalAuthEmail(String username) =>
      '${normalizeUsername(username)}@ekipchat.internal';

  /// Derives a domain-separated authentication secret from the user's password.
  /// Never equals the Key Encryption Key (KEK), so the server cannot unwrap the key vault.
  static Future<String> deriveAuthPassword({
    required String username,
    required String password,
  }) async {
    final normalized = normalizeUsername(username);
    final authSalt = crypto_pkg.sha256
        .convert(utf8.encode('ekipchat:auth-salt:v1:$normalized'))
        .bytes;
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: authKdfIterations,
      bits: 256,
    );
    final derived = await pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: authSalt,
    );
    final bytes = await derived.extractBytes();
    return base64UrlEncode(bytes);
  }

  /// Derives the local Key Encryption Key (KEK) from password + per-user random vault_salt.
  static Future<SecretKey> deriveVaultKey({
    required String password,
    required Uint8List vaultSalt,
    int iterations = vaultKdfIterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: vaultSalt,
    );
  }

  /// Generates fresh X25519 + Ed25519 identity key pairs on device.
  static Future<PrivateKeyBundle> generateIdentityKeys() async {
    final dhPair = await _x25519.newKeyPair();
    final dhPub = await dhPair.extractPublicKey();
    final dhPriv = await dhPair.extractPrivateKeyBytes();

    final signPair = await _ed25519.newKeyPair();
    final signPub = await signPair.extractPublicKey();
    final signPriv = await signPair.extractPrivateKeyBytes();

    return PrivateKeyBundle(
      dhPrivateKey: Uint8List.fromList(dhPriv),
      dhPublicKey: Uint8List.fromList(dhPub.bytes),
      signPrivateKey: Uint8List.fromList(signPriv),
      signPublicKey: Uint8List.fromList(signPub.bytes),
    );
  }

  /// Encrypts the user's PrivateKeyBundle with their password-derived KEK.
  static Future<({String encryptedBundle, String nonce})> encryptKeyVault({
    required PrivateKeyBundle bundle,
    required String password,
    required Uint8List vaultSalt,
    int iterations = vaultKdfIterations,
  }) async {
    final kek = await deriveVaultKey(
      password: password,
      vaultSalt: vaultSalt,
      iterations: iterations,
    );
    final nonce = randomBytes(12);
    final plaintext = utf8.encode(jsonEncode(bundle.toJson()));
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: kek,
      nonce: nonce,
      aad: utf8.encode('ekipchat:vault:v1'),
    );
    final combined = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
    return (
      encryptedBundle: base64Encode(combined),
      nonce: base64Encode(nonce),
    );
  }

  /// Decrypts the user's PrivateKeyBundle using their password + vault_salt.
  static Future<PrivateKeyBundle> decryptKeyVault({
    required String encryptedBundleB64,
    required String nonceB64,
    required String password,
    required Uint8List vaultSalt,
    int iterations = vaultKdfIterations,
  }) async {
    final kek = await deriveVaultKey(
      password: password,
      vaultSalt: vaultSalt,
      iterations: iterations,
    );
    final raw = base64Decode(encryptedBundleB64);
    final nonce = base64Decode(nonceB64);
    if (raw.length < 16) {
      throw StateError('Invalid encrypted key vault payload');
    }
    final box = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: nonce,
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    final plaintext = await _aesGcm.decrypt(
      box,
      secretKey: kek,
      aad: utf8.encode('ekipchat:vault:v1'),
    );
    final json = jsonDecode(utf8.decode(plaintext)) as Map<String, dynamic>;
    return PrivateKeyBundle.fromJson(json);
  }

  static Future<SimpleKeyPairData> _toX25519KeyPair(
      PrivateKeyBundle bundle) async {
    return SimpleKeyPairData(
      bundle.dhPrivateKey,
      publicKey: SimplePublicKey(bundle.dhPublicKey, type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
  }

  static Future<SimpleKeyPairData> _toEd25519KeyPair(
      PrivateKeyBundle bundle) async {
    return SimpleKeyPairData(
      bundle.signPrivateKey,
      publicKey: SimplePublicKey(bundle.signPublicKey, type: KeyPairType.ed25519),
      type: KeyPairType.ed25519,
    );
  }

  /// Wraps a 32-byte conversation epoch key for a specific recipient using X25519 + HKDF + AES-GCM.
  static Future<({String encryptedEpochKey, String nonce})> wrapEpochKey({
    required Uint8List epochKey,
    required PrivateKeyBundle myBundle,
    required String recipientDhPubB64,
    required String conversationId,
    required int epoch,
  }) async {
    final myPair = await _toX25519KeyPair(myBundle);
    final remotePub = SimplePublicKey(
      base64Decode(recipientDhPubB64),
      type: KeyPairType.x25519,
    );
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: myPair,
      remotePublicKey: remotePub,
    );
    final wrapSalt = utf8.encode('ekipchat:wrap:$conversationId:$epoch');
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: wrapSalt,
      info: utf8.encode('ekipchat:epoch-wrap:v1'),
    );
    final nonce = randomBytes(12);
    final box = await _aesGcm.encrypt(
      epochKey,
      secretKey: wrappingKey,
      nonce: nonce,
      aad: utf8.encode('$conversationId:$epoch'),
    );
    final combined = Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
    return (
      encryptedEpochKey: base64Encode(combined),
      nonce: base64Encode(nonce),
    );
  }

  /// Unwraps a 32-byte conversation epoch key sent by `senderDhPubB64`.
  static Future<Uint8List> unwrapEpochKey({
    required String encryptedEpochKeyB64,
    required String nonceB64,
    required PrivateKeyBundle myBundle,
    required String senderDhPubB64,
    required String conversationId,
    required int epoch,
  }) async {
    final myPair = await _toX25519KeyPair(myBundle);
    final senderPub = SimplePublicKey(
      base64Decode(senderDhPubB64),
      type: KeyPairType.x25519,
    );
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: myPair,
      remotePublicKey: senderPub,
    );
    final wrapSalt = utf8.encode('ekipchat:wrap:$conversationId:$epoch');
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: wrapSalt,
      info: utf8.encode('ekipchat:epoch-wrap:v1'),
    );
    final raw = base64Decode(encryptedEpochKeyB64);
    final nonce = base64Decode(nonceB64);
    if (raw.length < 16) {
      throw StateError('Invalid wrapped epoch key');
    }
    final box = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: nonce,
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    final clear = await _aesGcm.decrypt(
      box,
      secretKey: wrappingKey,
      aad: utf8.encode('$conversationId:$epoch'),
    );
    return Uint8List.fromList(clear);
  }

  /// Encrypts & signs a message payload using per-message HKDF + AES-256-GCM + Ed25519.
  static Future<
      ({
        String ciphertext,
        String nonce,
        String msgSalt,
        String signature,
      })> encryptAndSignMessage({
    required DecryptedPayload payload,
    required Uint8List epochKey,
    required PrivateKeyBundle myBundle,
    required String conversationId,
    required String senderId,
    required int epoch,
  }) async {
    final msgSaltBytes = randomBytes(16);
    final msgKey = await _hkdf.deriveKey(
      secretKey: SecretKey(epochKey),
      nonce: msgSaltBytes,
      info: utf8.encode('ekipchat:msg:v1:$conversationId:$epoch'),
    );
    final nonceBytes = randomBytes(12);
    final aad = utf8.encode('$conversationId:$epoch:$senderId');
    final plaintext = utf8.encode(jsonEncode(payload.toJson()));
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: msgKey,
      nonce: nonceBytes,
      aad: aad,
    );
    final ciphertextB64 =
        base64Encode(Uint8List.fromList([...box.cipherText, ...box.mac.bytes]));
    final nonceB64 = base64Encode(nonceBytes);
    final msgSaltB64 = base64Encode(msgSaltBytes);

    final signKeyPair = await _toEd25519KeyPair(myBundle);
    final sigInput =
        utf8.encode('$conversationId|$epoch|$senderId|$ciphertextB64|$nonceB64|$msgSaltB64');
    final sig = await _ed25519.sign(sigInput, keyPair: signKeyPair);

    return (
      ciphertext: ciphertextB64,
      nonce: nonceB64,
      msgSalt: msgSaltB64,
      signature: base64Encode(sig.bytes),
    );
  }

  /// Verifies Ed25519 signature (if sender public key is available) and decrypts message payload.
  static Future<({DecryptedPayload payload, bool signatureVerified})>
      decryptAndVerifyMessage({
    required ChatMessage message,
    required Uint8List epochKey,
    String? senderSignPubB64,
  }) async {
    var verified = false;
    if (senderSignPubB64 != null &&
        senderSignPubB64.isNotEmpty &&
        message.signature.isNotEmpty) {
      try {
        final sigBytes = base64Decode(message.signature);
        final pubBytes = base64Decode(senderSignPubB64);
        if (sigBytes.length == 64 && pubBytes.length == 32) {
          final sigInput = utf8.encode(
            '${message.conversationId}|${message.epoch}|${message.senderId}|'
            '${message.ciphertext}|${message.nonce}|${message.msgSalt}',
          );
          verified = await _ed25519.verify(
            sigInput,
            signature: Signature(
              sigBytes,
              publicKey: SimplePublicKey(
                pubBytes,
                type: KeyPairType.ed25519,
              ),
            ),
          );
        }
      } catch (_) {
        verified = false;
      }
    }

    final msgSaltBytes = base64Decode(message.msgSalt);
    final msgKey = await _hkdf.deriveKey(
      secretKey: SecretKey(epochKey),
      nonce: msgSaltBytes,
      info: utf8.encode(
        'ekipchat:msg:v1:${message.conversationId}:${message.epoch}',
      ),
    );
    final raw = base64Decode(message.ciphertext);
    final nonceBytes = base64Decode(message.nonce);
    if (raw.length < 16) {
      throw StateError('Malformed message ciphertext');
    }
    final box = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: nonceBytes,
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    final aad = utf8.encode(
      '${message.conversationId}:${message.epoch}:${message.senderId}',
    );
    final clear = await _aesGcm.decrypt(box, secretKey: msgKey, aad: aad);
    final map = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    return (
      payload: DecryptedPayload.fromJson(map),
      signatureVerified: verified,
    );
  }

  /// Encrypts binary attachment/image/voice bytes with a fresh 256-bit key before upload.
  static Future<
      ({
        Uint8List encryptedBytes,
        String fileKeyB64,
        String fileNonceB64,
      })> encryptMediaBytes(Uint8List plainBytes) async {
    final fileKey = randomBytes(32);
    final fileNonce = randomBytes(12);
    final box = await _aesGcm.encrypt(
      plainBytes,
      secretKey: SecretKey(fileKey),
      nonce: fileNonce,
      aad: utf8.encode('ekipchat:media:v1'),
    );
    return (
      encryptedBytes: Uint8List.fromList([...box.cipherText, ...box.mac.bytes]),
      fileKeyB64: base64Encode(fileKey),
      fileNonceB64: base64Encode(fileNonce),
    );
  }

  /// Decrypts binary attachment/image/voice bytes downloaded from storage.
  static Future<Uint8List> decryptMediaBytes({
    required Uint8List encryptedBytes,
    required String fileKeyB64,
    required String fileNonceB64,
  }) async {
    if (encryptedBytes.length < 16) {
      throw StateError('Malformed media ciphertext');
    }
    final box = SecretBox(
      encryptedBytes.sublist(0, encryptedBytes.length - 16),
      nonce: base64Decode(fileNonceB64),
      mac: Mac(encryptedBytes.sublist(encryptedBytes.length - 16)),
    );
    final clear = await _aesGcm.decrypt(
      box,
      secretKey: SecretKey(base64Decode(fileKeyB64)),
      aad: utf8.encode('ekipchat:media:v1'),
    );
    return Uint8List.fromList(clear);
  }

  /// Encrypts an emoji reaction under the conversation epoch key using HKDF + AES-256-GCM.
  static Future<({String ciphertext, String nonce, String msgSalt})>
      encryptReaction({
    required String emoji,
    required Uint8List epochKey,
    required String conversationId,
    required String messageId,
    required String userId,
    required int epoch,
  }) async {
    final msgSaltBytes = randomBytes(16);
    final reactionKey = await _hkdf.deriveKey(
      secretKey: SecretKey(epochKey),
      nonce: msgSaltBytes,
      info: utf8.encode('ekipchat:reaction:v1:$conversationId:$epoch'),
    );
    final nonceBytes = randomBytes(12);
    final aad = utf8.encode('$conversationId:$messageId:$userId:$epoch');
    final plaintext = utf8.encode(jsonEncode({'emoji': emoji}));
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: reactionKey,
      nonce: nonceBytes,
      aad: aad,
    );
    return (
      ciphertext:
          base64Encode(Uint8List.fromList([...box.cipherText, ...box.mac.bytes])),
      nonce: base64Encode(nonceBytes),
      msgSalt: base64Encode(msgSaltBytes),
    );
  }

  /// Decrypts an emoji reaction encrypted by [encryptReaction].
  static Future<String> decryptReaction({
    required String ciphertextB64,
    required String nonceB64,
    required String msgSaltB64,
    required Uint8List epochKey,
    required String conversationId,
    required String messageId,
    required String userId,
    required int epoch,
  }) async {
    final msgSaltBytes = base64Decode(msgSaltB64);
    final reactionKey = await _hkdf.deriveKey(
      secretKey: SecretKey(epochKey),
      nonce: msgSaltBytes,
      info: utf8.encode('ekipchat:reaction:v1:$conversationId:$epoch'),
    );
    final raw = base64Decode(ciphertextB64);
    final nonceBytes = base64Decode(nonceB64);
    if (raw.length < 16) {
      throw StateError('Malformed reaction ciphertext');
    }
    final box = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: nonceBytes,
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    final aad = utf8.encode('$conversationId:$messageId:$userId:$epoch');
    final clear = await _aesGcm.decrypt(box, secretKey: reactionKey, aad: aad);
    final map = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    final emoji = (map['emoji'] as String? ?? '').trim();
    if (emoji.isEmpty) {
      throw StateError('Empty emoji reaction');
    }
    return emoji;
  }

  /// Computes a 60-digit human-verifiable safety number between two profiles
  /// (sorted canonically so both users see the exact same 60-digit code).
  static String computePairwiseSafetyNumber(UserProfile a, UserProfile b) {
    final entries = [
      '${a.id}|${a.identityDhPub}|${a.identitySignPub}',
      '${b.id}|${b.identityDhPub}|${b.identitySignPub}',
    ]..sort();
    var digest = crypto_pkg.sha256
        .convert(utf8.encode('ekipchat:safety:v1:${entries[0]}::${entries[1]}'))
        .bytes;
    for (var round = 0; round < 5; round++) {
      digest = crypto_pkg.sha256.convert(digest).bytes;
    }
    return _format60Digits(digest);
  }

  /// Computes a personal 30-digit key fingerprint for the user's own identity keys.
  static String computePersonalFingerprint({
    required String dhPubB64,
    required String signPubB64,
  }) {
    final digest = crypto_pkg.sha256
        .convert(utf8.encode('ekipchat:self:v1:$dhPubB64:$signPubB64'))
        .bytes;
    final digits = _format60Digits(digest);
    return digits.substring(0, 35); // 6 blocks of 5 digits
  }

  static String _format60Digits(List<int> seed) {
    final buffer = StringBuffer();
    var state = List<int>.from(seed);
    for (var group = 0; group < 12; group++) {
      if (group > 0) {
        buffer.write(group % 4 == 0 ? '\n' : ' ');
      }
      state = crypto_pkg.sha256.convert([...state, group]).bytes;
      final val = ((state[0] << 24) |
              (state[1] << 16) |
              (state[2] << 8) |
              state[3]) &
          0x7FFFFFFF;
      buffer.write((val % 100000).toString().padLeft(5, '0'));
    }
    return buffer.toString();
  }
}
