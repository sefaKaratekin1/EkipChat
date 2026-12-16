import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import 'auth_service.dart';
import 'chat_service.dart';
import 'crypto_service.dart';
import 'image_metadata_stripper.dart';

/// Manages social feed text/photo posts, visibility filters, likes, comments,
/// user follows, private close-friends lists, and encrypted Google Drive / fallback media.
class FeedService extends ChangeNotifier {
  final AuthService authService;

  FeedService({required this.authService});

  static const int maxFeedPhotoBytes = 8 * 1024 * 1024;
  static const int _maxCachedPhotos = 40;

  static const String _postSelect =
      '*, profiles!feed_posts_author_id_fkey(${AuthService.publicProfileColumns}), feed_likes(user_id), feed_comments(id)';
  static const String _commentSelect =
      '*, profiles!feed_comments_author_id_fkey(${AuthService.publicProfileColumns})';

  SupabaseClient get _client => Supabase.instance.client;

  String? get _myId => authService.currentProfile?.id;

  List<FeedPost> _posts = [];
  final Set<String> _followingIds = {};
  final Set<String> _followerIds = {};
  final Set<String> _closeFriendIds = {};
  final Map<String, Uint8List> _mediaCache = {};
  final Map<String, Future<Uint8List>> _inFlightMedia = {};
  bool _isLoading = false;
  String? _error;
  String _activeFilter = 'all'; // 'all' | 'following' | 'close_friends'

  List<FeedPost> get posts => _posts;
  Set<String> get followingIds => _followingIds;
  Set<String> get followerIds => _followerIds;
  Set<String> get closeFriendIds => _closeFriendIds;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String get activeFilter => _activeFilter;

  bool isFollowing(String userId) => _followingIds.contains(userId);
  bool isFollower(String userId) => _followerIds.contains(userId);
  bool isCloseFriend(String userId) => _closeFriendIds.contains(userId);

  Uint8List? getCachedPostImage(String postId) => _mediaCache[postId];

  void _putMediaCache(String postId, Uint8List bytes) {
    _mediaCache.remove(postId);
    _mediaCache[postId] = bytes;
    while (_mediaCache.length > _maxCachedPhotos) {
      _mediaCache.remove(_mediaCache.keys.first);
    }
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
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshFeed({String? filter}) async {
    final myId = _myId;
    if (myId == null) return;
    if (filter != null) {
      _activeFilter = filter;
    }

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      var query = _client.from('feed_posts').select(_postSelect);

      if (_activeFilter == 'following') {
        final authorPool = <String>{myId, ..._followingIds};
        query = query.inFilter('author_id', authorPool.toList());
      } else if (_activeFilter == 'close_friends') {
        query = query.eq('visibility', 'close_friends');
      }

      final rows = await query
          .order('created_at', ascending: false)
          .limit(60);

      _posts = rows
          .map(
            (r) => FeedPost.fromMap(
              Map<String, dynamic>.from(r as Map),
              myUserId: myId,
            ),
          )
          .toList();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> createTextPost({
    required String body,
    required PostVisibility visibility,
  }) =>
      createPost(body: body, visibility: visibility);

  Future<void> createPost({
    required String body,
    required PostVisibility visibility,
    Uint8List? imageBytes,
    String imageMime = 'image/jpeg',
  }) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) {
      throw StateError('Oturum açık değil.');
    }

    final clean = body.trim();
    final hasRawPhoto = imageBytes != null && imageBytes.isNotEmpty;
    if (!hasRawPhoto && clean.isEmpty) {
      throw ArgumentError('Gönderi metni veya fotoğraf eklemelisiniz.');
    }
    if (clean.length > 2000) {
      throw ArgumentError('Gönderi metni en fazla 2000 karakter olabilir.');
    }

    String? uploadedFileRef;
    String? mediaKeyB64;
    String? mediaNonceB64;
    Uint8List? cleanPhoto;

    if (hasRawPhoto) {
      cleanPhoto = ImageMetadataStripper.strip(imageBytes);
      if (cleanPhoto.isEmpty || cleanPhoto.length > maxFeedPhotoBytes) {
        throw ArgumentError('Fotoğraf boş olamaz ve 8 MB sınırını aşamaz.');
      }

      final enc = await CryptoService.encryptMediaBytes(cleanPhoto);
      mediaKeyB64 = enc.fileKeyB64;
      mediaNonceB64 = enc.fileNonceB64;

      try {
        final res = await _client.functions.invoke(
          'feed-media',
          body: {
            'action': 'upload',
            'encryptedB64': base64Encode(enc.encryptedBytes),
          },
        );
        if (res.status >= 400 || res.data is! Map) {
          throw StateError(
            _extractFunctionError(res.data, 'Fotoğraf yüklenemedi.'),
          );
        }
        final fileRef = (res.data['fileRef'] as String? ?? '').trim();
        if (fileRef.isEmpty) {
          throw StateError('Sunucudan dosya referansı dönmedi.');
        }
        uploadedFileRef = fileRef;
      } on FunctionException catch (e) {
        throw StateError(
          _extractFunctionError(e.details, 'Fotoğraf yüklenemedi.'),
        );
      }
    }

    try {
      final inserted = await _client
          .from('feed_posts')
          .insert({
            'author_id': myProfile.id,
            'visibility': visibility.dbValue,
            'media_type': uploadedFileRef != null ? 'image' : 'text',
            'body': clean,
            if (uploadedFileRef != null) 'drive_file_id': uploadedFileRef,
            if (mediaKeyB64 != null) 'media_key': mediaKeyB64,
            if (mediaNonceB64 != null) 'media_nonce': mediaNonceB64,
            if (uploadedFileRef != null) 'media_mime': imageMime,
            'encryption_version': uploadedFileRef != null ? 1 : 0,
          })
          .select(_postSelect)
          .single();

      final created = FeedPost.fromMap(
        Map<String, dynamic>.from(inserted as Map),
        myUserId: myProfile.id,
      );
      if (cleanPhoto != null) {
        _putMediaCache(created.id, cleanPhoto);
      }
      _posts = [created, ..._posts];
      notifyListeners();
    } catch (_) {
      if (uploadedFileRef != null) {
        try {
          await _client.functions.invoke(
            'feed-media',
            body: {'action': 'delete_ref', 'fileRef': uploadedFileRef},
          );
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<Uint8List> loadPostImage(FeedPost post) async {
    final cached = _mediaCache[post.id];
    if (cached != null) return cached;

    final existing = _inFlightMedia[post.id];
    if (existing != null) return existing;

    final future = _fetchAndDecryptPostImage(post);
    _inFlightMedia[post.id] = future;
    try {
      return await future;
    } finally {
      _inFlightMedia.remove(post.id);
    }
  }

  Future<Uint8List> _fetchAndDecryptPostImage(FeedPost post) async {
    final keyB64 = post.mediaKey;
    final nonceB64 = post.mediaNonce;
    if (keyB64 == null || nonceB64 == null || post.driveFileId == null) {
      throw StateError('Gönderi medya anahtarı eksik.');
    }

    try {
      final res = await _client.functions.invoke(
        'feed-media',
        body: {'action': 'download', 'postId': post.id},
      );
      if (res.status >= 400 || res.data is! Map) {
        throw StateError(
          _extractFunctionError(res.data, 'Fotoğraf indirilemedi.'),
        );
      }
      final encryptedB64 = (res.data['encryptedB64'] as String? ?? '').trim();
      if (encryptedB64.isEmpty) {
        throw StateError('Şifreli fotoğraf verisi boş.');
      }

      final clearBytes = await CryptoService.decryptMediaBytes(
        encryptedBytes: base64Decode(encryptedB64),
        fileKeyB64: keyB64,
        fileNonceB64: nonceB64,
      );
      _putMediaCache(post.id, clearBytes);
      return clearBytes;
    } on FunctionException catch (e) {
      throw StateError(
        _extractFunctionError(e.details, 'Fotoğraf indirilemedi.'),
      );
    }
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
      if (target?.driveFileId != null) {
        try {
          await _client.functions.invoke(
            'feed-media',
            body: {'action': 'delete_post_media', 'postId': postId},
          );
        } catch (_) {}
      }
      await _client.from('feed_posts').delete().eq('id', postId);
      _mediaCache.remove(postId);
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
        .map((r) => FeedComment.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<FeedComment> addComment({
    required String postId,
    required String body,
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

    final row = await _client
        .from('feed_comments')
        .insert({
          'post_id': postId,
          'author_id': myProfile.id,
          'body': clean,
        })
        .select(_commentSelect)
        .single();

    final created = FeedComment.fromMap(Map<String, dynamic>.from(row as Map));
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1) {
      _replacePost(_posts[idx].copyWith(commentCount: _posts[idx].commentCount + 1));
    }
    return created;
  }

  Future<void> deleteComment({
    required String postId,
    required String commentId,
  }) async {
    await _client.from('feed_comments').delete().eq('id', commentId);
    final idx = _posts.indexWhere((p) => p.id == postId);
    if (idx != -1 && _posts[idx].commentCount > 0) {
      _replacePost(_posts[idx].copyWith(commentCount: _posts[idx].commentCount - 1));
    }
  }

  Future<void> toggleFollow(String targetUserId) async {
    final myId = _myId;
    if (myId == null || targetUserId == myId) return;

    final nextFollow = !_followingIds.contains(targetUserId);
    if (nextFollow) {
      _followingIds.add(targetUserId);
    } else {
      _followingIds.remove(targetUserId);
    }
    notifyListeners();

    try {
      if (nextFollow) {
        await _client.from('user_follows').insert({
          'follower_id': myId,
          'following_id': targetUserId,
        });
      } else {
        await _client
            .from('user_follows')
            .delete()
            .eq('follower_id', myId)
            .eq('following_id', targetUserId);
      }
      await refreshFeed();
    } catch (_) {
      if (nextFollow) {
        _followingIds.remove(targetUserId);
      } else {
        _followingIds.add(targetUserId);
      }
      notifyListeners();
      rethrow;
    }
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
    _posts = [];
    _followingIds.clear();
    _followerIds.clear();
    _closeFriendIds.clear();
    _mediaCache.clear();
    _inFlightMedia.clear();
    super.dispose();
  }
}
