import 'package:ekip_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UserProfile memberNumber & registration hashtag', () {
    UserProfile makeProfile({int? memberNumber, String username = 'sefa'}) {
      return UserProfile(
        id: 'user-1',
        username: username,
        displayName: 'Sefa',
        bio: '',
        avatarColor: '#007AFF',
        memberNumber: memberNumber,
        identityDhPub: 'dh',
        identitySignPub: 'sign',
        lastSeenAt: DateTime(2026),
      );
    }

    test('formats sequential registration numbers as zero-padded hashtags', () {
      expect(makeProfile(memberNumber: 1).memberTag, equals('#001'));
      expect(makeProfile(memberNumber: 9).memberTag, equals('#009'));
      expect(makeProfile(memberNumber: 42).memberTag, equals('#042'));
      expect(makeProfile(memberNumber: 999).memberTag, equals('#999'));
      expect(makeProfile(memberNumber: 1000).memberTag, equals('#1000'));
    });

    test('returns null memberTag for null or non-positive numbers', () {
      expect(makeProfile(memberNumber: null).memberTag, isNull);
      expect(makeProfile(memberNumber: 0).memberTag, isNull);
      expect(makeProfile(memberNumber: -5).memberTag, isNull);
    });

    test('builds handleWithTag cleanly', () {
      expect(
        makeProfile(memberNumber: 1, username: 'sefa').handleWithTag,
        equals('@sefa · #001'),
      );
      expect(
        makeProfile(memberNumber: null, username: 'sefa').handleWithTag,
        equals('@sefa'),
      );
    });

    test('parses member_number from map and preserves it on copyWith', () {
      final parsed = UserProfile.fromMap({
        'id': 'u1',
        'username': 'SeFa',
        'display_name': 'Sefa',
        'member_number': 7,
      });
      expect(parsed.username, equals('sefa'));
      expect(parsed.memberNumber, equals(7));
      expect(parsed.memberTag, equals('#007'));

      final updated = parsed.copyWith(displayName: 'Sefa K.');
      expect(updated.displayName, equals('Sefa K.'));
      expect(updated.memberNumber, equals(7));
      expect(updated.memberTag, equals('#007'));

      final missingNum = UserProfile.fromMap({
        'id': 'u2',
        'username': 'ali',
      });
      expect(missingNum.memberNumber, isNull);
      expect(missingNum.memberTag, isNull);
    });
  });
}
