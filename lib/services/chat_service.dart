import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'auth_service.dart';
import 'crypto_service.dart';
import 'image_metadata_stripper.dart';
import 'notification_service.dart';
import 'profanity_filter_service.dart';
import 'secure_key_store.dart';
import 'web_bridge.dart';

class ChatService extends ChangeNotifier {
  final AuthService authService;
  final Uuid _uuid = const Uuid();

  ChatService({required this.authService});

  SupabaseClient get _client => Supabase.instance.client;

  List<ConversationItem> _conversations = [];
  final Map<String, List<ChatMessage>> _messagesByConv = {};
  final Map<String, Uint8List> _epochKeyMemoryCache = {};
  final Map<String, Uint8List> _mediaMemoryCache = {};
  final Map<String, Set<String>> _typingUsersByConv = {};
  final Map<String, Timer> _typingExpiryTimers = {};
  final Map<String, RealtimeChannel> _typingChannels = {};
  final Map<String, Map<String, GroupModerationState>> _moderationByConv = {};
  final Map<String, Map<String, MessageReaction>> _reactionsByMessage = {};
  final Set<String> _blockedByMe = {};
  final Set<String> _blockedMe = {};
  final Set<String> _hiddenMessageIds = {};
  final Map<String, DateTime?> _clearedBeforeByConv = {};
  final Map<String, DateTime> _locallyHiddenAtByConv = {};

  RealtimeChannel? _dbRealtimeChannel;
  String? _activeConversationId;
  bool _isLoadingConversations = false;
  int _refreshConversationsSeq = 0;

  List<ConversationItem> get conversations => _conversations;
  bool get isLoadingConversations => _isLoadingConversations;
  String? get activeConversationId => _activeConversationId;

  List<ChatMessage> messagesFor(String conversationId) {
    final list = _messagesByConv[conversationId];
    if (list == null || list.isEmpty) return const [];
    final clearedBefore = _clearedBeforeByConv[conversationId];
    if (_hiddenMessageIds.isEmpty && clearedBefore == null) return list;
    return list.where((m) {
      if (_hiddenMessageIds.contains(m.id)) return false;
      if (clearedBefore != null && !m.createdAt.isAfter(clearedBefore)) {
        return false;
      }
      return true;
    }).toList();
  }

  List<MessageReaction> reactionsFor(String messageId) {
    final map = _reactionsByMessage[messageId];
    if (map == null || map.isEmpty) return const [];
    final list = map.values.toList()
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    return list;
  }

  String? myReactionFor(String messageId) {
    final uid = _myId;
    if (uid == null) return null;
    return _reactionsByMessage[messageId]?[uid]?.emoji;
  }

  Set<String> typingUsersFor(String conversationId) =>
      _typingUsersByConv[conversationId] ?? const {};

  GroupModerationState? moderationFor(String conversationId, [String? userId]) {
    final uid = userId ?? _myId;
    if (uid == null) return null;
    return _moderationByConv[conversationId]?[uid];
  }

  bool isBlockedByMe(String userId) => _blockedByMe.contains(userId);
  bool hasBlockedMe(String userId) => _blockedMe.contains(userId);
  bool isDmBlocked(String peerUserId) =>
      _blockedByMe.contains(peerUserId) || _blockedMe.contains(peerUserId);

  String? get _myId => authService.currentProfile?.id;
  PrivateKeyBundle? get _myBundle => authService.identityBundle;

  void setActiveConversation(String? conversationId) {
    _activeConversationId = conversationId;
    if (conversationId != null) {
      unawaited(markConversationRead(conversationId));
      unawaited(refreshConversationMembers(conversationId));
      _subscribeTypingChannel(conversationId);
    }
  }

  /// Starts realtime listeners and loads all conversations.
  Future<void> initialize() async {
    await loadHiddenMessages();
    await refreshConversations();
    await loadUserBlocks();
    _startRealtimeListeners();
  }

  Future<void> loadHiddenMessages([String? conversationId]) async {
    final myId = _myId;
    if (myId == null) return;
    try {
      var query = _client
          .from('message_hidden_for_users')
          .select('message_id')
          .eq('user_id', myId);
      if (conversationId != null) {
        query = query.eq('conversation_id', conversationId);
      }
      final rows = await query;
      if (conversationId == null) {
        _hiddenMessageIds.clear();
      }
      for (final row in rows) {
        final mid = row['message_id'] as String?;
        if (mid != null) _hiddenMessageIds.add(mid);
      }
      if (conversationId == null) {
        notifyListeners();
      }
    } catch (_) {}
  }

  void _startRealtimeListeners() {
    _dbRealtimeChannel?.unsubscribe();
    final myId = _myId;
    if (myId == null) return;

    _dbRealtimeChannel = _client.channel('ekipchat-db-$myId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'messages',
        callback: (payload) => _handleIncomingMessageEvent(payload.newRecord),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'messages',
        callback: (payload) => _handleUpdatedMessageEvent(payload.newRecord),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'conversation_members',
        callback: (payload) => unawaited(_handleMemberChangeEvent(payload)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'conversations',
        callback: (_) => refreshConversations(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'group_moderation_states',
        callback: (payload) {
          final cid = (payload.newRecord['conversation_id'] ??
              payload.oldRecord['conversation_id']) as String?;
          if (cid != null) {
            unawaited(loadModerationStates(cid));
          }
        },
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'conversation_key_envelopes',
        callback: (payload) {
          if (payload.newRecord['recipient_id'] == myId) {
            final convId = payload.newRecord['conversation_id'] as String?;
            if (convId != null) {
              loadMessages(convId);
            }
          }
        },
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'message_reactions',
        callback: (payload) => unawaited(_handleReactionEvent(payload)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'user_blocks',
        callback: _handleUserBlockEvent,
      )
      ..subscribe();
  }

  Future<void> loadUserBlocks() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('user_blocks')
          .select('blocker_id, blocked_id');
      final byMe = <String>{};
      final blockedMe = <String>{};
      for (final row in rows) {
        final blockerId = row['blocker_id'] as String?;
        final blockedId = row['blocked_id'] as String?;
        if (blockerId == myId && blockedId != null) {
          byMe.add(blockedId);
        } else if (blockedId == myId && blockerId != null) {
          blockedMe.add(blockerId);
        }
      }
      _blockedByMe
        ..clear()
        ..addAll(byMe);
      _blockedMe
        ..clear()
        ..addAll(blockedMe);
      notifyListeners();
    } catch (_) {
      // user_blocks table may not exist until migration 009 is applied.
    }
  }

  void _handleUserBlockEvent(PostgresChangePayload payload) {
    final myId = _myId;
    if (myId == null) return;
    if (payload.eventType == PostgresChangeEvent.delete) {
      final blockerId = payload.oldRecord['blocker_id'] as String?;
      final blockedId = payload.oldRecord['blocked_id'] as String?;
      if (blockerId == myId && blockedId != null) {
        if (_blockedByMe.remove(blockedId)) notifyListeners();
      } else if (blockedId == myId && blockerId != null) {
        if (_blockedMe.remove(blockerId)) notifyListeners();
      } else {
        unawaited(loadUserBlocks());
      }
      return;
    }
    final blockerId = payload.newRecord['blocker_id'] as String?;
    final blockedId = payload.newRecord['blocked_id'] as String?;
    if (blockerId == myId && blockedId != null) {
      if (_blockedByMe.add(blockedId)) notifyListeners();
    } else if (blockedId == myId && blockerId != null) {
      if (_blockedMe.add(blockerId)) notifyListeners();
    }
  }

  Future<void> blockUser(String targetUserId) async {
    final myId = _client.auth.currentUser?.id ?? _myId;
    if (myId == null) {
      throw StateError('Oturum bulunamadı.');
    }
    if (targetUserId == myId) return;
    try {
      await _client.from('user_blocks').insert({
        'blocker_id': myId,
        'blocked_id': targetUserId,
      });
    } on PostgrestException catch (e) {
      // 23505 = unique_violation (user is already blocked)
      if (e.code != '23505') rethrow;
    }
    _blockedByMe.add(targetUserId);
    notifyListeners();
  }

  Future<void> unblockUser(String targetUserId) async {
    final myId = _client.auth.currentUser?.id ?? _myId;
    if (myId == null) {
      throw StateError('Oturum bulunamadı.');
    }
    if (targetUserId == myId) return;
    await _client
        .from('user_blocks')
        .delete()
        .eq('blocker_id', myId)
        .eq('blocked_id', targetUserId);
    _blockedByMe.remove(targetUserId);
    notifyListeners();
  }

  static String formatBlockError(Object error, {required String fallback}) {
    if (error is PostgrestException) {
      final code = error.code;
      if (code == '42P01' || code == 'PGRST205') {
        return '$fallback (Veritabanı tablosu eksik: 009_user_blocks.sql çalıştırılmalı)';
      }
      if (code == '42501') {
        return '$fallback (Yetki reddedildi: 009_user_blocks.sql RLS/izinlerini kontrol edin)';
      }
      if (error.message.isNotEmpty) {
        return '$fallback (${error.message})';
      }
    }
    return fallback;
  }

  void _subscribeTypingChannel(String conversationId) {
    if (_typingChannels.containsKey(conversationId)) return;
    final channel = _client.channel('typing:$conversationId')
      ..onBroadcast(
        event: 'typing',
        callback: (rawPayload) {
          final payload = rawPayload['payload'] is Map
              ? Map<String, dynamic>.from(rawPayload['payload'] as Map)
              : rawPayload;
          final uid = payload['user_id'] as String?;
          final isTyping = payload['is_typing'] as bool? ?? false;
          if (uid == null || uid == _myId) return;

          final timerKey = '${conversationId}_$uid';
          _typingExpiryTimers.remove(timerKey)?.cancel();

          final current =
              Set<String>.from(_typingUsersByConv[conversationId] ?? {});
          if (isTyping) {
            current.add(uid);
            _typingExpiryTimers[timerKey] = Timer(
              const Duration(seconds: 5),
              () {
                _typingExpiryTimers.remove(timerKey);
                final updated =
                    Set<String>.from(_typingUsersByConv[conversationId] ?? {});
                if (updated.remove(uid)) {
                  _typingUsersByConv[conversationId] = updated;
                  notifyListeners();
                }
              },
            );
          } else {
            current.remove(uid);
          }
          _typingUsersByConv[conversationId] = current;
          notifyListeners();
        },
      )
      ..subscribe();
    _typingChannels[conversationId] = channel;
  }

  Future<void> sendTypingIndicator(
    String conversationId, {
    required bool isTyping,
  }) async {
    final myId = _myId;
    if (myId == null) return;
    _subscribeTypingChannel(conversationId);
    final channel = _typingChannels[conversationId];
    if (channel == null) return;
    await channel.sendBroadcastMessage(
      event: 'typing',
      payload: {'user_id': myId, 'is_typing': isTyping},
    );
  }

  Future<void> refreshConversations() async {
    final myId = _myId;
    if (myId == null) return;

    final seq = ++_refreshConversationsSeq;
    _isLoadingConversations = true;
    notifyListeners();

    try {
      final myMemberships = await _client
          .from('conversation_members')
          .select(
            'conversation_id, last_read_at, hidden_at, cleared_before_at, muted_until',
          )
          .eq('user_id', myId);
      if (seq != _refreshConversationsSeq) return;

      final convIds = <String>[];
      final lastReadMap = <String, DateTime>{};
      final hiddenAtMap = <String, DateTime?>{};
      for (final row in myMemberships) {
        final cid = row['conversation_id'] as String;
        convIds.add(cid);
        lastReadMap[cid] =
            DateTime.tryParse(row['last_read_at'] as String? ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0);
        final serverHiddenAt = row['hidden_at'] != null
            ? DateTime.tryParse(row['hidden_at'] as String)
            : null;
        final localHiddenAt = _locallyHiddenAtByConv[cid];
        if (serverHiddenAt != null && localHiddenAt != null) {
          hiddenAtMap[cid] = serverHiddenAt.isAfter(localHiddenAt)
              ? serverHiddenAt
              : localHiddenAt;
        } else {
          hiddenAtMap[cid] = serverHiddenAt ?? localHiddenAt;
        }
        final serverCleared = row['cleared_before_at'] != null
            ? DateTime.tryParse(row['cleared_before_at'] as String)
            : null;
        final localCleared = _clearedBeforeByConv[cid];
        if (serverCleared != null && localCleared != null) {
          _clearedBeforeByConv[cid] = serverCleared.isAfter(localCleared)
              ? serverCleared
              : localCleared;
        } else {
          _clearedBeforeByConv[cid] = serverCleared ?? localCleared;
        }
      }

      if (convIds.isEmpty) {
        if (seq == _refreshConversationsSeq) {
          _conversations = [];
        }
        return;
      }

      final convRows = await _client
          .from('conversations')
          .select()
          .inFilter('id', convIds)
          .order('updated_at', ascending: false);

      final memberRows = await _client
          .from('conversation_members')
          .select('*, profiles(${AuthService.publicProfileColumns})')
          .inFilter('conversation_id', convIds);

      if (seq != _refreshConversationsSeq) return;

      final membersByConv = <String, List<ConversationMember>>{};
      for (final m in memberRows) {
        final member = ConversationMember.fromMap(m);
        membersByConv.putIfAbsent(member.conversationId, () => []).add(member);
      }

      final builtOrNull = await Future.wait<ConversationItem?>(
        convRows.map((c) async {
          final cid = c['id'] as String;
          final members = membersByConv[cid] ?? const [];
          final clearedBefore = _clearedBeforeByConv[cid];
          final hiddenAt = hiddenAtMap[cid];
          final lastRead = lastReadMap[cid] ?? DateTime.now();
          final unreadCutoff =
              (clearedBefore != null && clearedBefore.isAfter(lastRead))
                  ? clearedBefore
                  : lastRead;

          // Fetch latest visible messages and unread count in parallel
          final results = await Future.wait<dynamic>([
            _client
                .from('messages')
                .select()
                .eq('conversation_id', cid)
                .order('created_at', ascending: false)
                .limit(10),
            _client
                .from('messages')
                .select('id, mentioned_user_ids')
                .eq('conversation_id', cid)
                .neq('sender_id', myId)
                .gt('created_at', unreadCutoff.toUtc().toIso8601String()),
          ]);

          final latestRows = results[0] as List;
          final unreadRows = results[1] as List;

          ChatMessage? lastMsg;
          for (final row in latestRows) {
            final raw = ChatMessage.fromMap(row as Map<String, dynamic>);
            if (_hiddenMessageIds.contains(raw.id)) continue;
            if (clearedBefore != null && !raw.createdAt.isAfter(clearedBefore)) {
              continue;
            }
            lastMsg = await _decryptMessageRow(raw, members);
            break;
          }

          if (hiddenAt != null &&
              (lastMsg == null || !lastMsg.createdAt.isAfter(hiddenAt))) {
            return null;
          }
          _locallyHiddenAtByConv.remove(cid);

          var unreadMentions = 0;
          for (final ur in unreadRows) {
            final mList = (ur as Map)['mentioned_user_ids'];
            if (mList is List && mList.contains(myId)) {
              unreadMentions++;
            }
          }

          return ConversationItem(
            id: cid,
            isGroup: c['is_group'] as bool? ?? false,
            title: c['title'] as String?,
            description: c['description'] as String? ?? '',
            avatarColor: c['avatar_color'] as String? ?? '#007AFF',
            avatarUrl: c['avatar_url'] as String?,
            profanityFilterEnabled:
                c['profanity_filter_enabled'] as bool? ?? false,
            allowMemberNameEdit: c['allow_member_name_edit'] as bool? ?? false,
            allowMemberDescEdit: c['allow_member_desc_edit'] as bool? ?? false,
            allowMemberAvatarEdit:
                c['allow_member_avatar_edit'] as bool? ?? false,
            allowMemberAddUsers: c['allow_member_add_users'] as bool? ?? false,
            currentEpoch: (c['current_epoch'] as num?)?.toInt() ?? 1,
            createdBy: c['created_by'] as String?,
            createdAt: DateTime.tryParse(c['created_at'] as String? ?? '') ??
                DateTime.now(),
            updatedAt: DateTime.tryParse(c['updated_at'] as String? ?? '') ??
                DateTime.now(),
            members: members,
            lastMessage: lastMsg,
            unreadCount: unreadRows.length,
            unreadMentionCount: unreadMentions,
          );
        }),
      );
      final built = builtOrNull.whereType<ConversationItem>().toList();

      if (seq != _refreshConversationsSeq) return;
      built.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _conversations = built;
      for (final c in built) {
        _subscribeTypingChannel(c.id);
      }
      unawaited(markConversationsDelivered(convIds));
    } finally {
      if (seq == _refreshConversationsSeq) {
        _isLoadingConversations = false;
        notifyListeners();
      }
    }
  }

  /// Strips PostgREST filter-injection syntax (`,().*%\\`) from user search queries.
  static String sanitizeSearchQuery(String query) {
    return query
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}_. -]', unicode: true), '')
        .trim();
  }

  /// Searches users by username, display name, or registration hashtag (e.g. #001).
  Future<List<UserProfile>> searchUsers(String query) async {
    final myId = _myId;
    if (myId == null) return [];
    final q = sanitizeSearchQuery(query);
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
            .order('username')
            .limit(30)
        : await _client
            .from('profiles')
            .select(AuthService.publicProfileColumns)
            .neq('id', myId)
            .or(orFilter)
            .order('username')
            .limit(30);

    return rows.map((r) => UserProfile.fromMap(r)).toList();
  }

  /// Finds or creates a 1-to-1 DM and initializes Epoch 1 E2EE envelopes if missing.
  void _upsertLocalConversation(ConversationItem item) {
    final idx = _conversations.indexWhere((c) => c.id == item.id);
    if (idx != -1) {
      final next = List<ConversationItem>.from(_conversations);
      next[idx] = item;
      next.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _conversations = next;
    } else {
      _conversations = [item, ..._conversations]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    _subscribeTypingChannel(item.id);
    notifyListeners();
  }

  Future<ConversationItem> _fetchSingleConversation(
    String convId, {
    List<UserProfile> fallbackProfiles = const [],
  }) async {
    final c = await _client
        .from('conversations')
        .select()
        .eq('id', convId)
        .single();
    final memberRows = await _client
        .from('conversation_members')
        .select('*, profiles(${AuthService.publicProfileColumns})')
        .eq('conversation_id', convId);

    final members = memberRows
        .map((m) => ConversationMember.fromMap(Map<String, dynamic>.from(m as Map)))
        .toList();

    if (members.isEmpty && fallbackProfiles.isNotEmpty) {
      final now = DateTime.now();
      for (final p in fallbackProfiles) {
        members.add(
          ConversationMember(
            conversationId: convId,
            userId: p.id,
            role: 'admin',
            lastReadAt: now,
            profile: p,
          ),
        );
      }
    }

    return ConversationItem(
      id: convId,
      isGroup: c['is_group'] as bool? ?? false,
      title: c['title'] as String?,
      description: c['description'] as String? ?? '',
      avatarColor: c['avatar_color'] as String? ?? '#007AFF',
      avatarUrl: c['avatar_url'] as String?,
      profanityFilterEnabled: c['profanity_filter_enabled'] as bool? ?? false,
      allowMemberNameEdit: c['allow_member_name_edit'] as bool? ?? false,
      allowMemberDescEdit: c['allow_member_desc_edit'] as bool? ?? false,
      allowMemberAvatarEdit: c['allow_member_avatar_edit'] as bool? ?? false,
      allowMemberAddUsers: c['allow_member_add_users'] as bool? ?? false,
      currentEpoch: (c['current_epoch'] as num?)?.toInt() ?? 1,
      createdBy: c['created_by'] as String?,
      createdAt:
          DateTime.tryParse(c['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt:
          DateTime.tryParse(c['updated_at'] as String? ?? '') ?? DateTime.now(),
      members: members,
    );
  }

  Future<ConversationItem> createOrOpenDm(UserProfile peer) async {
    final myProfile = authService.currentProfile;
    final myBundle = _myBundle;
    if (myProfile == null || myBundle == null) {
      throw StateError('Oturum açık değil.');
    }

    final convId = await _client.rpc<String>(
      'create_or_get_dm',
      params: {'p_peer_id': peer.id},
    );

    // Server RPC clears hidden_at for us; clear local hidden tombstone too
    // so the conversation is never filtered out by stale local memory.
    _locallyHiddenAtByConv.remove(convId);

    // Ensure Epoch 1 envelope exists for both participants
    final existingEnv = await _client
        .from('conversation_key_envelopes')
        .select('id')
        .eq('conversation_id', convId)
        .eq('epoch', 1)
        .eq('recipient_id', myProfile.id)
        .maybeSingle();

    if (existingEnv == null) {
      await _distributeNewEpochKey(
        conversationId: convId,
        epoch: 1,
        recipients: [myProfile, peer],
      );
    }

    final existing = _conversations.cast<ConversationItem?>().firstWhere(
          (c) => c?.id == convId,
          orElse: () => null,
        );
    final item = existing ??
        await _fetchSingleConversation(
          convId,
          fallbackProfiles: [myProfile, peer],
        );
    _upsertLocalConversation(item);
    unawaited(refreshConversations());
    return item;
  }

  /// Creates an E2EE group conversation and distributes Epoch 1 keys to all members.
  Future<ConversationItem> createGroup({
    required String title,
    String description = '',
    String avatarColor = '#007AFF',
    required List<UserProfile> members,
  }) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) throw StateError('Oturum açık değil.');

    final memberIds = members.map((m) => m.id).toSet().toList();
    final convId = await _client.rpc<String>(
      'create_group_conversation',
      params: {
        'p_title': title.trim(),
        'p_member_ids': memberIds,
        'p_description': description.trim(),
        'p_avatar_color': avatarColor,
      },
    );

    final allRecipients = <UserProfile>[
      myProfile,
      ...members.where((m) => m.id != myProfile.id),
    ];

    await _distributeNewEpochKey(
      conversationId: convId,
      epoch: 1,
      recipients: allRecipients,
    );

    // Send encrypted system message announcing group creation
    await sendMessage(
      conversationId: convId,
      messageType: 'system',
      text: '${myProfile.displayName} "$title" grubunu oluşturdu.',
    );

    _locallyHiddenAtByConv.remove(convId);
    final item = await _fetchSingleConversation(
      convId,
      fallbackProfiles: allRecipients,
    );
    _upsertLocalConversation(item);
    unawaited(refreshConversations());
    return item;
  }

  Future<void> _distributeNewEpochKey({
    required String conversationId,
    required int epoch,
    required List<UserProfile> recipients,
  }) async {
    final myProfile = authService.currentProfile;
    final myBundle = _myBundle;
    if (myProfile == null || myBundle == null) return;

    final epochKey = CryptoService.randomBytes(32);
    final envelopes = <Map<String, dynamic>>[];

    for (final recipient in recipients) {
      final wrapped = await CryptoService.wrapEpochKey(
        epochKey: epochKey,
        myBundle: myBundle,
        recipientDhPubB64: recipient.identityDhPub,
        conversationId: conversationId,
        epoch: epoch,
      );
      envelopes.add({
        'conversation_id': conversationId,
        'epoch': epoch,
        'recipient_id': recipient.id,
        'sender_id': myProfile.id,
        'sender_dh_pub': myBundle.dhPublicB64,
        'encrypted_epoch_key': wrapped.encryptedEpochKey,
        'nonce': wrapped.nonce,
      });
    }

    await _client.from('conversation_key_envelopes').upsert(
          envelopes,
          onConflict: 'conversation_id,epoch,recipient_id',
          ignoreDuplicates: true,
        );

    _epochKeyMemoryCache['${conversationId}_$epoch'] = epochKey;
    await SecureKeyStore.saveEpochKey(
      userId: myProfile.id,
      conversationId: conversationId,
      epoch: epoch,
      epochKey: epochKey,
    );
  }

  Future<Uint8List?> getEpochKey(String conversationId, int epoch) async {
    final myId = _myId;
    final myBundle = _myBundle;
    if (myId == null || myBundle == null) return null;

    final memKey = '${conversationId}_$epoch';
    final cached = _epochKeyMemoryCache[memKey];
    if (cached != null) return cached;

    final diskKey = await SecureKeyStore.loadEpochKey(
      userId: myId,
      conversationId: conversationId,
      epoch: epoch,
    );
    if (diskKey != null) {
      _epochKeyMemoryCache[memKey] = diskKey;
      return diskKey;
    }

    final envelope = await _client
        .from('conversation_key_envelopes')
        .select()
        .eq('conversation_id', conversationId)
        .eq('epoch', epoch)
        .eq('recipient_id', myId)
        .maybeSingle();

    if (envelope == null) return null;

    try {
      final unwrapped = await CryptoService.unwrapEpochKey(
        encryptedEpochKeyB64: envelope['encrypted_epoch_key'] as String,
        nonceB64: envelope['nonce'] as String,
        myBundle: myBundle,
        senderDhPubB64: envelope['sender_dh_pub'] as String,
        conversationId: conversationId,
        epoch: epoch,
      );
      _epochKeyMemoryCache[memKey] = unwrapped;
      await SecureKeyStore.saveEpochKey(
        userId: myId,
        conversationId: conversationId,
        epoch: epoch,
        epochKey: unwrapped,
      );
      return unwrapped;
    } catch (_) {
      return null;
    }
  }

  Future<List<ChatMessage>> loadMessages(String conversationId) async {
    final memberRows = await _client
        .from('conversation_members')
        .select('*, profiles(${AuthService.publicProfileColumns})')
        .eq('conversation_id', conversationId);
    final members =
        memberRows.map((m) => ConversationMember.fromMap(m)).toList();

    final myId = _myId;
    if (myId != null) {
      for (final m in members) {
        if (m.userId == myId) {
          _clearedBeforeByConv[conversationId] = m.clearedBeforeAt;
          break;
        }
      }
    }

    final convIdx = _conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1) {
      _conversations[convIdx] =
          _conversations[convIdx].copyWith(members: members);
    }

    await loadHiddenMessages(conversationId);
    await loadModerationStates(conversationId);
    await loadReactions(conversationId);

    final rows = await _client
        .from('messages')
        .select()
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: true)
        .limit(200);

    final decrypted = <ChatMessage>[];
    for (final r in rows) {
      decrypted.add(await _decryptMessageRow(ChatMessage.fromMap(r), members));
    }

    _messagesByConv[conversationId] = decrypted;
    notifyListeners();
    if (_activeConversationId == conversationId) {
      unawaited(markConversationRead(conversationId));
    }
    return decrypted;
  }

  Future<ChatMessage> _decryptMessageRow(
    ChatMessage raw,
    List<ConversationMember> members,
  ) async {
    if (raw.isDeleted) {
      return raw.copyWith(
        payload: const DecryptedPayload(text: ''),
        signatureVerified: true,
      );
    }

    final epochKey = await getEpochKey(raw.conversationId, raw.epoch);
    if (epochKey == null) {
      return raw.copyWith(decryptionFailed: true);
    }

    String? senderSignPub;
    for (final m in members) {
      if (m.userId == raw.senderId && m.profile != null) {
        senderSignPub = m.profile!.identitySignPub;
        break;
      }
    }
    senderSignPub ??= await _fetchSignPubFallback(raw.senderId);

    try {
      final res = await CryptoService.decryptAndVerifyMessage(
        message: raw,
        epochKey: epochKey,
        senderSignPubB64: senderSignPub,
      );
      var payload = res.payload;
      final conv = _conversations.cast<ConversationItem?>().firstWhere(
            (c) => c?.id == raw.conversationId,
            orElse: () => null,
          );
      if (conv?.isGroup == true &&
          conv?.profanityFilterEnabled == true &&
          raw.messageType != 'system' &&
          raw.messageType != 'call' &&
          payload.text.isNotEmpty) {
        final filtered = ProfanityFilterService.filterText(payload.text);
        if (filtered.containsProfanity) {
          payload = DecryptedPayload(
            text: filtered.cleanedText,
            storagePath: payload.storagePath,
            fileKeyB64: payload.fileKeyB64,
            fileNonceB64: payload.fileNonceB64,
            fileName: payload.fileName,
            mimeType: payload.mimeType,
            fileSize: payload.fileSize,
            durationMs: payload.durationMs,
            callIsVideo: payload.callIsVideo,
            callStatus: payload.callStatus,
            callDurationSec: payload.callDurationSec,
            pollId: payload.pollId,
          );
        }
      }
      return raw.copyWith(
        payload: payload,
        signatureVerified: res.signatureVerified,
        decryptionFailed: false,
      );
    } catch (_) {
      return raw.copyWith(decryptionFailed: true);
    }
  }

  final Map<String, String> _signPubCache = {};
  Future<String?> _fetchSignPubFallback(String userId) async {
    if (_signPubCache.containsKey(userId)) return _signPubCache[userId];
    try {
      final row = await _client
          .from('profiles')
          .select('identity_sign_pub')
          .eq('id', userId)
          .maybeSingle();
      final pub = row?['identity_sign_pub'] as String?;
      if (pub != null) _signPubCache[userId] = pub;
      return pub;
    } catch (_) {
      return null;
    }
  }

  Future<void> loadModerationStates(String conversationId) async {
    try {
      final rows = await _client
          .from('group_moderation_states')
          .select()
          .eq('conversation_id', conversationId);
      final map = <String, GroupModerationState>{};
      for (final r in rows) {
        final state = GroupModerationState.fromMap(r);
        map[state.userId] = state;
      }
      _moderationByConv[conversationId] = map;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setGroupProfanityFilter(
    String conversationId,
    bool enabled,
  ) async {
    await _client.rpc<bool>(
      'set_group_profanity_filter',
      params: {'p_conv_id': conversationId, 'p_enabled': enabled},
    );
    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text: enabled
          ? 'Grup yöneticisi küfür filtresini açtı. Küfürler ### ile gizlenecek ve ihlallerde artan susturma/ban uygulanacak.'
          : 'Grup yöneticisi küfür filtresini kapattı.',
    );
    await refreshConversations();
  }

  Future<void> clearMemberModeration(
    String conversationId,
    UserProfile member,
  ) async {
    await _client.rpc<void>(
      'clear_member_moderation',
      params: {
        'p_conv_id': conversationId,
        'p_target_user_id': member.id,
      },
    );
    await loadModerationStates(conversationId);
    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text: 'Grup yöneticisi ${member.displayName} üzerindeki susturma/ban cezasını kaldırdı.',
    );
  }

  /// Extracts mentioned member user IDs (`@username` or `@herkes` / `@everyone`)
  /// from [text] so servers can route notifications without decrypting message bodies.
  static List<String> extractMentionedUserIds(
    String text,
    List<ConversationMember> members, {
    String? excludeUserId,
  }) {
    if (text.trim().isEmpty || members.isEmpty) return const [];
    final regex = RegExp(
      r'(?:^|[\s(,.:;!?/\[\]{"\x27])@([a-zA-Z0-9_.]{3,24})',
    );
    final handles = <String>{};
    for (final m in regex.allMatches(text)) {
      final h = m.group(1)?.toLowerCase();
      if (h != null && h.isNotEmpty) handles.add(h);
    }
    if (handles.isEmpty) return const [];

    final mentionAll =
        handles.contains('herkes') || handles.contains('everyone');
    final result = <String>{};
    for (final member in members) {
      if (excludeUserId != null && member.userId == excludeUserId) continue;
      if (mentionAll) {
        result.add(member.userId);
        continue;
      }
      final uname = member.profile?.username.toLowerCase();
      if (uname != null && handles.contains(uname)) {
        result.add(member.userId);
      }
    }
    return result.toList();
  }

  Future<ModerationPenaltyResult?> sendPollMessage({
    required String conversationId,
    required String pollId,
    required String question,
    String? replyToId,
  }) {
    final preview = '📊 ${question.trim()}';
    return sendMessage(
      conversationId: conversationId,
      messageType: 'poll',
      text: preview,
      replyToId: replyToId,
      customPayload: DecryptedPayload(
        text: preview,
        pollId: pollId,
      ),
    );
  }

  Future<ModerationPenaltyResult?> sendMessage({
    required String conversationId,
    required String text,
    String messageType = 'text',
    String? replyToId,
    DecryptedPayload? customPayload,
  }) async {
    final myId = _myId;
    final myBundle = _myBundle;
    if (myId == null || myBundle == null) return null;

    final convRow = await _client
        .from('conversations')
        .select('current_epoch, is_group, profanity_filter_enabled')
        .eq('id', conversationId)
        .single();
    final currentEpoch = (convRow['current_epoch'] as num).toInt();
    final isGroup = convRow['is_group'] as bool? ?? false;
    final filterOn = convRow['profanity_filter_enabled'] as bool? ?? false;

    var epochKey = await getEpochKey(conversationId, currentEpoch);
    if (epochKey == null) {
      // Fallback: ensure key exists if DM was initiated by other side before key wrap
      final memberRows = await _client
          .from('conversation_members')
          .select('*, profiles(${AuthService.publicProfileColumns})')
          .eq('conversation_id', conversationId);
      final profiles = memberRows
          .map((m) => ConversationMember.fromMap(m).profile)
          .whereType<UserProfile>()
          .toList();
      await _distributeNewEpochKey(
        conversationId: conversationId,
        epoch: currentEpoch,
        recipients: profiles,
      );
      epochKey = await getEpochKey(conversationId, currentEpoch);
    }
    if (epochKey == null) {
      throw StateError('Konuşma şifreleme anahtarı bulunamadı.');
    }

    var payload = customPayload ?? DecryptedPayload(text: text);
    var hasProfanity = false;
    if (isGroup &&
        filterOn &&
        messageType != 'system' &&
        messageType != 'call' &&
        payload.text.isNotEmpty) {
      final check = ProfanityFilterService.filterText(payload.text);
      if (check.containsProfanity) {
        hasProfanity = true;
        payload = DecryptedPayload(
          text: check.cleanedText,
          storagePath: payload.storagePath,
          fileKeyB64: payload.fileKeyB64,
          fileNonceB64: payload.fileNonceB64,
          fileName: payload.fileName,
          mimeType: payload.mimeType,
          fileSize: payload.fileSize,
          durationMs: payload.durationMs,
          callIsVideo: payload.callIsVideo,
          callStatus: payload.callStatus,
          callDurationSec: payload.callDurationSec,
          pollId: payload.pollId,
        );
      }
    }

    final sealed = await CryptoService.encryptAndSignMessage(
      payload: payload,
      epochKey: epochKey,
      myBundle: myBundle,
      conversationId: conversationId,
      senderId: myId,
      epoch: currentEpoch,
    );

    List<String> mentionedUserIds = const [];
    if (messageType != 'system' &&
        messageType != 'call' &&
        payload.text.isNotEmpty) {
      final localConv = _conversations.cast<ConversationItem?>().firstWhere(
            (c) => c?.id == conversationId,
            orElse: () => null,
          );
      List<ConversationMember> convMembers = localConv?.members ?? const [];
      if (convMembers.isEmpty) {
        final memberRows = await _client
            .from('conversation_members')
            .select('*, profiles(${AuthService.publicProfileColumns})')
            .eq('conversation_id', conversationId);
        convMembers =
            memberRows.map((m) => ConversationMember.fromMap(m)).toList();
      }
      mentionedUserIds = extractMentionedUserIds(
        payload.text,
        convMembers,
        excludeUserId: myId,
      );
    }

    final inserted = await _client
        .from('messages')
        .insert({
          'conversation_id': conversationId,
          'sender_id': myId,
          'epoch': currentEpoch,
          'message_type': messageType,
          'ciphertext': sealed.ciphertext,
          'nonce': sealed.nonce,
          'msg_salt': sealed.msgSalt,
          'signature': sealed.signature,
          'reply_to_id': replyToId,
          if (mentionedUserIds.isNotEmpty)
            'mentioned_user_ids': mentionedUserIds,
        })
        .select()
        .single();

    final msg = ChatMessage.fromMap(inserted).copyWith(
      payload: payload,
      signatureVerified: true,
    );
    _upsertLocalMessage(msg);
    final convIdx = _conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1) {
      _conversations[convIdx] = _conversations[convIdx].copyWith(
        lastMessage: msg,
        updatedAt: msg.createdAt,
      );
      _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      notifyListeners();
    }
    await markConversationRead(conversationId);

    if (hasProfanity) {
      try {
        final res = await _client.rpc<dynamic>(
          'record_profanity_violation',
          params: {'p_conv_id': conversationId},
        );
        await loadModerationStates(conversationId);
        if (res is Map) {
          return ModerationPenaltyResult.fromRpc(
            Map<String, dynamic>.from(res),
            payload.text,
          );
        }
      } catch (_) {}
    }
    return null;
  }

  static const int maxMediaBytes = 25 * 1024 * 1024;

  /// Encrypts binary media locally and uploads ciphertext to private Supabase Storage.
  Future<void> sendEncryptedMedia({
    required String conversationId,
    required Uint8List plainBytes,
    required String messageType, // 'image', 'file', 'audio'
    required String fileName,
    required String mimeType,
    String caption = '',
    int? durationMs,
    String? replyToId,
  }) async {
    if (plainBytes.isEmpty || plainBytes.length > maxMediaBytes) {
      throw StateError('Dosya boş olamaz ve 25 MB sınırını aşamaz.');
    }

    final isImagePayload =
        messageType == 'image' || mimeType.toLowerCase().startsWith('image/');
    final effectiveBytes =
        isImagePayload ? ImageMetadataStripper.strip(plainBytes) : plainBytes;

    final encrypted = await CryptoService.encryptMediaBytes(effectiveBytes);
    final fileId = _uuid.v4();
    final storagePath = '$conversationId/$fileId.enc';

    await _client.storage.from('encrypted-media').uploadBinary(
          storagePath,
          encrypted.encryptedBytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
            upsert: false,
          ),
        );

    final payload = DecryptedPayload(
      text: caption,
      storagePath: storagePath,
      fileKeyB64: encrypted.fileKeyB64,
      fileNonceB64: encrypted.fileNonceB64,
      fileName: fileName,
      mimeType: mimeType,
      fileSize: effectiveBytes.length,
      durationMs: durationMs,
    );

    await sendMessage(
      conversationId: conversationId,
      text: caption,
      messageType: messageType,
      replyToId: replyToId,
      customPayload: payload,
    );
  }

  /// Downloads ciphertext from Supabase Storage and decrypts it locally.
  Future<Uint8List> downloadAndDecryptMedia(DecryptedPayload payload) async {
    final path = payload.storagePath;
    final keyB64 = payload.fileKeyB64;
    final nonceB64 = payload.fileNonceB64;
    if (path == null || keyB64 == null || nonceB64 == null) {
      throw StateError('Medya şifreleme bilgisi eksik.');
    }

    final memCached = _mediaMemoryCache[path];
    if (memCached != null) return memCached;

    final encryptedBytes =
        await _client.storage.from('encrypted-media').download(path);
    final clearBytes = await CryptoService.decryptMediaBytes(
      encryptedBytes: encryptedBytes,
      fileKeyB64: keyB64,
      fileNonceB64: nonceB64,
    );
    _mediaMemoryCache[path] = clearBytes;
    return clearBytes;
  }

  Future<ModerationPenaltyResult?> editMessage({
    required ChatMessage original,
    required String newText,
  }) async {
    final myId = _myId;
    final myBundle = _myBundle;
    if (myId == null || myBundle == null || original.senderId != myId) {
      return null;
    }

    final epochKey = await getEpochKey(original.conversationId, original.epoch);
    if (epochKey == null) return null;

    var finalText = newText;
    var hasProfanity = false;
    final conv = _conversations.cast<ConversationItem?>().firstWhere(
          (c) => c?.id == original.conversationId,
          orElse: () => null,
        );
    if (conv?.isGroup == true && conv?.profanityFilterEnabled == true) {
      final check = ProfanityFilterService.filterText(newText);
      if (check.containsProfanity) {
        hasProfanity = true;
        finalText = check.cleanedText;
      }
    }

    final updatedPayload = DecryptedPayload(
      text: finalText,
      storagePath: original.payload?.storagePath,
      fileKeyB64: original.payload?.fileKeyB64,
      fileNonceB64: original.payload?.fileNonceB64,
      fileName: original.payload?.fileName,
      mimeType: original.payload?.mimeType,
      fileSize: original.payload?.fileSize,
      durationMs: original.payload?.durationMs,
    );

    final sealed = await CryptoService.encryptAndSignMessage(
      payload: updatedPayload,
      epochKey: epochKey,
      myBundle: myBundle,
      conversationId: original.conversationId,
      senderId: myId,
      epoch: original.epoch,
    );

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await _client.from('messages').update({
      'ciphertext': sealed.ciphertext,
      'nonce': sealed.nonce,
      'msg_salt': sealed.msgSalt,
      'signature': sealed.signature,
      'edited_at': nowIso,
    }).eq('id', original.id);

    _upsertLocalMessage(original.copyWith(
      payload: updatedPayload,
      editedAt: DateTime.now(),
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      msgSalt: sealed.msgSalt,
      signature: sealed.signature,
      signatureVerified: true,
    ));

    if (hasProfanity) {
      try {
        final res = await _client.rpc<dynamic>(
          'record_profanity_violation',
          params: {'p_conv_id': original.conversationId},
        );
        await loadModerationStates(original.conversationId);
        if (res is Map) {
          return ModerationPenaltyResult.fromRpc(
            Map<String, dynamic>.from(res),
            finalText,
          );
        }
      } catch (_) {}
    }
    return null;
  }

  void _syncConvLastMessageLocal(String conversationId) {
    final convIdx = _conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx == -1) return;
    final conv = _conversations[convIdx];
    final visible = messagesFor(conversationId);
    if (visible.isNotEmpty) {
      _conversations[convIdx] = conv.copyWith(lastMessage: visible.last);
    } else if (_messagesByConv.containsKey(conversationId) ||
        (conv.lastMessage != null &&
            _hiddenMessageIds.contains(conv.lastMessage!.id))) {
      _conversations[convIdx] = conv.copyWith(clearLastMessage: true);
    }
  }

  Future<void> deleteMessage(ChatMessage original) async {
    final myId = _myId;
    if (myId == null || original.senderId != myId) return;

    await _client.from('messages').update({
      'is_deleted': true,
      'edited_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', original.id);

    _upsertLocalMessage(original.copyWith(
      isDeleted: true,
      payload: const DecryptedPayload(text: ''),
    ));
    _syncConvLastMessageLocal(original.conversationId);
    notifyListeners();
  }

  Future<void> adminDeleteMessage(ChatMessage original) async {
    final myId = _myId;
    if (myId == null) return;

    await _client.rpc<void>(
      'admin_delete_message',
      params: {'p_message_id': original.id},
    );

    _upsertLocalMessage(original.copyWith(
      isDeleted: true,
      deletedByAdmin: original.senderId != myId,
      payload: const DecryptedPayload(text: ''),
    ));
    _syncConvLastMessageLocal(original.conversationId);
    notifyListeners();
  }

  Future<void> deleteMessageForMe(ChatMessage original) async {
    final myId = _myId;
    if (myId == null) return;

    _hiddenMessageIds.add(original.id);
    _syncConvLastMessageLocal(original.conversationId);
    notifyListeners();

    try {
      await _client.from('message_hidden_for_users').upsert(
        {
          'user_id': myId,
          'message_id': original.id,
          'conversation_id': original.conversationId,
        },
        onConflict: 'user_id,message_id',
        ignoreDuplicates: true,
      );
    } catch (_) {
      _hiddenMessageIds.remove(original.id);
      _syncConvLastMessageLocal(original.conversationId);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> restoreMessageForMe(ChatMessage original) async {
    final myId = _myId;
    if (myId == null) return;

    _hiddenMessageIds.remove(original.id);
    _syncConvLastMessageLocal(original.conversationId);
    notifyListeners();

    try {
      await _client
          .from('message_hidden_for_users')
          .delete()
          .eq('user_id', myId)
          .eq('message_id', original.id);
    } catch (_) {
      _hiddenMessageIds.add(original.id);
      _syncConvLastMessageLocal(original.conversationId);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteConversationForMe(String conversationId) async {
    final prevConversations = List<ConversationItem>.from(_conversations);
    final prevMessages = _messagesByConv[conversationId];
    final prevCleared = _clearedBeforeByConv[conversationId];
    final prevActive = _activeConversationId;
    final now = DateTime.now().toUtc();

    // Optimistically remove immediately so Web/desktop UI never needs a second click,
    // and invalidate any in-flight refreshConversations() call.
    _refreshConversationsSeq++;
    _clearedBeforeByConv[conversationId] = now;
    _locallyHiddenAtByConv[conversationId] = now;
    _conversations =
        _conversations.where((c) => c.id != conversationId).toList();
    _messagesByConv.remove(conversationId);
    if (_activeConversationId == conversationId) {
      _activeConversationId = null;
    }
    notifyListeners();

    try {
      await _client.rpc<void>(
        'delete_conversation_for_me',
        params: {'p_conv_id': conversationId},
      );
    } catch (_) {
      _locallyHiddenAtByConv.remove(conversationId);
      if (prevCleared != null) {
        _clearedBeforeByConv[conversationId] = prevCleared;
      } else {
        _clearedBeforeByConv.remove(conversationId);
      }
      _conversations = prevConversations;
      if (prevMessages != null) {
        _messagesByConv[conversationId] = prevMessages;
      }
      _activeConversationId = prevActive;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setConversationMute(
    String conversationId,
    DateTime? mutedUntil,
  ) async {
    final myId = _myId;
    if (myId == null) return;

    await _client.rpc<void>(
      'set_conversation_mute',
      params: {
        'p_conv_id': conversationId,
        'p_muted_until': mutedUntil?.toUtc().toIso8601String(),
      },
    );

    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    if (idx != -1) {
      final conv = _conversations[idx];
      final updatedMembers = conv.members.map((m) {
        if (m.userId == myId) {
          return m.copyWith(
            mutedUntil: mutedUntil,
            clearMutedUntil: mutedUntil == null,
          );
        }
        return m;
      }).toList();
      _conversations[idx] = conv.copyWith(members: updatedMembers);
      notifyListeners();
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    final myId = _myId;
    if (myId == null) return;
    try {
      try {
        await _client.rpc<void>(
          'mark_conversation_read',
          params: {'p_conv_id': conversationId},
        );
      } catch (_) {
        await _client
            .from('conversation_members')
            .update({'last_read_at': DateTime.now().toUtc().toIso8601String()})
            .eq('conversation_id', conversationId)
            .eq('user_id', myId);
      }

      final idx = _conversations.indexWhere((c) => c.id == conversationId);
      if (idx != -1) {
        final conv = _conversations[idx];
        final nowUtc = DateTime.now().toUtc();
        final updatedMembers = conv.members.map((m) {
          if (m.userId == myId) {
            return m.copyWith(
              lastReadAt: m.lastReadAt.isBefore(nowUtc) ? nowUtc : m.lastReadAt,
              lastDeliveredAt: m.lastDeliveredAt == null ||
                      m.lastDeliveredAt!.isBefore(nowUtc)
                  ? nowUtc
                  : m.lastDeliveredAt,
            );
          }
          return m;
        }).toList();
        _conversations[idx] = conv.copyWith(
          unreadCount: 0,
          unreadMentionCount: 0,
          members: updatedMembers,
        );
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> refreshConversationMembers(String conversationId) async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('conversation_members')
          .select('user_id, role, last_read_at, last_delivered_at')
          .eq('conversation_id', conversationId);
      final convIdx = _conversations.indexWhere((c) => c.id == conversationId);
      if (convIdx == -1) return;

      final conv = _conversations[convIdx];
      final byUser = <String, Map<String, dynamic>>{
        for (final r in rows) (r['user_id'] as String): r,
      };
      var changed = false;
      final updatedMembers = conv.members.map((m) {
        final row = byUser[m.userId];
        if (row == null) return m;
        final newRead = DateTime.tryParse(row['last_read_at'] as String? ?? '');
        final newDelivered = row['last_delivered_at'] != null
            ? DateTime.tryParse(row['last_delivered_at'] as String)
            : null;
        final newRole = row['role'] as String?;
        if (newRead != m.lastReadAt ||
            newDelivered != m.lastDeliveredAt ||
            (newRole != null && newRole != m.role)) {
          changed = true;
          return m.copyWith(
            role: newRole,
            lastReadAt: newRead,
            lastDeliveredAt: newDelivered,
          );
        }
        return m;
      }).toList();

      if (changed) {
        _conversations[convIdx] = conv.copyWith(members: updatedMembers);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> markConversationsDelivered(List<String> conversationIds) async {
    final myId = _myId;
    if (myId == null || conversationIds.isEmpty) return;
    try {
      await _client.rpc<void>(
        'mark_conversations_delivered',
        params: {'p_conv_ids': conversationIds},
      );
    } catch (_) {}
  }

  Future<void> _handleMemberChangeEvent(PostgresChangePayload payload) async {
    if (payload.eventType == PostgresChangeEvent.update &&
        payload.newRecord.isNotEmpty) {
      final convId = payload.newRecord['conversation_id'] as String?;
      final userId = payload.newRecord['user_id'] as String?;
      if (convId != null && userId != null) {
        final rawHiddenAt = payload.newRecord['hidden_at'] as String?;
        if (userId == _myId && rawHiddenAt != null) {
          final parsedHiddenAt =
              DateTime.tryParse(rawHiddenAt)?.toUtc() ?? DateTime.now().toUtc();
          final currentConvIdx =
              _conversations.indexWhere((c) => c.id == convId);
          final existingHiddenAt = _locallyHiddenAtByConv[convId];
          if (existingHiddenAt == null ||
              !existingHiddenAt.isAfter(parsedHiddenAt)) {
            _locallyHiddenAtByConv[convId] = parsedHiddenAt;
          }
          if (currentConvIdx != -1) {
            final lastMsg = _conversations[currentConvIdx].lastMessage;
            if (lastMsg == null || !lastMsg.createdAt.isAfter(parsedHiddenAt)) {
              _conversations =
                  _conversations.where((c) => c.id != convId).toList();
              if (_activeConversationId == convId) {
                _activeConversationId = null;
              }
              notifyListeners();
            }
          }
          return;
        }

        final convIdx = _conversations.indexWhere((c) => c.id == convId);
        if (convIdx != -1) {
          final conv = _conversations[convIdx];
          final memberIdx =
              conv.members.indexWhere((m) => m.userId == userId);
          if (memberIdx != -1) {
            final existing = conv.members[memberIdx];
            final newRead = DateTime.tryParse(
              payload.newRecord['last_read_at'] as String? ?? '',
            );
            final newDelivered = payload.newRecord['last_delivered_at'] != null
                ? DateTime.tryParse(
                    payload.newRecord['last_delivered_at'] as String,
                  )
                : null;
            final newRole = payload.newRecord['role'] as String?;
            final updatedMembers = List<ConversationMember>.from(conv.members);
            updatedMembers[memberIdx] = existing.copyWith(
              role: newRole,
              lastReadAt: newRead,
              lastDeliveredAt: newDelivered,
            );
            _conversations[convIdx] = conv.copyWith(members: updatedMembers);
            notifyListeners();
            return;
          }
        }
      }
    }
    await refreshConversations();
  }

  // Group Management Operations with Epoch Rotation
  Future<void> addGroupMembers(
    String conversationId,
    List<UserProfile> newMembers,
  ) async {
    if (newMembers.isEmpty) return;

    final inserts = newMembers
        .map((u) => {
              'conversation_id': conversationId,
              'user_id': u.id,
              'role': 'member',
            })
        .toList();
    await _client.from('conversation_members').upsert(
          inserts,
          onConflict: 'conversation_id,user_id',
          ignoreDuplicates: true,
        );

    final newEpoch = await _client.rpc<int>(
      'bump_conversation_epoch',
      params: {'p_conv_id': conversationId},
    );

    final memberRows = await _client
        .from('conversation_members')
        .select('*, profiles(${AuthService.publicProfileColumns})')
        .eq('conversation_id', conversationId);
    final allProfiles = memberRows
        .map((m) => ConversationMember.fromMap(m).profile)
        .whereType<UserProfile>()
        .toList();

    await _distributeNewEpochKey(
      conversationId: conversationId,
      epoch: newEpoch,
      recipients: allProfiles,
    );

    final names = newMembers.map((m) => m.displayName).join(', ');
    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text: '$names gruba eklendi. (Şifreleme anahtarı yenilendi)',
    );
    await refreshConversations();
  }

  Future<void> removeGroupMember(
    String conversationId,
    UserProfile member,
  ) async {
    await _client
        .from('conversation_members')
        .delete()
        .eq('conversation_id', conversationId)
        .eq('user_id', member.id);

    // Rotate epoch key immediately so removed member cannot decrypt future messages
    final newEpoch = await _client.rpc<int>(
      'bump_conversation_epoch',
      params: {'p_conv_id': conversationId},
    );

    final memberRows = await _client
        .from('conversation_members')
        .select('*, profiles(${AuthService.publicProfileColumns})')
        .eq('conversation_id', conversationId);
    final remainingProfiles = memberRows
        .map((m) => ConversationMember.fromMap(m).profile)
        .whereType<UserProfile>()
        .toList();

    await _distributeNewEpochKey(
      conversationId: conversationId,
      epoch: newEpoch,
      recipients: remainingProfiles,
    );

    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text:
          '${member.displayName} gruptan çıkarıldı. (Şifreleme anahtarı yenilendi)',
    );
    await refreshConversations();
  }

  Future<void> promoteMemberToAdmin(
    String conversationId,
    String userId,
  ) async {
    await _client
        .from('conversation_members')
        .update({'role': 'admin'})
        .eq('conversation_id', conversationId)
        .eq('user_id', userId);
    await refreshConversations();
  }

  Future<void> updateGroupDetails(
    String conversationId, {
    String? title,
    String? description,
    String? avatarColor,
    String? avatarUrl,
    bool clearAvatar = false,
  }) async {
    await _client.rpc<dynamic>(
      'update_group_details',
      params: {
        'p_conv_id': conversationId,
        'p_title': title?.trim(),
        'p_description': description?.trim(),
        'p_avatar_color': avatarColor,
        'p_avatar_url': avatarUrl,
        'p_clear_avatar': clearAvatar,
      },
    );
    await refreshConversations();
  }

  Future<String> uploadGroupAvatar(
    String conversationId,
    Uint8List imageBytes,
  ) async {
    final myId = _myId;
    if (myId == null) {
      throw StateError('Oturum açık değil.');
    }
    final cleanBytes = ImageMetadataStripper.strip(imageBytes);
    if (cleanBytes.isEmpty || cleanBytes.length > AuthService.maxAvatarBytes) {
      throw StateError('Grup fotoğrafı boş olamaz ve 5 MB sınırını aşamaz.');
    }

    final filePath =
        '$myId/group_${conversationId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _client.storage.from('avatars').uploadBinary(
          filePath,
          cleanBytes,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            upsert: true,
          ),
        );
    final publicUrl = _client.storage.from('avatars').getPublicUrl(filePath);
    await updateGroupDetails(conversationId, avatarUrl: publicUrl);
    return publicUrl;
  }

  Future<void> updateGroupSetting(
    String conversationId, {
    required String settingKey,
    required bool allowEveryone,
  }) async {
    final paramName = switch (settingKey) {
      'name' => 'p_allow_member_name_edit',
      'description' => 'p_allow_member_desc_edit',
      'avatar' => 'p_allow_member_avatar_edit',
      'add_users' => 'p_allow_member_add_users',
      _ => throw ArgumentError.value(settingKey, 'settingKey'),
    };
    final settingLabel = switch (settingKey) {
      'name' => 'Grup İsmini Değiştirme',
      'description' => 'Grup Açıklamasını Değiştirme',
      'avatar' => 'Grup Avatarını Değiştirme',
      'add_users' => 'Kullanıcı Ekleme',
      _ => settingKey,
    };
    final valueLabel = allowEveryone ? 'Herkes' : 'Sadece Yöneticiler';

    await _client.rpc<dynamic>(
      'update_group_settings',
      params: {
        'p_conv_id': conversationId,
        paramName: allowEveryone,
      },
    );

    final adminName = authService.currentProfile?.displayName.trim();
    final actor =
        (adminName != null && adminName.isNotEmpty) ? adminName : 'Yönetici';
    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text: '$actor, $settingLabel ayarını $valueLabel olacak şekilde değiştirdi.',
    );
    await refreshConversations();
  }

  Future<void> leaveGroup(String conversationId) async {
    final myProfile = authService.currentProfile;
    if (myProfile == null) return;

    await sendMessage(
      conversationId: conversationId,
      messageType: 'system',
      text: '${myProfile.displayName} gruptan ayrıldı.',
    );

    await _client
        .from('conversation_members')
        .delete()
        .eq('conversation_id', conversationId)
        .eq('user_id', myProfile.id);

    _messagesByConv.remove(conversationId);
    await refreshConversations();
  }

  Future<void> _handleIncomingMessageEvent(Map<String, dynamic> record) async {
    if (record.isEmpty) return;
    final raw = ChatMessage.fromMap(record);

    final convIndex =
        _conversations.indexWhere((c) => c.id == raw.conversationId);
    List<ConversationMember> members =
        convIndex != -1 ? _conversations[convIndex].members : const [];

    if (members.isEmpty) {
      await refreshConversations();
      final refreshedIdx =
          _conversations.indexWhere((c) => c.id == raw.conversationId);
      if (refreshedIdx == -1) return;
      members = _conversations[refreshedIdx].members;
    }

    final decrypted = await _decryptMessageRow(raw, members);
    _upsertLocalMessage(decrypted);

    if (raw.senderId != _myId) {
      final timerKey = '${raw.conversationId}_${raw.senderId}';
      _typingExpiryTimers.remove(timerKey)?.cancel();
      final typingSet = _typingUsersByConv[raw.conversationId];
      if (typingSet != null && typingSet.remove(raw.senderId)) {
        notifyListeners();
      }
    }

    final hiddenOnWeb = kIsWeb && isWebPageHidden();
    if (raw.senderId != _myId &&
        _activeConversationId == raw.conversationId &&
        !hiddenOnWeb) {
      unawaited(markConversationRead(raw.conversationId));
    } else if (raw.senderId != _myId &&
        (_activeConversationId != raw.conversationId || hiddenOnWeb)) {
      unawaited(markConversationsDelivered([raw.conversationId]));
      final conv = _conversations.cast<ConversationItem?>().firstWhere(
            (c) => c?.id == raw.conversationId,
            orElse: () => null,
          );
      final isMuted = conv?.amIMuted(_myId ?? '') ?? false;
      final isMentioned =
          _myId != null && raw.mentionedUserIds.contains(_myId);

      if (!isMuted || isMentioned) {
        final senderName = members
                .cast<ConversationMember?>()
                .firstWhere(
                  (m) => m?.userId == raw.senderId,
                  orElse: () => null,
                )
                ?.profile
                ?.displayName ??
            'Yeni Mesaj';
        final body = switch (raw.messageType) {
          'image' => 'Fotoğraf gönderdi',
          'file' => 'Dosya gönderdi',
          'audio' => 'Sesli mesaj gönderdi',
          'call' => 'Arama',
          _ => (decrypted.payload?.text.isNotEmpty == true)
              ? decrypted.payload!.text
              : 'Şifreli mesaj',
        };
        final notifTitle = (isMentioned && conv?.isGroup == true)
            ? conv!.displayTitle(_myId ?? '')
            : senderName;
        final notifBody = (isMentioned && conv?.isGroup == true)
            ? '$senderName seni etiketledi: $body'
            : body;
        unawaited(NotificationService.showMessageNotification(
          title: notifTitle,
          body: notifBody,
          conversationId: raw.conversationId,
        ));
      }
    }

    await refreshConversations();
  }

  Future<void> _handleUpdatedMessageEvent(Map<String, dynamic> record) async {
    if (record.isEmpty) return;
    final raw = ChatMessage.fromMap(record);
    if (_hiddenMessageIds.contains(raw.id)) return;
    final conv = _conversations.cast<ConversationItem?>().firstWhere(
          (c) => c?.id == raw.conversationId,
          orElse: () => null,
        );
    final decrypted = await _decryptMessageRow(raw, conv?.members ?? const []);
    _upsertLocalMessage(decrypted);
    _syncConvLastMessageLocal(raw.conversationId);
    notifyListeners();
    await refreshConversations();
  }

  void _upsertLocalMessage(ChatMessage msg) {
    final list = List<ChatMessage>.from(_messagesByConv[msg.conversationId] ?? []);
    final idx = list.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      list[idx] = msg;
    } else {
      list.add(msg);
      list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
    _messagesByConv[msg.conversationId] = list;
    notifyListeners();
  }

  Future<void> loadReactions(String conversationId) async {
    try {
      final rows = await _client
          .from('message_reactions')
          .select()
          .eq('conversation_id', conversationId);

      // Clear stale reactions belonging to this conversation before repopulating
      _reactionsByMessage.removeWhere(
        (_, users) => users.values.any((r) => r.conversationId == conversationId),
      );

      for (final row in rows) {
        final decrypted = await _decryptReactionRow(row);
        if (decrypted != null) {
          _reactionsByMessage.putIfAbsent(
            decrypted.messageId,
            () => {},
          )[decrypted.userId] = decrypted;
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<MessageReaction?> _decryptReactionRow(Map<String, dynamic> row) async {
    final msgId = row['message_id'] as String?;
    final convId = row['conversation_id'] as String?;
    final userId = row['user_id'] as String?;
    final ciphertext = row['ciphertext'] as String?;
    final nonce = row['nonce'] as String?;
    final msgSalt = row['msg_salt'] as String?;
    final epoch = (row['epoch'] as num?)?.toInt() ?? 1;
    if (msgId == null ||
        convId == null ||
        userId == null ||
        ciphertext == null ||
        nonce == null ||
        msgSalt == null) {
      return null;
    }

    final epochKey = await getEpochKey(convId, epoch);
    if (epochKey == null) return null;

    try {
      final emoji = await CryptoService.decryptReaction(
        ciphertextB64: ciphertext,
        nonceB64: nonce,
        msgSaltB64: msgSalt,
        epochKey: epochKey,
        conversationId: convId,
        messageId: msgId,
        userId: userId,
        epoch: epoch,
      );
      return MessageReaction(
        messageId: msgId,
        conversationId: convId,
        userId: userId,
        epoch: epoch,
        emoji: emoji,
        updatedAt: DateTime.tryParse(row['updated_at'] as String? ?? '') ??
            DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleReactionEvent(PostgresChangePayload payload) async {
    if (payload.eventType == PostgresChangeEvent.delete) {
      final msgId = payload.oldRecord['message_id'] as String?;
      final userId = payload.oldRecord['user_id'] as String?;
      if (msgId != null && userId != null) {
        _reactionsByMessage[msgId]?.remove(userId);
        if (_reactionsByMessage[msgId]?.isEmpty == true) {
          _reactionsByMessage.remove(msgId);
        }
        notifyListeners();
      }
      return;
    }

    if (payload.newRecord.isEmpty) return;
    final decrypted = await _decryptReactionRow(payload.newRecord);
    if (decrypted != null) {
      _reactionsByMessage.putIfAbsent(
        decrypted.messageId,
        () => {},
      )[decrypted.userId] = decrypted;
      notifyListeners();
    }
  }

  /// Toggles an E2EE emoji reaction on [message]: tapping the same emoji removes it,
  /// while tapping a different emoji replaces the user's reaction.
  Future<void> toggleReaction({
    required ChatMessage message,
    required String emoji,
  }) async {
    final myId = _myId;
    if (myId == null ||
        message.isDeleted ||
        message.messageType == 'system' ||
        message.messageType == 'call') {
      return;
    }
    final cleanEmoji = emoji.trim();
    if (cleanEmoji.isEmpty) return;

    final existing = _reactionsByMessage[message.id]?[myId];
    if (existing != null && existing.emoji == cleanEmoji) {
      _reactionsByMessage[message.id]?.remove(myId);
      if (_reactionsByMessage[message.id]?.isEmpty == true) {
        _reactionsByMessage.remove(message.id);
      }
      notifyListeners();
      try {
        await _client
            .from('message_reactions')
            .delete()
            .eq('message_id', message.id)
            .eq('user_id', myId);
      } catch (e) {
        _reactionsByMessage.putIfAbsent(message.id, () => {})[myId] = existing;
        notifyListeners();
        rethrow;
      }
      return;
    }

    final convRow = await _client
        .from('conversations')
        .select('current_epoch')
        .eq('id', message.conversationId)
        .single();
    final epoch = (convRow['current_epoch'] as num?)?.toInt() ?? message.epoch;
    final epochKey = await getEpochKey(message.conversationId, epoch);
    if (epochKey == null) {
      throw StateError('Konuşma şifreleme anahtarı bulunamadı.');
    }

    final sealed = await CryptoService.encryptReaction(
      emoji: cleanEmoji,
      epochKey: epochKey,
      conversationId: message.conversationId,
      messageId: message.id,
      userId: myId,
      epoch: epoch,
    );

    final optimistic = MessageReaction(
      messageId: message.id,
      conversationId: message.conversationId,
      userId: myId,
      epoch: epoch,
      emoji: cleanEmoji,
      updatedAt: DateTime.now(),
    );
    _reactionsByMessage.putIfAbsent(message.id, () => {})[myId] = optimistic;
    notifyListeners();

    try {
      await _client.from('message_reactions').upsert(
        {
          'message_id': message.id,
          'conversation_id': message.conversationId,
          'user_id': myId,
          'epoch': epoch,
          'ciphertext': sealed.ciphertext,
          'nonce': sealed.nonce,
          'msg_salt': sealed.msgSalt,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        onConflict: 'message_id,user_id',
      );
    } catch (e) {
      if (existing != null) {
        _reactionsByMessage.putIfAbsent(message.id, () => {})[myId] = existing;
      } else {
        _reactionsByMessage[message.id]?.remove(myId);
        if (_reactionsByMessage[message.id]?.isEmpty == true) {
          _reactionsByMessage.remove(message.id);
        }
      }
      notifyListeners();
      rethrow;
    }
  }

  @override
  void dispose() {
    _dbRealtimeChannel?.unsubscribe();
    for (final t in _typingExpiryTimers.values) {
      t.cancel();
    }
    _typingExpiryTimers.clear();
    for (final ch in _typingChannels.values) {
      ch.unsubscribe();
    }
    _typingChannels.clear();
    _epochKeyMemoryCache.clear();
    _mediaMemoryCache.clear();
    _messagesByConv.clear();
    _conversations.clear();
    _moderationByConv.clear();
    _reactionsByMessage.clear();
    _blockedByMe.clear();
    _blockedMe.clear();
    _clearedBeforeByConv.clear();
    _locallyHiddenAtByConv.clear();
    _signPubCache.clear();
    super.dispose();
  }
}
