import 'dart:convert';

import 'package:ekip_chat/config/app_config.dart';
import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/chat_service.dart';
import 'package:ekip_chat/services/crypto_service.dart';
import 'package:ekip_chat/widgets/message_bubble.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Security hardening regression tests', () {
    test('ChatService.sanitizeSearchQuery strips PostgREST filter injection chars', () {
      expect(ChatService.sanitizeSearchQuery('ali_veli.1'), 'ali_veli.1');
      expect(ChatService.sanitizeSearchQuery('Ömer Şahin'), 'ömer şahin');
      expect(
        ChatService.sanitizeSearchQuery('a,username.eq.admin,b'),
        'ausername.eq.adminb',
      );
      expect(
        ChatService.sanitizeSearchQuery('test)%*(or)\\'),
        'testor',
      );
    });

    test('MessageBubble.sanitizeFileName prevents path traversal and control chars', () {
      expect(MessageBubble.sanitizeFileName('rapor.pdf'), 'rapor.pdf');
      expect(MessageBubble.sanitizeFileName('../secret.txt'), '__secret.txt');
      expect(
        MessageBubble.sanitizeFileName('../../etc/passwd'),
        '____etc_passwd',
      );
      expect(MessageBubble.sanitizeFileName('..'), 'dosya');
      expect(MessageBubble.sanitizeFileName('...'), 'dosya');
      expect(MessageBubble.sanitizeFileName('a\x00b\nc.txt'), 'abc.txt');
      expect(MessageBubble.sanitizeFileName(null), 'dosya');
    });

    test('AppConfig.saveBackendConfig rejects invalid URLs and forbidden keys', () async {
      await expectLater(
        AppConfig.saveBackendConfig(
          url: 'http://insecure.supabase.co',
          anonKey: 'sb_publishable_12345678901234567890',
        ),
        throwsArgumentError,
      );
      await expectLater(
        AppConfig.saveBackendConfig(
          url: 'https://valid.supabase.co',
          anonKey: 'sb_secret_12345678901234567890',
        ),
        throwsArgumentError,
      );
    });

    test('CryptoService marks forged or malformed Ed25519 signature as unverified', () async {
      final alice = await CryptoService.generateIdentityKeys();
      final mallory = await CryptoService.generateIdentityKeys();
      final epochKey = CryptoService.randomBytes(32);

      final sealed = await CryptoService.encryptAndSignMessage(
        payload: const DecryptedPayload(text: 'Sahte imza testi'),
        epochKey: epochKey,
        myBundle: mallory,
        conversationId: 'conv-sec',
        senderId: 'alice-id',
        epoch: 1,
      );

      final wireMsg = ChatMessage(
        id: 'm-1',
        conversationId: 'conv-sec',
        senderId: 'alice-id',
        epoch: 1,
        messageType: 'text',
        ciphertext: sealed.ciphertext,
        nonce: sealed.nonce,
        msgSalt: sealed.msgSalt,
        signature: sealed.signature,
        replyToId: null,
        editedAt: null,
        isDeleted: false,
        createdAt: DateTime.now(),
      );

      final wrongSigner = await CryptoService.decryptAndVerifyMessage(
        message: wireMsg,
        epochKey: epochKey,
        senderSignPubB64: alice.signPublicB64,
      );
      expect(wrongSigner.signatureVerified, isFalse);
      expect(wrongSigner.payload.text, 'Sahte imza testi');

      final malformedSig = await CryptoService.decryptAndVerifyMessage(
        message: wireMsg.copyWith(signature: base64Encode([1, 2, 3])),
        epochKey: epochKey,
        senderSignPubB64: alice.signPublicB64,
      );
      expect(malformedSig.signatureVerified, isFalse);
    });
  });
}