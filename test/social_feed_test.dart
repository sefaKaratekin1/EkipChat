import 'package:ekip_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Social feed models, 3-tier visibility & encrypted photo posts', () {
    test('maps PostVisibility values accurately', () {
      expect(PostVisibility.public.dbValue, equals('public'));
      expect(PostVisibility.followers.dbValue, equals('followers'));
      expect(PostVisibility.closeFriends.dbValue, equals('close_friends'));

      expect(PostVisibility.fromDb('public'), equals(PostVisibility.public));
      expect(
        PostVisibility.fromDb('followers'),
        equals(PostVisibility.followers),
      );
      expect(
        PostVisibility.fromDb('close_friends'),
        equals(PostVisibility.closeFriends),
      );
      expect(PostVisibility.fromDb('invalid'), equals(PostVisibility.public));
    });

    test('parses FeedPost with author, likes, comments, hasImage, and copyWith', () {
      final post = FeedPost.fromMap(
        {
          'id': 'p-1',
          'author_id': 'u-1',
          'visibility': 'close_friends',
          'media_type': 'text',
          'body': 'Sadece yakın arkadaşlara özel not!',
          'created_at': '2026-12-16T12:00:00Z',
          'updated_at': '2026-12-16T12:00:00Z',
          'profiles': {
            'id': 'u-1',
            'username': 'sefa',
            'display_name': 'Sefa',
            'member_number': 1,
            'is_moderator': true,
          },
          'feed_likes': [
            {'user_id': 'u-1'},
            {'user_id': 'u-2'},
          ],
          'feed_comments': [
            {'id': 'c-1'},
          ],
        },
        myUserId: 'u-2',
      );

      expect(post.visibility, equals(PostVisibility.closeFriends));
      expect(post.hasImage, isFalse);
      expect(post.body, equals('Sadece yakın arkadaşlara özel not!'));
      expect(post.author?.username, equals('sefa'));
      expect(post.author?.isModerator, isTrue);
      expect(post.likeCount, equals(2));
      expect(post.likedByMe, isTrue);
      expect(post.commentCount, equals(1));

      final photoPost = FeedPost.fromMap(
        {
          'id': 'p-2',
          'author_id': 'u-1',
          'visibility': 'public',
          'media_type': 'image',
          'body': '',
          'drive_file_id': 'gdrive:abc123',
          'media_key': 'k1',
          'media_nonce': 'n1',
          'media_mime': 'image/jpeg',
          'encryption_version': 1,
          'created_at': '2026-12-16T13:00:00Z',
          'updated_at': '2026-12-16T13:00:00Z',
        },
      );
      expect(photoPost.hasImage, isTrue);
      expect(photoPost.driveFileId, equals('gdrive:abc123'));

      final unliked = post.copyWith(likedByMe: false, likeCount: 1);
      expect(unliked.likedByMe, isFalse);
      expect(unliked.likeCount, equals(1));
      expect(unliked.visibility, equals(PostVisibility.closeFriends));
    });

    test('parses FeedComment cleanly', () {
      final comment = FeedComment.fromMap({
        'id': 'cm-1',
        'post_id': 'p-1',
        'author_id': 'u-3',
        'body': 'Harika olmuş!',
        'created_at': '2026-12-16T12:05:00Z',
        'profiles': {
          'id': 'u-3',
          'username': 'osman',
          'display_name': 'Osman',
        },
      });

      expect(comment.id, equals('cm-1'));
      expect(comment.postId, equals('p-1'));
      expect(comment.body, equals('Harika olmuş!'));
      expect(comment.author?.username, equals('osman'));
    });
  });
}
