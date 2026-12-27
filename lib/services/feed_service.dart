import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/models.dart';
import 'auth_service.dart';
import 'chat_service.dart';
import 'crypto_service.dart';
import 'image_metadata_stripper.dart';
import 'link_history_service.dart';
import 'notification_service.dart';
import 'poll_service.dart';
import 'profanity_filter_service.dart';
import 'video_helper.dart';

/// Manages social feed text/photo/video posts, school & visibility filters, likes, comments,
/// user follows, private close-friends lists, and encrypted Google Drive media.
class FeedService extends ChangeNotifier {
  final AuthService authService;

  FeedService({required this.authService});

  static const int maxFeedPhotoBytes = 8 * 1024 * 1024;
  static const int maxFeedPhotosPerPost = 5;
  static const int maxFeedVideoBytes = 25 * 1024 * 1024;
  static const int maxFeedVideoDurationMs = 30000;
  static const int maxLiveReplayDurationMs = 30 * 60 * 1000;
  static const int _maxCachedPhotos = 80;
  static const int _maxCachedVideos = 4;

  static const String _postSelect =
      '*, profiles!feed_posts_author_id_fkey(${AuthService.publicProfileColumns}), feed_likes(user_id), feed_comments(id)';
  static const String _commentSelect =
      '*, profiles!feed_comments_author_id_fkey(${AuthService.publicProfileColumns}), feed_comment_likes(user_id)';

  SupabaseClient get _client => Supabase.instance.client;

  String? get _myId => authService.currentProfile?.id;

  List<FeedPost> _posts = [];
  final Set<String> _followingIds = {};
  final Set<String> _followerIds = {};
  final Set<String> _closeFriendIds = {};
  final Set<String> _outgoingFollowRequestIds = {};
  List<FollowRequestItem> _incomingFollowRequests = [];
  final Set<String> _reportedPostIds = {};
  final Map<String, Uint8List> _mediaCache = {};
  final Map<String, Uint8List> _videoCache = {};
  final Map<String, Future<Uint8List>> _inFlightMedia = {};
  final Map<String, String> _actorNameCache = {};
  final Set<String> _notifiedSocialKeys = {};
  RealtimeChannel? _socialRealtimeChannel;
  ValueChanged<String>? onSocialNotification;
  bool _isLoading = false;
  String? _error;
  String _activeFilter = 'all'; // 'all' | 'following' | 'close_friends'
  String _activeScope = 'all'; // 'all' | 'school'
  String? _activeHashtag;
  String? _modSelectedSchoolCode;
  int _refreshSeq = 0;

  static String formatSocialNotificationSnippet(
    String rawBody, {
    int maxLen = 70,
  }) {
    final collapsed = rawBody.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return '';
    if (collapsed.length <= maxLen) return collapsed;
    return '${collapsed.substring(0, maxLen - 1).trimRight()}…';
  }

  static String? formatNewPostNotification({
    required String actorName,
    required String visibility,
    required bool isFollowingAuthor,
  }) {
    final cleanName =
        actorName.trim().isNotEmpty ? actorName.trim() : 'Bir kullanıcı';
    if (visibility == 'close_friends') {
      return '$cleanName bir yakın arkadaşlar gönderisi paylaştı';
    }
    if ((visibility == 'public' || visibility == 'followers') &&
        isFollowingAuthor) {
      return '$cleanName yeni bir gönderi paylaştı';
    }
    return null;
  }

  static String formatRepostNotification(String actorName) {
    final cleanName =
        actorName.trim().isNotEmpty ? actorName.trim() : 'Bir kullanıcı';
    return '$cleanName postunuzu yeniden paylaştı';
  }

  static String formatMentionNotification(String actorName) {
    final cleanName =
        actorName.trim().isNotEmpty ? actorName.trim() : 'Bir kullanıcı';
    return '$cleanName Akışta sizden bahsetti';
  }

  static String formatModRemovalNotification({
    required String mediaType,
    required String modName,
  }) {
    final cleanMod = modName.trim().isNotEmpty ? modName.trim() : 'Moderatör';
    final noun = switch (mediaType.trim().toLowerCase()) {
      'video' => 'Videonuz',
      'image' => 'Fotoğrafınız',
      'poll' => 'Anketiniz',
      _ => 'Gönderiniz',
    };
    return '$noun akıştan şikayetler üzerine $cleanMod tarafından kaldırıldı';
  }

  List<FeedPost> get posts => _posts;
  Set<String> get followingIds => _followingIds;
  Set<String> get followerIds => _followerIds;
  Set<String> get closeFriendIds => _closeFriendIds;
  Set<String> get outgoingFollowRequestIds => _outgoingFollowRequestIds;
  List<FollowRequestItem> get incomingFollowRequests => _incomingFollowRequests;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String get activeFilter => _activeFilter;
  String get activeScope => _activeScope;
  String? get activeHashtag => _activeHashtag;
  bool hasReportedPost(String postId) => _reportedPostIds.contains(postId);
  String? get effectiveSchoolCode {
    final me = authService.currentProfile;
    if (me == null) return null;
    if (me.isModerator &&
        _modSelectedSchoolCode != null &&
        _modSelectedSchoolCode!.isNotEmpty) {
      return _modSelectedSchoolCode;
    }
    return me.schoolCode;
  }

  bool isFollowing(String userId) => _followingIds.contains(userId);
  bool isFollower(String userId) => _followerIds.contains(userId);
  bool isCloseFriend(String userId) => _closeFriendIds.contains(userId);
  bool hasPendingFollowRequest(String userId) =>
      _outgoingFollowRequestIds.contains(userId);

  String _mediaCacheKey(String postId, String fileRef) => '$postId::$fileRef';

  Uint8List? getCachedPostMedia(String postId, String fileRef) =>
      _mediaCache[_mediaCacheKey(postId, fileRef)];

  Uint8List? getCachedPostVideo(String postId, String fileRef) =>
      _videoCache[_mediaCacheKey(postId, fileRef)];

  void _putMediaCache(String key, Uint8List bytes) {
    _mediaCache.remove(key);
    _mediaCache[key] = bytes;
    while (_mediaCache.length > _maxCachedPhotos) {
      _mediaCache.remove(_mediaCache.keys.first);
    }
  }

  void _putVideoCache(String key, Uint8List bytes) {
    _videoCache.remove(key);
    _videoCache[key] = bytes;
    while (_videoCache.length > _maxCachedVideos) {
      _videoCache.remove(_videoCache.keys.first);
    }
  }

  Future<String> _uploadEncryptedBinary(Uint8List encryptedBytes) async {
    final token = _client.auth.currentSession?.accessToken ?? '';
    final baseUrl = AppConfig.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (baseUrl.isEmpty || token.isEmpty) {
      throw StateError('Oturum veya sunucu yapılandırması eksik.');
    }
    final res = await http.post(
      Uri.parse('$baseUrl/functions/v1/feed-media'),
      headers: {
        'Authorization': 'Bearer $token',
        'apikey': AppConfig.supabaseAnonKey.trim(),
        'Content-Type': 'application/octet-stream',
        'X-Feed-Action': 'upload',
      },
      body: encryptedBytes,
    );
    if (res.statusCode >= 400) {
      dynamic decoded;
      try {
        decoded = jsonDecode(res.body);
      } catch (_) {}
      throw StateError(_extractFunctionError(decoded, 'Medya yüklenemedi.'));
    }
    final decoded = jsonDecode(res.body);
    final fileRef = decoded is Map
        ? (decoded['fileRef'] as String? ?? '').trim()
        : '';
    if (fileRef.isEmpty) {
      throw StateError('Sunucudan dosya referansı dönmedi.');
    }
    return fileRef;
  }

  Future<Uint8List> _downloadEncryptedBinary({
    required String postId,
    required String fileRef,
  }) async {
    final token = _client.auth.currentSession?.accessToken ?? '';
    final baseUrl = AppConfig.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (baseUrl.isEmpty || token.isEmpty) {
      throw StateError('Oturum veya sunucu yapılandırması eksik.');
    }
    final res = await http.post(
      Uri.parse('$baseUrl/functions/v1/feed-media'),
      headers: {
        'Authorization': 'Bearer $token',
        'apikey': AppConfig.supabaseAnonKey.trim(),
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'action': 'download_raw',
        'postId': postId,
        'fileRef': fileRef,
      }),
    );
    if (res.statusCode >= 400) {
      dynamic decoded;
      try {
        decoded = jsonDecode(res.body);
      } catch (_) {}
      throw StateError(_extractFunctionError(decoded, 'Medya indirilemedi.'));
    }
    if (res.bodyBytes.isEmpty) {
      throw StateError('Şifreli medya verisi boş.');
    }
    return res.bodyBytes;
  }

  String _extractFunctionError(dynamic data, String fallback) {
    if (data is Map && data['error'] is String) {
      final msg = (data['error'] as String).trim();
      if (msg.isNotEmpty) return msg;
    }
    return fallback;
  }

  Future<void> initialize() async {
    await refreshSocialGraph();
    await refreshFeed();
    _startSocialRealtimeListeners();
    unawaited(_checkUnreadUserNotifications());
  }

  void _startSocialRealtimeListeners() {
    _socialRealtimeChannel?.unsubscribe();
    final myId = _myId;
    if (myId == null) return;

    _socialRealtimeChannel = _client.channel('ekipchat-social-$myId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'feed_posts',
        callback: (payload) => unawaited(_onRealtimeFeedPost(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'feed_likes',
        callback: (payload) => unawaited(_onRealtimeFeedLike(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'feed_comments',
        callback: (payload) =>
            unawaited(_onRealtimeFeedComment(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'feed_comment_likes',
        callback: (payload) =>
            unawaited(_onRealtimeFeedCommentLike(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'user_notifications',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'recipient_id',
          value: myId,
        ),
        callback: (payload) =>
            unawaited(_onRealtimeUserNotification(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'follow_requests',
        callback: (_) => unawaited(refreshFollowRequests()),
      )
      ..subscribe();
  }

  Future<void> _checkUnreadUserNotifications() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('user_notifications')
          .select('id, recipient_id, body, notif_type')
          .eq('recipient_id', myId)
          .isFilter('read_at', null)
          .order('created_at', ascending: false)
          .limit(10);
      for (final raw in rows) {
        final map = Map<String, dynamic>.from(raw as Map);
        await _onRealtimeUserNotification(map);
      }
    } catch (_) {
      // Table may not exist yet before migration 032 is applied.
    }
  }

  Future<void> _onRealtimeUserNotification(Map<String, dynamic> record) async {
    final myId = _myId;
    if (myId == null || record.isEmpty) return;
    final id = (record['id'] as String? ?? '').trim();
    final recipientId = (record['recipient_id'] as String? ?? '').trim();
    final body = (record['body'] as String? ?? '').trim();
    if (id.isEmpty || recipientId != myId || body.isEmpty) return;

    _emitSocialNotification(
      key: 'unotif:$id',
      body: body,
      tag: 'user_notif:$id',
    );
    try {
      await _client
          .from('user_notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id)
          .eq('recipient_id', myId);
    } catch (_) {}
  }

  Future<String> _resolveActorDisplayName(String userId) async {
    final cached = _actorNameCache[userId];
    if (cached != null) return cached;

    for (final p in _posts) {
      if (p.authorId == userId && p.author != null) {
        final name = p.author!.displayName.trim();
        if (name.isNotEmpty) {
          _actorNameCache[userId] = name;
          return name;
        }
      }
    }

    try {
      final row = await _client
          .from('profiles')
          .select('display_name, username')
          .eq('id', userId)
          .maybeSingle();
      if (row != null) {
        final dn = (row['display_name'] as String? ?? '').trim();
        final un = (row['username'] as String? ?? '').trim();
        final resolved = dn.isNotEmpty ? dn : (un.isNotEmpty ? '@$un' : 'Bir kullanıcı');
        _actorNameCache[userId] = resolved;
        return resolved;
      }
    } catch (_) {}
    return 'Bir kullanıcı';
  }

  Future<String?> _resolvePostAuthorId(String postId) async {
    for (final p in _posts) {
      if (p.id == postId) return p.authorId;
    }
    try {
      final row = await _client
          .from('feed_posts')
          .select('author_id')
          .eq('id', postId)
          .maybeSingle();
      return row?['author_id'] as String?;
    } catch (_) {
      return null;
    }
  }

  void _emitSocialNotification({
    required String key,
    required String body,
    required String tag,
  }) {
    if (!_notifiedSocialKeys.add(key)) return;
    if (_notifiedSocialKeys.length > 200) {
      _notifiedSocialKeys.remove(_notifiedSocialKeys.first);
    }
    onSocialNotification?.call(body);
    unawaited(
      NotificationService.showSocialNotification(
        title: 'EkipChat',
        body: body,
        tag: tag,
      ),
    );
  }

  Future<void> _onRealtimeFeedPost(Map<String, dynamic> record) async {
    final myId = _myId;
    if (myId == null || record.isEmpty) return;
    final postId = (record['id'] as String? ?? '').trim();
    final authorId = (record['author_id'] as String? ?? '').trim();
    final visibility = (record['visibility'] as String? ?? 'public').trim();
    if (postId.isEmpty || authorId.isEmpty || authorId == myId) return;

    final rawMentions = record['mentioned_user_ids'];
    final isMentioned = rawMentions is List &&
        rawMentions.any((e) => e.toString().trim() == myId);
    final quotedPostId = (record['quoted_post_id'] as String? ?? '').trim();

    var notifiedSpecific = false;
    String? cachedActorName;
    Future<String> getActorName() async =>
        cachedActorName ??= await _resolveActorDisplayName(authorId);

    if (isMentioned) {
      final actorName = await getActorName();
      _emitSocialNotification(
        key: 'mention:$postId',
        body: formatMentionNotification(actorName),
        tag: 'feed_mention:$postId',
      );
      notifiedSpecific = true;
    }

    if (quotedPostId.isNotEmpty) {
      final quotedAuthorId = await _resolvePostAuthorId(quotedPostId);
      if (quotedAuthorId == myId) {
        final actorName = await getActorName();
        _emitSocialNotification(
          key: 'quote:$postId',
          body: formatRepostNotification(actorName),
          tag: 'feed_repost:$postId',
        );
        notifiedSpecific = true;
      }
    }

    if (notifiedSpecific) return;

    final isFollowingAuthor = _followingIds.contains(authorId);
    if (visibility != 'close_friends' &&
        !((visibility == 'public' || visibility == 'followers') &&
            isFollowingAuthor)) {
      return;
    }

    final actorName = await _resolveActorDisplayName(authorId);
    final body = formatNewPostNotification(
      actorName: actorName,
      visibility: visibility,
      isFollowingAuthor: _followingIds.contains(authorId),
    );
    if (body == null) return;

    _emitSocialNotification(
      key: 'post:$postId',
      body: body,
      tag: 'feed_post:$postId',
    );
  }

  Future<void> _onRealtimeFeedLike(Map<String, dynamic> record) async {
    final myId = _myId;
    if (myId == null || record.isEmpty) return;
    final postId = (record['post_id'] as String? ?? '').trim();
    final likerId = (record['user_id'] as String? ?? '').trim();
    if (postId.isEmpty || likerId.isEmpty || likerId == myId) return;

    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      _replacePost(_posts[idx].copyWith(likeCount: _posts[idx].likeCount + 1));
    }

    final postAuthorId = await _resolvePostAuthorId(postId);
    if (postAuthorId != myId) return;

    final actorName = await _resolveActorDisplayName(likerId);
    _emitSocialNotification(
      key: 'like:$postId:$likerId',
      body: '$actorName gönderinizi beğendi',
      tag: 'feed_like:$postId:$likerId',
    );
  }

  Future<void> _onRealtimeFeedComment(Map<String, dynamic> record) async {
    final myId = _myId;
    if (myId == null || record.isEmpty) return;
    final commentId = (record['id'] as String? ?? '').trim();
    final postId = (record['post_id'] as String? ?? '').trim();
    final actorId = (record['author_id'] as String? ?? '').trim();
    final parentCommentId = (record['parent_comment_id'] as String? ?? '').trim();
    if (commentId.isEmpty || postId.isEmpty || actorId.isEmpty || actorId == myId) {
      return;
    }

    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      _replacePost(
        _posts[idx].copyWith(commentCount: _posts[idx].commentCount + 1),
      );
    }

    String? parentAuthorId;
    if (parentCommentId.isNotEmpty) {
      try {
        final parentRow = await _client
            .from('feed_comments')
            .select('author_id')
            .eq('id', parentCommentId)
            .maybeSingle();
        parentAuthorId = (parentRow?['author_id'] as String?)?.trim();
      } catch (_) {}
    }

    final postAuthorId = await _resolvePostAuthorId(postId);
    final shouldNotifyReply = parentAuthorId == myId;
    final shouldNotifyPostComment = !shouldNotifyReply && postAuthorId == myId;
    if (!shouldNotifyReply && !shouldNotifyPostComment) return;

    final actorName = await _resolveActorDisplayName(actorId);
    final snippet = formatSocialNotificationSnippet(
      record['body'] as String? ?? '',
    );

    if (shouldNotifyReply) {
      final msg = snippet.isNotEmpty
          ? '$actorName yorumunuza yanıt verdi: $snippet'
          : '$actorName yorumunuza yanıt verdi';
      _emitSocialNotification(
        key: 'reply:$commentId',
        body: msg,
        tag: 'feed_reply:$commentId',
      );
    } else {
      final msg = snippet.isNotEmpty
          ? '$actorName gönderinize yorum yaptı: $snippet'
          : '$actorName gönderinize yorum yaptı';
      _emitSocialNotification(
        key: 'comment:$commentId',
        body: msg,
        tag: 'feed_comment:$commentId',
      );
    }
  }

  Future<void> _onRealtimeFeedCommentLike(Map<String, dynamic> record) async {
    final myId = _myId;
    if (myId == null || record.isEmpty) return;
    final commentId = (record['comment_id'] as String? ?? '').trim();
    final likerId = (record['user_id'] as String? ?? '').trim();
    if (commentId.isEmpty || likerId.isEmpty || likerId == myId) return;

    String? commentAuthorId;
    try {
      final row = await _client
          .from('feed_comments')
          .select('author_id')
          .eq('id', commentId)
          .maybeSingle();
      commentAuthorId = (row?['author_id'] as String?)?.trim();
    } catch (_) {}
    if (commentAuthorId != myId) return;

    final actorName = await _resolveActorDisplayName(likerId);
    _emitSocialNotification(
      key: 'clike:$commentId:$likerId',
      body: '$actorName yorumunuzu beğendi',
      tag: 'feed_clike:$commentId:$likerId',
    );
  }

  Future<void> refreshSocialGraph() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final myFollowingRows = await _client
          .from('user_follows')
          .select('following_id')
          .eq('follower_id', myId);
      final myFollowerRows = await _client
          .from('user_follows')
          .select('follower_id')
          .eq('following_id', myId);
      final cfRows = await _client
          .from('close_friends')
          .select('friend_id')
          .eq('owner_id', myId);

      _followingIds
        ..clear()
        ..addAll(myFollowingRows.map((r) => r['following_id'] as String));
      _followerIds
        ..clear()
        ..addAll(myFollowerRows.map((r) => r['follower_id'] as String));
      _closeFriendIds
        ..clear()
        ..addAll(cfRows.map((r) => r['friend_id'] as String));
      await refreshFollowRequests();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshFollowRequests() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final outgoingRows = await _client
          .from('follow_requests')
          .select('target_id')
          .eq('requester_id', myId);
      final incomingRows = await _client
          .from('follow_requests')
          .select('requester_id, target_id, created_at')
          .eq('target_id', myId)
          .order('created_at', ascending: false);

      final requesterIds = incomingRows
          .map((r) => r['requester_id'] as String? ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final profilesMap = <String, UserProfile>{};
      if (requesterIds.isNotEmpty) {
        final profiles = await loadProfilesByIds(requesterIds);
        for (final p in profiles) {
          profilesMap[p.id] = p;
        }
      }

      _outgoingFollowRequestIds
        ..clear()
        ..addAll(outgoingRows.map((r) => r['target_id'] as String));
      _incomingFollowRequests = incomingRows.map((r) {
        final reqId = r['requester_id'] as String? ?? '';
        return FollowRequestItem(
          requesterId: reqId,
          targetId: r['target_id'] as String? ?? myId,
          createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
              DateTime.now(),
          requester: profilesMap[reqId],
        );
      }).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshFeed({
    String? filter,
    String? scope,
    String? schoolCode,
    String? hashtag,
    bool clearHashtag = false,
  }) async {
    final myId = _myId;
    if (myId == null) return;
    if (filter != null) {
      _activeFilter = filter;
    }
    if (scope != null) {
      _activeScope = scope == 'school' ? 'school' : 'all';
    }
    if (schoolCode != null && authService.currentProfile?.isModerator == true) {
      _modSelectedSchoolCode = schoolCode.trim().toLowerCase();
    }
    if (clearHashtag) {
      _activeHashtag = null;
    } else if (hashtag != null) {
      final norm = LinkTextParser.normalizeHashtag(hashtag);
      _activeHashtag = norm.isNotEmpty ? norm : null;
    }

    final seq = ++_refreshSeq;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      var query = _client
          .from('feed_posts')
          .select(_postSelect)
          .neq('moderation_status', 'under_review');

      if (_activeScope == 'school') {
        final targetSchool = effectiveSchoolCode;
        if (targetSchool == null || targetSchool.isEmpty) {
          if (seq == _refreshSeq) _posts = [];
          return;
        }
        query = query
            .eq('school_scope', 'school')
            .eq('school_code', targetSchool);
      } else {
        query = query.eq('school_scope', 'all');
      }

      if (_activeFilter == 'following') {
        final authorPool = <String>{myId, ..._followingIds};
        query = query.inFilter('author_id', authorPool.toList());
      } else if (_activeFilter == 'close_friends') {
        query = query.eq('visibility', 'close_friends');
      }

      final activeTag = _activeHashtag;
      if (activeTag != null && activeTag.isNotEmpty) {
        query = query.contains('hashtags', [activeTag]);
      }

      final rows = await query
          .order('created_at', ascending: false)
          .limit(60);

      if (seq != _refreshSeq) return;
      final parsed = rows
          .map(
            (r) => FeedPost.fromMap(
              Map<String, dynamic>.from(r as Map),
              myUserId: myId,
            ),
          )
          .toList();
      final hydrated = await _hydrateQuotedPosts(parsed);
      if (seq != _refreshSeq) return;
      _posts = hydrated;
    } catch (e) {
      if (seq == _refreshSeq) {
        _error = e.toString();
      }
    } finally {
      if (seq == _refreshSeq) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<List<FeedPost>> _hydrateQuotedPosts(List<FeedPost> posts) async {
    final myId = _myId;
    if (posts.isEmpty || myId == null) return posts;
    final pollIds = posts
        .map((p) => p.pollId)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
    if (pollIds.isNotEmpty) {
      unawaited(PollService.instance.fetchPolls(pollIds));
    }
    final quotedIds = posts
        .map((p) => p.quotedPostId)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (quotedIds.isEmpty) return posts;

    try {
      final rows = await _client
          .from('feed_posts')
          .select(_postSelect)
          .inFilter('id', quotedIds);
      final byId = <String, FeedPost>{};
      for (final raw in rows) {
        final qp = FeedPost.fromMap(
          Map<String, dynamic>.from(raw as Map),
          myUserId: myId,
        );
        byId[qp.id] = qp;
      }
      return posts.map((p) {
        final qid = p.quotedPostId;
        if (qid == null || !byId.containsKey(qid)) return p;
        return p.copyWith(quotedPost: byId[qid]);
      }).toList();
    } catch (_) {
      return posts;
    }
  }

  Future<void> createPollPost({
    required String question,
    required List<String> options,
    required bool showVoters,
    required bool allowMultiple,
    DateTime? closesAt,
    String caption = '',
    required PostVisibility visibility,
    String schoolScope = 'all',
  }) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) {
      throw StateError('Oturum açık değil.');
    }

    final cleanScope = schoolScope == 'school' ? 'school' : 'all';
    if (cleanScope == 'school' &&
        (myProfile.schoolCode == null || myProfile.schoolCode!.isEmpty)) {
      throw ArgumentError(
        'Okulum kapsamında paylaşım yapmak için önce okulunuzu seçmelisiniz.',
      );
    }

    final cleanCaption = caption.trim();
    if (cleanCaption.length > 2000) {
      throw ArgumentError('Açıklama en fazla 2000 karakter olabilir.');
    }
    if (cleanCaption.isNotEmpty) {
      final cCheck = ProfanityFilterService.checkBlockedContent(cleanCaption);
      if (cCheck.isBlocked) {
        throw ArgumentError(
          cCheck.reason ?? 'Uygunsuz ifadeler içeren gönderi paylaşılamaz.',
        );
      }
    }

    final cleanQuestion = question.trim();
    if (cleanQuestion.isEmpty || cleanQuestion.length > 200) {
      throw ArgumentError('Anket sorusu 1-200 karakter arasında olmalıdır.');
    }
    final qCheck = ProfanityFilterService.checkBlockedContent(cleanQuestion);
    if (qCheck.isBlocked) {
      throw ArgumentError(
        qCheck.reason ?? 'Uygunsuz ifadeler içeren anket oluşturulamaz.',
      );
    }

    final cleanOptions = <String>[];
    for (final rawOpt in options) {
      final opt = rawOpt.trim();
      if (opt.isEmpty) continue;
      if (opt.length > 80) {
        throw ArgumentError('Her seçenek en fazla 80 karakter olabilir.');
      }
      final oCheck = ProfanityFilterService.checkBlockedContent(opt);
      if (oCheck.isBlocked) {
        throw ArgumentError(
          oCheck.reason ?? 'Uygunsuz ifadeler içeren seçenek eklenemez.',
        );
      }
      cleanOptions.add(opt);
    }
    if (cleanOptions.length < 2) {
      throw ArgumentError('En az 2 seçenek eklemelisiniz.');
    }
    if (cleanOptions.length > 6) {
      throw ArgumentError('En fazla 6 seçenek ekleyebilirsiniz.');
    }

    final insertMap = <String, dynamic>{
      'author_id': myProfile.id,
      'visibility': visibility.dbValue,
      'school_scope': cleanScope,
      if (cleanScope == 'school') 'school_code': myProfile.schoolCode,
      'media_type': 'poll',
      'body': cleanCaption,
      'encryption_version': 0,
    };

    final inserted = await _client
        .from('feed_posts')
        .insert(insertMap)
        .select(_postSelect)
        .single();

    final created = FeedPost.fromMap(
      Map<String, dynamic>.from(inserted as Map),
      myUserId: myProfile.id,
    );

    try {
      final poll = await PollService.instance.createPoll(
        contextType: 'feed',
        feedPostId: created.id,
        question: cleanQuestion,
        options: cleanOptions,
        showVoters: showVoters,
        allowMultiple: allowMultiple,
        closesAt: closesAt,
      );
      if (cleanScope == _activeScope) {
        _posts = [created.copyWith(pollId: poll.id), ..._posts];
      }
      notifyListeners();
    } catch (_) {
      try {
        await _client.from('feed_posts').delete().eq('id', created.id);
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> createTextPost({
    required String body,
    required PostVisibility visibility,
    String schoolScope = 'all',
  }) =>
      createPost(
        body: body,
        visibility: visibility,
        schoolScope: schoolScope,
      );

  Future<void> createPost({
    required String body,
    required PostVisibility visibility,
    String schoolScope = 'all',
    List<Uint8List> images = const [],
    Uint8List? imageBytes,
    String imageMime = 'image/jpeg',
    PreparedFeedVideo? video,
    bool isLiveReplay = false,
    PostMusic? music,
    FeedPost? quotedPost,
  }) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) {
      throw StateError('Oturum açık değil.');
    }

    final cleanScope = schoolScope == 'school' ? 'school' : 'all';
    if (cleanScope == 'school' &&
        (myProfile.schoolCode == null || myProfile.schoolCode!.isEmpty)) {
      throw ArgumentError(
        'Okulum kapsamında paylaşım yapmak için önce okulunuzu seçmelisiniz.',
      );
    }

    final clean = body.trim();
    if (clean.isNotEmpty) {
      final check = ProfanityFilterService.checkBlockedContent(clean);
      if (check.isBlocked) {
        throw ArgumentError(
          check.reason ?? 'Uygunsuz ifadeler içeren gönderi paylaşılamaz.',
        );
      }
    }

    final rawPhotos = <Uint8List>[
      for (final img in images)
        if (img.isNotEmpty) img,
      if (images.isEmpty && imageBytes != null && imageBytes.isNotEmpty)
        imageBytes,
    ];
    if (video != null && rawPhotos.isNotEmpty) {
      throw ArgumentError('Aynı gönderiye hem fotoğraf hem video eklenemez.');
    }
    if (rawPhotos.length > maxFeedPhotosPerPost) {
      throw ArgumentError(
        'Bir gönderiye en fazla $maxFeedPhotosPerPost fotoğraf ekleyebilirsiniz.',
      );
    }
    if (video == null && rawPhotos.isEmpty && clean.isEmpty) {
      throw ArgumentError(
        'Gönderi metni, fotoğraf veya video eklemelisiniz.',
      );
    }
    if (clean.length > 2000) {
      throw ArgumentError('Gönderi metni en fazla 2000 karakter olabilir.');
    }

    final uploadedItems = <FeedMediaItem>[];
    final cleanPhotos = <Uint8List>[];
    String? thumbRef;
    String? thumbKey;
    String? thumbNonce;
    Uint8List? clearThumbBytes;
    Uint8List? clearVideoBytes;

    Future<void> cleanupUploaded() async {
      final refs = <String>[
        ...uploadedItems.map((e) => e.driveFileId),
        if (thumbRef != null) thumbRef,
      ];
      for (final ref in refs) {
        try {
          await _client.functions.invoke(
            'feed-media',
            body: {'action': 'delete_ref', 'fileRef': ref},
          );
        } catch (_) {}
      }
    }

    try {
      if (video != null) {
        if (video.videoBytes.isEmpty ||
            video.videoBytes.length > maxFeedVideoBytes) {
          throw ArgumentError('Video boş olamaz ve 25 MB sınırını aşamaz.');
        }
        final maxDurMs =
            isLiveReplay ? maxLiveReplayDurationMs : maxFeedVideoDurationMs;
        if (video.durationMs > maxDurMs + 500) {
          throw ArgumentError(
            isLiveReplay
                ? 'Yayın tekrarı en fazla 30 dakika olabilir.'
                : 'Video süresi en fazla 30 saniye olabilir.',
          );
        }

        final encVideo = await CryptoService.encryptMediaBytes(video.videoBytes);
        final videoRef = await _uploadEncryptedBinary(encVideo.encryptedBytes);
        uploadedItems.add(
          FeedMediaItem(
            driveFileId: videoRef,
            mediaKey: encVideo.fileKeyB64,
            mediaNonce: encVideo.fileNonceB64,
            mediaMime: video.mimeType,
          ),
        );
        clearVideoBytes = video.videoBytes;

        final rawThumb = video.thumbnailBytes;
        if (rawThumb != null && rawThumb.isNotEmpty) {
          final strippedThumb = ImageMetadataStripper.strip(rawThumb);
          if (strippedThumb.isNotEmpty && strippedThumb.length <= 1024 * 1024) {
            final encThumb =
                await CryptoService.encryptMediaBytes(strippedThumb);
            thumbRef = await _uploadEncryptedBinary(encThumb.encryptedBytes);
            thumbKey = encThumb.fileKeyB64;
            thumbNonce = encThumb.fileNonceB64;
            clearThumbBytes = strippedThumb;
          }
        }
      } else {
        for (final rawBytes in rawPhotos) {
          final cleanPhoto = ImageMetadataStripper.strip(rawBytes);
          if (cleanPhoto.isEmpty || cleanPhoto.length > maxFeedPhotoBytes) {
            throw ArgumentError(
              'Fotoğraf boş olamaz ve 8 MB sınırını aşamaz.',
            );
          }

          final enc = await CryptoService.encryptMediaBytes(cleanPhoto);
          final fileRef = await _uploadEncryptedBinary(enc.encryptedBytes);
          uploadedItems.add(
            FeedMediaItem(
              driveFileId: fileRef,
              mediaKey: enc.fileKeyB64,
              mediaNonce: enc.fileNonceB64,
              mediaMime: imageMime,
            ),
          );
          cleanPhotos.add(cleanPhoto);
        }
      }

      final firstItem = uploadedItems.isNotEmpty ? uploadedItems.first : null;
      final mediaType = video != null
          ? 'video'
          : (uploadedItems.isNotEmpty ? 'image' : 'text');
      final insertMap = <String, dynamic>{
        'author_id': myProfile.id,
        'visibility': visibility.dbValue,
        'school_scope': cleanScope,
        if (cleanScope == 'school') 'school_code': myProfile.schoolCode,
        'media_type': mediaType,
        'body': clean,
        'media_items': uploadedItems.map((e) => e.toJson()).toList(),
        if (firstItem != null) 'drive_file_id': firstItem.driveFileId,
        if (firstItem != null) 'media_key': firstItem.mediaKey,
        if (firstItem != null) 'media_nonce': firstItem.mediaNonce,
        if (firstItem != null) 'media_mime': firstItem.mediaMime,
        if (thumbRef != null) 'thumb_drive_file_id': thumbRef,
        if (thumbKey != null) 'thumb_media_key': thumbKey,
        if (thumbNonce != null) 'thumb_media_nonce': thumbNonce,
        if (video != null) 'media_duration_ms': video.durationMs,
        if (isLiveReplay) 'is_live_replay': true,
        'encryption_version': uploadedItems.isNotEmpty ? 1 : 0,
        if (music != null) 'music_track_id': music.trackId,
        if (music != null) 'music_title': music.title,
        if (music != null) 'music_artist': music.artist,
        if (music != null && music.artworkUrl.isNotEmpty)
          'music_artwork_url': music.artworkUrl,
        if (music != null && music.previewUrl.isNotEmpty)
          'music_preview_url': music.previewUrl,
        if (music != null) 'music_start_ms': music.startMs,
        if (music != null) 'music_duration_ms': music.clipDurationMs,
        if (quotedPost != null) 'quoted_post_id': quotedPost.id,
      };

      final inserted = await _client
          .from('feed_posts')
          .insert(insertMap)
          .select(_postSelect)
          .single();

      var created = FeedPost.fromMap(
        Map<String, dynamic>.from(inserted as Map),
        myUserId: myProfile.id,
      );
      if (quotedPost != null) {
        created = created.copyWith(quotedPost: quotedPost);
      }
      if (clearVideoBytes != null && firstItem != null) {
        _putVideoCache(
          _mediaCacheKey(created.id, firstItem.driveFileId),
          clearVideoBytes,
        );
      }
      if (clearThumbBytes != null && thumbRef != null) {
        _putMediaCache(
          _mediaCacheKey(created.id, thumbRef),
          clearThumbBytes,
        );
      }
      for (var i = 0; i < uploadedItems.length && i < cleanPhotos.length; i++) {
        _putMediaCache(
          _mediaCacheKey(created.id, uploadedItems[i].driveFileId),
          cleanPhotos[i],
        );
      }
      if (cleanScope == _activeScope) {
        _posts = [created, ..._posts];
      }
      notifyListeners();
    } on FunctionException catch (e) {
      await cleanupUploaded();
      throw StateError(
        _extractFunctionError(e.details, 'Medya yüklenemedi.'),
      );
    } catch (_) {
      await cleanupUploaded();
      rethrow;
    }
  }

  Future<Uint8List> loadPostVideoItem(
    FeedPost post,
    FeedMediaItem item,
  ) async {
    final cacheKey = _mediaCacheKey(post.id, item.driveFileId);
    final cached = _videoCache[cacheKey];
    if (cached != null) return cached;

    final existing = _inFlightMedia[cacheKey];
    if (existing != null) return existing;

    final future = _fetchAndDecryptPostBinaryItem(
      post,
      item,
      cacheKey,
      isVideo: true,
    );
    _inFlightMedia[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlightMedia.remove(cacheKey);
    }
  }

  Future<Uint8List> loadPostMediaItem(
    FeedPost post,
    FeedMediaItem item,
  ) async {
    final cacheKey = _mediaCacheKey(post.id, item.driveFileId);
    final cached = _mediaCache[cacheKey];
    if (cached != null) return cached;

    final existing = _inFlightMedia[cacheKey];
    if (existing != null) return existing;

    final future = _fetchAndDecryptPostBinaryItem(
      post,
      item,
      cacheKey,
      isVideo: false,
    );
    _inFlightMedia[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlightMedia.remove(cacheKey);
    }
  }

  Future<Uint8List> _fetchAndDecryptPostBinaryItem(
    FeedPost post,
    FeedMediaItem item,
    String cacheKey, {
    required bool isVideo,
  }) async {
    if (!item.isValid) {
      throw StateError('Gönderi medya anahtarı eksik.');
    }

    final encBytes = await _downloadEncryptedBinary(
      postId: post.id,
      fileRef: item.driveFileId,
    );
    final clearBytes = await CryptoService.decryptMediaBytes(
      encryptedBytes: encBytes,
      fileKeyB64: item.mediaKey,
      fileNonceB64: item.mediaNonce,
    );
    if (isVideo) {
      _putVideoCache(cacheKey, clearBytes);
    } else {
      _putMediaCache(cacheKey, clearBytes);
    }
    return clearBytes;
  }

  Future<void> deletePost(String postId) async {
    FeedPost? target;
    for (final p in _posts) {
      if (p.id == postId) {
        target = p;
        break;
      }
    }

    final prev = _posts;
    _posts = _posts.where((p) => p.id != postId).toList();
    notifyListeners();

    try {
      if (target?.hasMedia == true ||
          target?.driveFileId != null ||
          target?.thumbDriveFileId != null) {
        try {
          await _client.functions.invoke(
            'feed-media',
            body: {'action': 'delete_post_media', 'postId': postId},
          );
        } catch (_) {}
      }
      await _client.from('feed_posts').delete().eq('id', postId);
      final prefix = '$postId::';
      _mediaCache
          .removeWhere((key, _) => key == postId || key.startsWith(prefix));
      _videoCache
          .removeWhere((key, _) => key == postId || key.startsWith(prefix));
    } catch (_) {
      _posts = prev;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> toggleLike(FeedPost post) async {
    final myId = _myId;
    if (myId == null) return;

    final nextLiked = !post.likedByMe;
    final nextCount =
        nextLiked ? post.likeCount + 1 : (post.likeCount > 0 ? post.likeCount - 1 : 0);

    _replacePost(post.copyWith(likedByMe: nextLiked, likeCount: nextCount));

    try {
      if (nextLiked) {
        await _client.from('feed_likes').insert({
          'post_id': post.id,
          'user_id': myId,
        });
      } else {
        await _client
            .from('feed_likes')
            .delete()
            .eq('post_id', post.id)
            .eq('user_id', myId);
      }
    } catch (_) {
      _replacePost(post);
      rethrow;
    }
  }

  Future<List<FeedComment>> loadComments(String postId) async {
    final rows = await _client
        .from('feed_comments')
        .select(_commentSelect)
        .eq('post_id', postId)
        .order('created_at', ascending: true);

    return rows
        .map(
          (r) => FeedComment.fromMap(
            Map<String, dynamic>.from(r as Map),
            myUserId: _myId,
          ),
        )
        .toList();
  }

  Future<FeedComment> addComment({
    required String postId,
    required String body,
    String? parentCommentId,
  }) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) {
      throw StateError('Oturum açık değil.');
    }
    final clean = body.trim();
    if (clean.isEmpty) {
      throw ArgumentError('Yorum boş olamaz.');
    }
    if (clean.length > 600) {
      throw ArgumentError('Yorum en fazla 600 karakter olabilir.');
    }
    final check = ProfanityFilterService.checkBlockedContent(clean);
    if (check.isBlocked) {
      throw ArgumentError(
        check.reason ?? 'Uygunsuz ifadeler içeren yorum paylaşılamaz.',
      );
    }

    final cleanParent = parentCommentId?.trim();
    final row = await _client
        .from('feed_comments')
        .insert({
          'post_id': postId,
          'author_id': myProfile.id,
          'body': clean,
          if (cleanParent != null && cleanParent.isNotEmpty)
            'parent_comment_id': cleanParent,
        })
        .select(_commentSelect)
        .single();

    final created = FeedComment.fromMap(
      Map<String, dynamic>.from(row as Map),
      myUserId: myProfile.id,
    );
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      _replacePost(_posts[idx].copyWith(commentCount: _posts[idx].commentCount + 1));
    }
    return created;
  }

  Future<void> toggleCommentLike(FeedComment comment) async {
    final myId = _myId;
    if (myId == null) return;
    if (!comment.likedByMe) {
      await _client.from('feed_comment_likes').insert({
        'comment_id': comment.id,
        'user_id': myId,
      });
    } else {
      await _client
          .from('feed_comment_likes')
          .delete()
          .eq('comment_id', comment.id)
          .eq('user_id', myId);
    }
  }

  Future<void> deleteComment({
    required String postId,
    required String commentId,
    int decrementBy = 1,
  }) async {
    await _client.from('feed_comments').delete().eq('id', commentId);
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1 && _posts[idx].commentCount > 0) {
      final nextCount = (_posts[idx].commentCount - decrementBy).clamp(0, 1 << 30);
      _replacePost(_posts[idx].copyWith(commentCount: nextCount));
    }
  }

  Future<String> toggleFollow(String targetUserId) async {
    final myId = _myId;
    if (myId == null || targetUserId == myId) return 'none';

    final wasFollowing = _followingIds.contains(targetUserId);
    final wasRequested = _outgoingFollowRequestIds.contains(targetUserId);

    try {
      if (wasFollowing || wasRequested) {
        _followingIds.remove(targetUserId);
        _outgoingFollowRequestIds.remove(targetUserId);
        notifyListeners();
        await _client.rpc(
          'unfollow_or_cancel_request',
          params: {'p_target_id': targetUserId},
        );
        await refreshFeed();
        return 'none';
      } else {
        final res = await _client.rpc(
          'follow_or_request_user',
          params: {'p_target_id': targetUserId},
        );
        final status = res is Map
            ? (res['status'] as String? ?? 'following')
            : 'following';
        if (status == 'requested') {
          _outgoingFollowRequestIds.add(targetUserId);
          _followingIds.remove(targetUserId);
        } else {
          _followingIds.add(targetUserId);
          _outgoingFollowRequestIds.remove(targetUserId);
        }
        notifyListeners();
        await refreshFeed();
        return status;
      }
    } catch (_) {
      if (wasFollowing) {
        _followingIds.add(targetUserId);
      } else {
        _followingIds.remove(targetUserId);
      }
      if (wasRequested) {
        _outgoingFollowRequestIds.add(targetUserId);
      } else {
        _outgoingFollowRequestIds.remove(targetUserId);
      }
      notifyListeners();
      rethrow;
    }
  }

  Future<void> respondFollowRequest(
    String requesterId, {
    required bool accept,
  }) async {
    await _client.rpc(
      'respond_follow_request',
      params: {
        'p_requester_id': requesterId,
        'p_accept': accept,
      },
    );
    await refreshSocialGraph();
  }

  Future<List<UserProfile>> loadProfileConnections(
    String userId,
    String kind,
  ) async {
    final res = await _client.rpc(
      'get_profile_connections',
      params: {
        'p_user_id': userId,
        'p_kind': kind,
      },
    );
    if (res is List) {
      return res
          .whereType<Map>()
          .map((m) => UserProfile.fromMap(Map<String, dynamic>.from(m)))
          .toList();
    }
    return const [];
  }

  Future<void> toggleCloseFriend(String friendUserId) async {
    final myId = _myId;
    if (myId == null || friendUserId == myId) return;

    final nextCf = !_closeFriendIds.contains(friendUserId);
    if (nextCf) {
      _closeFriendIds.add(friendUserId);
    } else {
      _closeFriendIds.remove(friendUserId);
    }
    notifyListeners();

    try {
      if (nextCf) {
        await _client.from('close_friends').insert({
          'owner_id': myId,
          'friend_id': friendUserId,
        });
      } else {
        await _client
            .from('close_friends')
            .delete()
            .eq('owner_id', myId)
            .eq('friend_id', friendUserId);
      }
    } catch (_) {
      if (nextCf) {
        _closeFriendIds.remove(friendUserId);
      } else {
        _closeFriendIds.add(friendUserId);
      }
      notifyListeners();
      rethrow;
    }
  }

  Future<List<UserProfile>> searchPeople(String query) async {
    final myId = _myId;
    if (myId == null) return const [];
    final q = ChatService.sanitizeSearchQuery(query);
    final tagMatch = RegExp(r'^#?(\d{1,9})$').firstMatch(query.trim());
    final memberNum =
        tagMatch != null ? int.tryParse(tagMatch.group(1)!) : null;
    final orFilter = (memberNum != null && memberNum > 0)
        ? 'username.ilike.%$q%,display_name.ilike.%$q%,member_number.eq.$memberNum'
        : 'username.ilike.%$q%,display_name.ilike.%$q%';

    final rows = q.isEmpty
        ? await _client
            .from('profiles')
            .select(AuthService.publicProfileColumns)
            .neq('id', myId)
            .order('member_number', ascending: true)
            .limit(40)
        : await _client
            .from('profiles')
            .select(AuthService.publicProfileColumns)
            .neq('id', myId)
            .or(orFilter)
            .order('username')
            .limit(40);

    return rows.map((r) => UserProfile.fromMap(r)).toList();
  }

  Future<List<UserProfile>> loadProfilesByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final rows = await _client
        .from('profiles')
        .select(AuthService.publicProfileColumns)
        .inFilter('id', ids)
        .order('display_name');
    return rows.map((r) => UserProfile.fromMap(r)).toList();
  }

  Future<UserProfile?> findProfileByUsername(String username) async {
    final clean = username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    if (clean.isEmpty) return null;
    final row = await _client
        .from('profiles')
        .select(AuthService.publicProfileColumns)
        .eq('username', clean)
        .maybeSingle();
    if (row == null) return null;
    return UserProfile.fromMap(row);
  }

  Future<ProfileSocialStats> loadProfileSocialStats(String userId) async {
    final res = await _client.rpc(
      'get_profile_social_stats',
      params: {'p_user_id': userId},
    );
    if (res is Map) {
      return ProfileSocialStats.fromMap(Map<String, dynamic>.from(res));
    }
    return const ProfileSocialStats();
  }

  Future<List<FeedPost>> loadUserPosts(String userId) async {
    final myId = _myId;
    if (myId == null) return const [];
    final rows = await _client
        .from('feed_posts')
        .select(_postSelect)
        .eq('author_id', userId)
        .order('created_at', ascending: false)
        .limit(100);
    final parsed = rows
        .map(
          (r) => FeedPost.fromMap(
            Map<String, dynamic>.from(r as Map),
            myUserId: myId,
          ),
        )
        .toList();
    return _hydrateQuotedPosts(parsed);
  }

  Future<FeedReportResult> reportPost({
    required String postId,
    required FeedReportReason reason,
    String details = '',
  }) async {
    final res = await _client.rpc(
      'report_feed_post',
      params: {
        'p_post_id': postId,
        'p_reason': reason.dbValue,
        'p_details': details.trim(),
      },
    );
    final result = res is Map
        ? FeedReportResult.fromMap(Map<String, dynamic>.from(res))
        : const FeedReportResult(
            reportCount: 1,
            movedToReview: false,
            moderationStatus: 'active',
          );
    _reportedPostIds.add(postId);
    if (result.movedToReview) {
      _posts = _posts.where((p) => p.id != postId).toList();
    }
    notifyListeners();
    return result;
  }

  Future<List<ModReviewPostItem>> loadReviewQueuePosts() async {
    final myId = _myId;
    if (myId == null || authService.currentProfile?.isModerator != true) {
      return const [];
    }
    final postRows = await _client
        .from('feed_posts')
        .select(_postSelect)
        .or('moderation_status.eq.under_review,report_count.gt.0')
        .order('report_count', ascending: false)
        .order('updated_at', ascending: false)
        .limit(100);
    if (postRows.isEmpty) return const [];

    final parsedPosts = postRows
        .map(
          (r) => FeedPost.fromMap(
            Map<String, dynamic>.from(r as Map),
            myUserId: myId,
          ),
        )
        .toList();
    final hydrated = await _hydrateQuotedPosts(parsedPosts);
    final postIds = hydrated.map((p) => p.id).toList();

    final reportRows = await _client
        .from('feed_post_reports')
        .select(
          '*, profiles!feed_post_reports_reporter_id_fkey(${AuthService.publicProfileColumns})',
        )
        .inFilter('post_id', postIds)
        .eq('status', 'open')
        .order('created_at', ascending: false);

    final reportsByPost = <String, List<FeedPostReport>>{};
    for (final raw in reportRows) {
      final rep = FeedPostReport.fromMap(Map<String, dynamic>.from(raw as Map));
      reportsByPost.putIfAbsent(rep.postId, () => []).add(rep);
    }

    return hydrated
        .map(
          (p) => ModReviewPostItem(
            post: p,
            reports: reportsByPost[p.id] ?? const [],
          ),
        )
        .toList();
  }

  Future<void> modApprovePost(String postId) async {
    await _client.rpc(
      'mod_review_feed_post',
      params: {'p_post_id': postId, 'p_action': 'approve'},
    );
    await refreshFeed();
  }

  Future<void> modDeleteReportedPost(FeedPost post) async {
    if (post.hasMedia ||
        post.driveFileId != null ||
        post.thumbDriveFileId != null) {
      try {
        await _client.functions.invoke(
          'feed-media',
          body: {'action': 'delete_post_media', 'postId': post.id},
        );
      } catch (_) {}
    }
    await _client.rpc(
      'mod_review_feed_post',
      params: {'p_post_id': post.id, 'p_action': 'delete'},
    );
    final prefix = '${post.id}::';
    _mediaCache
        .removeWhere((key, _) => key == post.id || key.startsWith(prefix));
    _videoCache
        .removeWhere((key, _) => key == post.id || key.startsWith(prefix));
    _posts = _posts.where((p) => p.id != post.id).toList();
    notifyListeners();
  }

  static Future<int> modCountReviewPosts() async {
    try {
      final res = await Supabase.instance.client.rpc('mod_count_review_posts');
      if (res is num) return res.toInt();
      return 0;
    } catch (_) {
      return 0;
    }
  }

  void _replacePost(FeedPost updated) {
    final idx = _posts.indexWhere((p) => p.id == updated.id);
    if (idx != -1) {
      final copy = List<FeedPost>.from(_posts);
      copy[idx] = updated;
      _posts = copy;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _socialRealtimeChannel?.unsubscribe();
    _socialRealtimeChannel = null;
    onSocialNotification = null;
    _posts = [];
    _followingIds.clear();
    _followerIds.clear();
    _closeFriendIds.clear();
    _reportedPostIds.clear();
    _activeHashtag = null;
    _mediaCache.clear();
    _videoCache.clear();
    _inFlightMedia.clear();
    _actorNameCache.clear();
    _notifiedSocialKeys.clear();
    super.dispose();
  }
}
