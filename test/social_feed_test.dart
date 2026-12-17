import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/feed_service.dart';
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

    test('parses multi-photo media_items carousel and PostMusic metadata', () {
      final carouselPost = FeedPost.fromMap({
        'id': 'p-3',
        'author_id': 'u-1',
        'visibility': 'public',
        'media_type': 'image',
        'body': 'İki fotoğraflı ve müzikli gönderi',
        'media_items': [
          {
            'drive_file_id': 'gdrive:img1',
            'media_key': 'k1',
            'media_nonce': 'n1',
            'media_mime': 'image/jpeg',
          },
          {
            'drive_file_id': 'gdrive:img2',
            'media_key': 'k2',
            'media_nonce': 'n2',
            'media_mime': 'image/png',
          },
        ],
        'music_track_id': '6773420730',
        'music_title': 'Kayıp Kalp',
        'music_artist': 'BLOK3',
        'music_artwork_url': 'https://example.com/art.jpg',
        'music_preview_url': 'https://audio-ssl.itunes.apple.com/sample.m4a',
        'music_start_ms': 5000,
        'music_duration_ms': 15000,
        'created_at': '2026-12-17T12:00:00Z',
        'updated_at': '2026-12-17T12:00:00Z',
      });

      expect(carouselPost.hasImage, isTrue);
      expect(carouselPost.mediaItems.length, equals(2));
      expect(carouselPost.mediaItems[1].driveFileId, equals('gdrive:img2'));
      expect(carouselPost.hasMusic, isTrue);
      expect(carouselPost.music?.title, equals('Kayıp Kalp'));
      expect(carouselPost.music?.startMs, equals(5000));
      expect(carouselPost.music?.endMs, equals(20000));
    });

    test('parses FeedComment replies, likes, and copyWith cleanly', () {
      final comment = FeedComment.fromMap(
        {
          'id': 'cm-2',
          'post_id': 'p-1',
          'author_id': 'u-3',
          'parent_comment_id': 'cm-1',
          'body': '@sefa Kesinlikle harika!',
          'created_at': '2026-12-17T12:05:00Z',
          'profiles': {
            'id': 'u-3',
            'username': 'osman',
            'display_name': 'Osman',
          },
          'feed_comment_likes': [
            {'user_id': 'u-1'},
            {'user_id': 'u-2'},
          ],
        },
        myUserId: 'u-2',
      );

      expect(comment.id, equals('cm-2'));
      expect(comment.parentCommentId, equals('cm-1'));
      expect(comment.likeCount, equals(2));
      expect(comment.likedByMe, isTrue);

      final toggled = comment.copyWith(likedByMe: false, likeCount: 1);
      expect(toggled.likedByMe, isFalse);
      expect(toggled.likeCount, equals(1));
      expect(toggled.parentCommentId, equals('cm-1'));
    });

    test('formats social notification snippets cleanly with whitespace collapse and ellipsis', () {
      expect(
        FeedService.formatSocialNotificationSnippet('  Selam\n  nasılsın   kanka?  '),
        equals('Selam nasılsın kanka?'),
      );
      final longText = 'A' * 90;
      final formatted =
          FeedService.formatSocialNotificationSnippet(longText, maxLen: 20);
      expect(formatted.length, equals(20));
      expect(formatted.endsWith('…'), isTrue);
    });
  });
}
