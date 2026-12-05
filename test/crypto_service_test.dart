import 'dart:convert';
import 'dart:typed_data';

import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/crypto_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CryptoService E2EE tests', () {
    test('username normalization and internal email mapping', () {
      expect(CryptoService.normalizeUsername('  Ali_Veli.1 '), 'ali_veli.1');
      expect(
        CryptoService.internalAuthEmail(' Ali_Veli.1 '),
        'ali_veli.1@ekipchat.internal',
      );
    });

    test('auth password derivation is domain-separated from vault key', () async {
      const user = 'ahmet';
      const pass = 'gizliSifre123';
      final salt = CryptoService.randomBytes(16);

      final authPass = await CryptoService.deriveAuthPassword(
        username: user,
        password: pass,
      );
      final vaultKey = await CryptoService.deriveVaultKey(
        password: pass,
        vaultSalt: salt,
        iterations: 1000,
      );
      final vaultBytes = base64UrlEncode(await vaultKey.extractBytes());
      expect(authPass, isNot(equals(vaultBytes)));
    });

    test('zero-knowledge key vault roundtrip and wrong password rejection', () async {
      final bundle = await CryptoService.generateIdentityKeys();
      final salt = CryptoService.randomBytes(16);

      final sealed = await CryptoService.encryptKeyVault(
        bundle: bundle,
        password: 'DogruPassword!',
        vaultSalt: salt,
        iterations: 1000,
      );

      final restored = await CryptoService.decryptKeyVault(
        encryptedBundleB64: sealed.encryptedBundle,
        nonceB64: sealed.nonce,
        password: 'DogruPassword!',
        vaultSalt: salt,
        iterations: 1000,
      );

      expect(restored.dhPublicB64, bundle.dhPublicB64);
      expect(restored.signPublicB64, bundle.signPublicB64);

      expect(
        () => CryptoService.decryptKeyVault(
          encryptedBundleB64: sealed.encryptedBundle,
          nonceB64: sealed.nonce,
          password: 'YanlisPassword!',
          vaultSalt: salt,
          iterations: 1000,
        ),
        throwsA(anything),
      );
    });

    test('epoch key wrapping, message encryption, Ed25519 signature, and tamper check', () async {
      final alice = await CryptoService.generateIdentityKeys();
      final bob = await CryptoService.generateIdentityKeys();
      final epochKey = CryptoService.randomBytes(32);
      const convId = 'conv-123';

      final wrappedForBob = await CryptoService.wrapEpochKey(
        epochKey: epochKey,
        myBundle: alice,
        recipientDhPubB64: bob.dhPublicB64,
        conversationId: convId,
        epoch: 1,
      );

      final unwrappedByBob = await CryptoService.unwrapEpochKey(
        encryptedEpochKeyB64: wrappedForBob.encryptedEpochKey,
        nonceB64: wrappedForBob.nonce,
        myBundle: bob,
        senderDhPubB64: alice.dhPublicB64,
        conversationId: convId,
        epoch: 1,
      );
      expect(unwrappedByBob, equals(epochKey));

      const payload = DecryptedPayload(text: 'Merhaba uçtan uca!');
      final sealedMsg = await CryptoService.encryptAndSignMessage(
        payload: payload,
        epochKey: epochKey,
        myBundle: alice,
        conversationId: convId,
        senderId: 'alice-id',
        epoch: 1,
      );

      final wireMsg = ChatMessage(
        id: 'msg-1',
        conversationId: convId,
        senderId: 'alice-id',
        epoch: 1,
        messageType: 'text',
        ciphertext: sealedMsg.ciphertext,
        nonce: sealedMsg.nonce,
        msgSalt: sealedMsg.msgSalt,
        signature: sealedMsg.signature,
        replyToId: null,
        editedAt: null,
        isDeleted: false,
        createdAt: DateTime.now(),
      );

      final decrypted = await CryptoService.decryptAndVerifyMessage(
        message: wireMsg,
        epochKey: unwrappedByBob,
        senderSignPubB64: alice.signPublicB64,
      );
      expect(decrypted.signatureVerified, isTrue);
      expect(decrypted.payload.text, 'Merhaba uçtan uca!');

      // Tampering with ciphertext must fail authentication
      final tamperedBytes = base64Decode(wireMsg.ciphertext);
      tamperedBytes[0] ^= 0xFF;
      final tamperedMsg = wireMsg.copyWith(
        ciphertext: base64Encode(tamperedBytes),
      );
      expect(
        () => CryptoService.decryptAndVerifyMessage(
          message: tamperedMsg,
          epochKey: unwrappedByBob,
          senderSignPubB64: alice.signPublicB64,
        ),
        throwsA(anything),
      );
    });

    test('encrypted media bytes roundtrip', () async {
      final original = Uint8List.fromList([10, 20, 30, 40, 50, 99, 128, 255]);
      final enc = await CryptoService.encryptMediaBytes(original);
      expect(enc.encryptedBytes, isNot(equals(original)));

      final dec = await CryptoService.decryptMediaBytes(
        encryptedBytes: enc.encryptedBytes,
        fileKeyB64: enc.fileKeyB64,
        fileNonceB64: enc.fileNonceB64,
      );
      expect(dec, equals(original));
    });

    test('pairwise safety numbers are canonical and symmetric', () async {
      final aBundle = await CryptoService.generateIdentityKeys();
      final bBundle = await CryptoService.generateIdentityKeys();
      final a = UserProfile(
        id: 'u-1',
        username: 'alice',
        displayName: 'Alice',
        bio: '',
        avatarColor: '#007AFF',
        identityDhPub: aBundle.dhPublicB64,
        identitySignPub: aBundle.signPublicB64,
        lastSeenAt: DateTime.now(),
      );
      final b = UserProfile(
        id: 'u-2',
        username: 'bob',
        displayName: 'Bob',
        bio: '',
        avatarColor: '#34C759',
        identityDhPub: bBundle.dhPublicB64,
        identitySignPub: bBundle.signPublicB64,
        lastSeenAt: DateTime.now(),
      );

      final fpAB = CryptoService.computePairwiseSafetyNumber(a, b);
      final fpBA = CryptoService.computePairwiseSafetyNumber(b, a);
      expect(fpAB, equals(fpBA));
      expect(fpAB.replaceAll(RegExp(r'\s+'), '').length, 60);
    });

    test('E2EE emoji reaction roundtrip and AAD binding', () async {
      final epochKey = CryptoService.randomBytes(32);
      final sealed = await CryptoService.encryptReaction(
        emoji: '❤️',
        epochKey: epochKey,
        conversationId: 'conv-1',
        messageId: 'msg-1',
        userId: 'user-1',
        epoch: 1,
      );

      final plain = await CryptoService.decryptReaction(
        ciphertextB64: sealed.ciphertext,
        nonceB64: sealed.nonce,
        msgSaltB64: sealed.msgSalt,
        epochKey: epochKey,
        conversationId: 'conv-1',
        messageId: 'msg-1',
        userId: 'user-1',
        epoch: 1,
      );
      expect(plain, equals('❤️'));

      expect(
        () => CryptoService.decryptReaction(
          ciphertextB64: sealed.ciphertext,
          nonceB64: sealed.nonce,
          msgSaltB64: sealed.msgSalt,
          epochKey: epochKey,
          conversationId: 'conv-1',
          messageId: 'msg-2',
          userId: 'user-1',
          epoch: 1,
        ),
        throwsA(anything),
      );
    });
  });
}
