import 'package:ekip_chat/data/schools_data.dart';
import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/feed_audio_controller.dart';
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

    test('formats follower and close-friends new post notifications accurately', () {
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'public',
          isFollowingAuthor: true,
        ),
        equals('Sefa yeni bir gönderi paylaştı'),
      );
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'followers',
          isFollowingAuthor: true,
        ),
        equals('Sefa yeni bir gönderi paylaştı'),
      );
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'public',
          isFollowingAuthor: false,
        ),
        isNull,
      );
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'close_friends',
          isFollowingAuthor: false,
        ),
        equals('Sefa bir yakın arkadaşlar gönderisi paylaştı'),
      );
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'close_friends',
          isFollowingAuthor: true,
        ),
        equals('Sefa bir yakın arkadaşlar gönderisi paylaştı'),
      );
      expect(
        FeedService.formatNewPostNotification(
          actorName: 'Sefa',
          visibility: 'unknown',
          isFollowingAuthor: true,
        ),
        isNull,
      );
    });
  });

  group('FeedAudioController viewport visibility', () {
    test('detects visible card inside viewport and rejects nav-bar/offscreen cards', () {
      const vpTop = 104.0;
      const vpBottom = 760.0;

      expect(
        FeedAudioController.isCardSufficientlyVisible(
          cardTop: 140.0,
          cardHeight: 500.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        isTrue,
      );

      // Only 16px peeking below nav bar (vpTop 104) after scrolling past -> false
      expect(
        FeedAudioController.visibleOverlap(
          cardTop: -380.0,
          cardHeight: 500.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        equals(16.0),
      );
      expect(
        FeedAudioController.isCardSufficientlyVisible(
          cardTop: -380.0,
          cardHeight: 500.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        isFalse,
      );

      // Completely scrolled off top or bottom -> 0 overlap & false
      expect(
        FeedAudioController.visibleOverlap(
          cardTop: -550.0,
          cardHeight: 500.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        equals(0.0),
      );
      expect(
        FeedAudioController.isCardSufficientlyVisible(
          cardTop: 800.0,
          cardHeight: 500.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        isFalse,
      );

      // Compact card (160px) uses 35% threshold = 56px
      expect(
        FeedAudioController.isCardSufficientlyVisible(
          cardTop: vpBottom - 60.0,
          cardHeight: 160.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        isTrue,
      );
      expect(
        FeedAudioController.isCardSufficientlyVisible(
          cardTop: vpBottom - 50.0,
          cardHeight: 160.0,
          viewportTop: vpTop,
          viewportBottom: vpBottom,
        ),
        isFalse,
      );
    });

    test('pickBestVisiblePostId prefers compact top/bottom edge posts and respects pins', () {
      const vpTop = 100.0;
      const vpBottom = 860.0;
      const topPost = (id: 'top-music', top: 120.0, height: 160.0);
      const photoPost = (id: 'photo-music', top: 292.0, height: 520.0);

      // 1. At top of feed (scrollPixels <= 36), compact top post wins over taller photo post.
      expect(
        FeedAudioController.pickBestVisiblePostId(
          candidates: const [topPost, photoPost],
          viewportTop: vpTop,
          viewportBottom: vpBottom,
          scrollPixels: 0.0,
          maxScrollExtent: 900.0,
        ),
        equals('top-music'),
      );

      // 2. Scrolled mid-feed where top post is mostly off-screen, photo post wins.
      expect(
        FeedAudioController.pickBestVisiblePostId(
          candidates: const [
            (id: 'top-music', top: -40.0, height: 160.0),
            (id: 'photo-music', top: 132.0, height: 520.0),
          ],
          viewportTop: vpTop,
          viewportBottom: vpBottom,
          scrollPixels: 160.0,
          maxScrollExtent: 900.0,
        ),
        equals('photo-music'),
      );

      // 3. Pinned top post stays active mid-scroll while still sufficiently visible,
      // and releases once scrolled out of view.
      expect(
        FeedAudioController.pickBestVisiblePostId(
          candidates: const [topPost, photoPost],
          viewportTop: vpTop,
          viewportBottom: vpBottom,
          scrollPixels: 160.0,
          maxScrollExtent: 900.0,
          pinnedPostId: 'top-music',
        ),
        equals('top-music'),
      );
      expect(
        FeedAudioController.pickBestVisiblePostId(
          candidates: const [
            (id: 'top-music', top: -80.0, height: 160.0),
            (id: 'photo-music', top: 132.0, height: 520.0),
          ],
          viewportTop: vpTop,
          viewportBottom: vpBottom,
          scrollPixels: 240.0,
          maxScrollExtent: 900.0,
          pinnedPostId: 'top-music',
        ),
        equals('photo-music'),
      );

      // 4. At bottom of feed, compact bottom post wins over tall post above it.
      expect(
        FeedAudioController.pickBestVisiblePostId(
          candidates: const [
            (id: 'photo-above', top: 120.0, height: 520.0),
            (id: 'bottom-music', top: 652.0, height: 160.0),
          ],
          viewportTop: vpTop,
          viewportBottom: vpBottom,
          scrollPixels: 900.0,
          maxScrollExtent: 900.0,
        ),
        equals('bottom-music'),
      );
    });
  });

  group('SchoolsData and video/school FeedPost metadata', () {
    test('contains DBFL, TOBB and schools across Osmaniye, Adana, and Hatay', () {
      expect(SchoolsData.isValidCode(SchoolsData.dbflCode), isTrue);
      expect(SchoolsData.isValidCode(SchoolsData.tobbCode), isTrue);
      expect(SchoolsData.shortLabel(SchoolsData.dbflCode), equals('DBFL'));
      expect(SchoolsData.shortLabel(SchoolsData.tobbCode), equals('TOBB'));
      expect(SchoolsData.filter(city: 'Osmaniye').length, greaterThan(15));
      expect(SchoolsData.filter(city: 'Adana').length, greaterThan(20));
      expect(SchoolsData.filter(city: 'Hatay').length, greaterThan(20));
      expect(SchoolsData.isValidCode('nonexistent_school'), isFalse);
    });

    test('parses school-scoped encrypted video posts with thumbnail metadata', () {
      final post = FeedPost.fromMap({
        'id': 'vid-1',
        'author_id': 'u-1',
        'visibility': 'public',
        'school_scope': 'school',
        'school_code': SchoolsData.dbflCode,
        'media_type': 'video',
        'body': 'Okul bahçesinden kısa video',
        'drive_file_id': 'gdrive:vid123',
        'media_key': 'vk1',
        'media_nonce': 'vn1',
        'media_mime': 'video/mp4',
        'thumb_drive_file_id': 'gdrive:thumb123',
        'thumb_media_key': 'tk1',
        'thumb_media_nonce': 'tn1',
        'media_duration_ms': 18500,
        'encryption_version': 1,
        'created_at': '2026-12-18T18:00:00Z',
        'updated_at': '2026-12-18T18:00:00Z',
      });

      expect(post.isSchoolOnly, isTrue);
      expect(post.schoolCode, equals(SchoolsData.dbflCode));
      expect(post.isVideo, isTrue);
      expect(post.hasImage, isFalse);
      expect(post.hasMedia, isTrue);
      expect(post.hasThumbnail, isTrue);
      expect(post.thumbnailItem?.driveFileId, equals('gdrive:thumb123'));
      expect(post.mediaDurationMs, equals(18500));
    });
  });

  group('v1.0.40 quotes, reports, review queue, mentions, hashtags & profile stats', () {
    test('parses quoted_post_id, hashtags, mentioned_user_ids, and moderation fields', () {
      final post = FeedPost.fromMap({
        'id': 'p-quote',
        'author_id': 'u-2',
        'visibility': 'public',
        'body': '@sefa harika fikir #ekipchat #okul',
        'quoted_post_id': 'p-orig',
        'hashtags': ['ekipchat', 'okul'],
        'mentioned_user_ids': ['u-1'],
        'moderation_status': 'under_review',
        'report_count': 4,
        'created_at': '2026-12-26T12:00:00Z',
        'updated_at': '2026-12-26T12:05:00Z',
      });

      expect(post.isQuotePost, isTrue);
      expect(post.quotedPostId, equals('p-orig'));
      expect(post.hashtags, equals(['ekipchat', 'okul']));
      expect(post.mentionedUserIds, equals(['u-1']));
      expect(post.isUnderReview, isTrue);
      expect(post.reportCount, equals(4));

      final approved = post.copyWith(
        moderationStatus: 'approved',
        reportCount: 0,
      );
      expect(approved.isUnderReview, isFalse);
      expect(approved.reportCount, equals(0));
    });

    test('parses FeedReportReason, FeedPostReport, FeedReportResult, and ProfileSocialStats', () {
      expect(FeedReportReason.fromDb('spam'), equals(FeedReportReason.spam));
      expect(
        FeedReportReason.fromDb('harassment'),
        equals(FeedReportReason.harassment),
      );
      expect(
        FeedReportReason.fromDb('unknown_reason'),
        equals(FeedReportReason.other),
      );
      expect(
        FeedReportReason.inappropriate.localizedLabel(false),
        equals('Inappropriate Content'),
      );

      final report = FeedPostReport.fromMap({
        'id': 'rep-1',
        'post_id': 'p-1',
        'reporter_id': 'u-3',
        'reason': 'spam',
        'details': 'Tekrarlayan gönderi',
        'status': 'open',
        'created_at': '2026-12-26T12:10:00Z',
        'profiles': {
          'id': 'u-3',
          'username': 'osman',
          'display_name': 'Osman',
        },
      });
      expect(report.reason, equals(FeedReportReason.spam));
      expect(report.details, equals('Tekrarlayan gönderi'));
      expect(report.reporter?.username, equals('osman'));

      final firstReport = FeedReportResult.fromMap({
        'report_count': 1,
        'moved_to_review': false,
        'moderation_status': 'active',
      });
      expect(firstReport.reportCount, equals(1));
      expect(firstReport.movedToReview, isFalse);
      expect(firstReport.moderationStatus, equals('active'));

      final result = FeedReportResult.fromMap({
        'report_count': 3,
        'moved_to_review': true,
        'moderation_status': 'under_review',
      });
      expect(result.reportCount, equals(3));
      expect(result.movedToReview, isTrue);
      expect(result.moderationStatus, equals('under_review'));

      final stats = ProfileSocialStats.fromMap({
        'post_count': 12,
        'follower_count': 34,
        'following_count': 18,
      });
      expect(stats.postCount, equals(12));
      expect(stats.followerCount, equals(34));
      expect(stats.followingCount, equals(18));
    });

    test('formats repost, feed mention, and moderator removal notifications', () {
      expect(
        FeedService.formatRepostNotification('Sefa'),
        equals('Sefa postunuzu yeniden paylaştı'),
      );
      expect(
        FeedService.formatMentionNotification('Osman'),
        equals('Osman Akışta sizden bahsetti'),
      );
      expect(
        FeedService.formatModRemovalNotification(
          mediaType: 'video',
          modName: 'Afsin',
        ),
        equals(
          'Videonuz uygulama içi standartlara uymadığı için akıştan şikayetler üzerine Afsin tarafından kaldırıldı',
        ),
      );
      expect(
        FeedService.formatModRemovalNotification(
          mediaType: 'image',
          modName: 'Sefa',
        ),
        equals(
          'Fotoğrafınız uygulama içi standartlara uymadığı için akıştan şikayetler üzerine Sefa tarafından kaldırıldı',
        ),
      );
      expect(
        FeedService.formatModRemovalNotification(
          mediaType: 'text',
          modName: 'Osman',
        ),
        equals(
          'Gönderiniz uygulama içi standartlara uymadığı için akıştan şikayetler üzerine Osman tarafından kaldırıldı',
        ),
      );
    });
  });
}
