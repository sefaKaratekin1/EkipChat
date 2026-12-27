import 'dart:convert';
import 'dart:typed_data';

class UserProfile {
  final String id;
  final String username;
  final String displayName;
  final String bio;
  final String avatarColor;
  final String? avatarUrl;
  final int? memberNumber;
  final bool isModerator;
  final String? schoolCode;
  final bool isPrivate;
  final String identityDhPub;
  final String identitySignPub;
  final DateTime lastSeenAt;

  const UserProfile({
    required this.id,
    required this.username,
    required this.displayName,
    required this.bio,
    required this.avatarColor,
    this.avatarUrl,
    this.memberNumber,
    this.isModerator = false,
    this.schoolCode,
    this.isPrivate = false,
    required this.identityDhPub,
    required this.identitySignPub,
    required this.lastSeenAt,
  });

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    final rawSchool = (map['school_code'] as String?)?.trim().toLowerCase();
    return UserProfile(
      id: map['id'] as String,
      username: (map['username'] as String? ?? '').toLowerCase(),
      displayName: map['display_name'] as String? ??
          (map['username'] as String? ?? 'Kullanıcı'),
      bio: map['bio'] as String? ?? '',
      avatarColor: map['avatar_color'] as String? ?? '#007AFF',
      avatarUrl: map['avatar_url'] as String?,
      memberNumber: (map['member_number'] as num?)?.toInt(),
      isModerator: map['is_moderator'] as bool? ?? false,
      schoolCode: (rawSchool != null && rawSchool.isNotEmpty) ? rawSchool : null,
      isPrivate: map['is_private'] as bool? ?? false,
      identityDhPub: map['identity_dh_pub'] as String? ?? '',
      identitySignPub: map['identity_sign_pub'] as String? ?? '',
      lastSeenAt: DateTime.tryParse(map['last_seen_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  UserProfile copyWith({
    String? displayName,
    String? bio,
    String? avatarColor,
    String? avatarUrl,
    bool clearAvatar = false,
    int? memberNumber,
    bool? isModerator,
    String? schoolCode,
    bool? isPrivate,
    DateTime? lastSeenAt,
  }) {
    return UserProfile(
      id: id,
      username: username,
      displayName: displayName ?? this.displayName,
      bio: bio ?? this.bio,
      avatarColor: avatarColor ?? this.avatarColor,
      avatarUrl: clearAvatar ? null : (avatarUrl ?? this.avatarUrl),
      memberNumber: memberNumber ?? this.memberNumber,
      isModerator: isModerator ?? this.isModerator,
      schoolCode: schoolCode ?? this.schoolCode,
      isPrivate: isPrivate ?? this.isPrivate,
      identityDhPub: identityDhPub,
      identitySignPub: identitySignPub,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    );
  }

  /// Registration hashtag formatted as #001, #042, #1000, or null if unavailable.
  String? get memberTag {
    final n = memberNumber;
    if (n == null || n <= 0) return null;
    return '#${n.toString().padLeft(3, '0')}';
  }

  /// Handle combined with registration hashtag (e.g. "@sefa · #001").
  String get handleWithTag {
    final tag = memberTag;
    return tag != null ? '@$username · $tag' : '@$username';
  }

  String get initials {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return username.isNotEmpty ? username[0].toUpperCase() : '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return trimmed.substring(0, trimmed.length >= 2 ? 2 : 1).toUpperCase();
  }
}

class PrivateKeyBundle {
  final Uint8List dhPrivateKey;
  final Uint8List dhPublicKey;
  final Uint8List signPrivateKey;
  final Uint8List signPublicKey;

  const PrivateKeyBundle({
    required this.dhPrivateKey,
    required this.dhPublicKey,
    required this.signPrivateKey,
    required this.signPublicKey,
  });

  String get dhPublicB64 => base64Encode(dhPublicKey);
  String get signPublicB64 => base64Encode(signPublicKey);

  Map<String, dynamic> toJson() => {
        'dh_priv': base64Encode(dhPrivateKey),
        'dh_pub': base64Encode(dhPublicKey),
        'sign_priv': base64Encode(signPrivateKey),
        'sign_pub': base64Encode(signPublicKey),
      };

  factory PrivateKeyBundle.fromJson(Map<String, dynamic> json) {
    return PrivateKeyBundle(
      dhPrivateKey: base64Decode(json['dh_priv'] as String),
      dhPublicKey: base64Decode(json['dh_pub'] as String),
      signPrivateKey: base64Decode(json['sign_priv'] as String),
      signPublicKey: base64Decode(json['sign_pub'] as String),
    );
  }
}

enum MessageDeliveryStatus { sent, delivered, read }

class ConversationMember {
  final String conversationId;
  final String userId;
  final String role;
  final DateTime lastReadAt;
  final DateTime? lastDeliveredAt;
  final DateTime? hiddenAt;
  final DateTime? clearedBeforeAt;
  final DateTime? mutedUntil;
  final UserProfile? profile;

  const ConversationMember({
    required this.conversationId,
    required this.userId,
    required this.role,
    required this.lastReadAt,
    this.lastDeliveredAt,
    this.hiddenAt,
    this.clearedBeforeAt,
    this.mutedUntil,
    this.profile,
  });

  bool get isAdmin => role == 'admin';
  bool get isMuted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());

  ConversationMember copyWith({
    String? role,
    DateTime? lastReadAt,
    DateTime? lastDeliveredAt,
    DateTime? hiddenAt,
    bool clearHiddenAt = false,
    DateTime? clearedBeforeAt,
    DateTime? mutedUntil,
    bool clearMutedUntil = false,
    UserProfile? profile,
  }) {
    return ConversationMember(
      conversationId: conversationId,
      userId: userId,
      role: role ?? this.role,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      lastDeliveredAt: lastDeliveredAt ?? this.lastDeliveredAt,
      hiddenAt: clearHiddenAt ? null : (hiddenAt ?? this.hiddenAt),
      clearedBeforeAt: clearedBeforeAt ?? this.clearedBeforeAt,
      mutedUntil: clearMutedUntil ? null : (mutedUntil ?? this.mutedUntil),
      profile: profile ?? this.profile,
    );
  }

  factory ConversationMember.fromMap(Map<String, dynamic> map) {
    final profileRaw = map['profiles'];
    return ConversationMember(
      conversationId: map['conversation_id'] as String,
      userId: map['user_id'] as String,
      role: map['role'] as String? ?? 'member',
      lastReadAt: DateTime.tryParse(map['last_read_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastDeliveredAt: map['last_delivered_at'] != null
          ? DateTime.tryParse(map['last_delivered_at'] as String)
          : null,
      hiddenAt: map['hidden_at'] != null
          ? DateTime.tryParse(map['hidden_at'] as String)
          : null,
      clearedBeforeAt: map['cleared_before_at'] != null
          ? DateTime.tryParse(map['cleared_before_at'] as String)
          : null,
      mutedUntil: map['muted_until'] != null
          ? DateTime.tryParse(map['muted_until'] as String)
          : null,
      profile: profileRaw is Map<String, dynamic>
          ? UserProfile.fromMap(profileRaw)
          : null,
    );
  }
}

class DecryptedPayload {
  final String text;
  final String? storagePath;
  final String? fileKeyB64;
  final String? fileNonceB64;
  final String? fileName;
  final String? mimeType;
  final int? fileSize;
  final int? durationMs;
  final bool? callIsVideo;
  final String? callStatus;
  final int? callDurationSec;
  final String? pollId;

  const DecryptedPayload({
    this.text = '',
    this.storagePath,
    this.fileKeyB64,
    this.fileNonceB64,
    this.fileName,
    this.mimeType,
    this.fileSize,
    this.durationMs,
    this.callIsVideo,
    this.callStatus,
    this.callDurationSec,
    this.pollId,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'text': text};
    if (storagePath != null) map['storage_path'] = storagePath;
    if (fileKeyB64 != null) map['file_key'] = fileKeyB64;
    if (fileNonceB64 != null) map['file_nonce'] = fileNonceB64;
    if (fileName != null) map['file_name'] = fileName;
    if (mimeType != null) map['mime_type'] = mimeType;
    if (fileSize != null) map['file_size'] = fileSize;
    if (durationMs != null) map['duration_ms'] = durationMs;
    if (callIsVideo != null) map['call_is_video'] = callIsVideo;
    if (callStatus != null) map['call_status'] = callStatus;
    if (callDurationSec != null) map['call_duration_sec'] = callDurationSec;
    if (pollId != null) map['poll_id'] = pollId;
    return map;
  }

  factory DecryptedPayload.fromJson(Map<String, dynamic> json) {
    return DecryptedPayload(
      text: json['text'] as String? ?? '',
      storagePath: json['storage_path'] as String?,
      fileKeyB64: json['file_key'] as String?,
      fileNonceB64: json['file_nonce'] as String?,
      fileName: json['file_name'] as String?,
      mimeType: json['mime_type'] as String?,
      fileSize: (json['file_size'] as num?)?.toInt(),
      durationMs: (json['duration_ms'] as num?)?.toInt(),
      callIsVideo: json['call_is_video'] as bool?,
      callStatus: json['call_status'] as String?,
      callDurationSec: (json['call_duration_sec'] as num?)?.toInt(),
      pollId: json['poll_id'] as String?,
    );
  }
}

class ChatMessage {
  final String id;
  final String conversationId;
  final String senderId;
  final int epoch;
  final String messageType;
  final String ciphertext;
  final String nonce;
  final String msgSalt;
  final String signature;
  final String? replyToId;
  final DateTime? editedAt;
  final bool isDeleted;
  final bool deletedByAdmin;
  final List<String> mentionedUserIds;
  final DateTime createdAt;

  // Client-decrypted fields
  final DecryptedPayload? payload;
  final bool decryptionFailed;
  final bool signatureVerified;

  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.epoch,
    required this.messageType,
    required this.ciphertext,
    required this.nonce,
    required this.msgSalt,
    required this.signature,
    required this.replyToId,
    required this.editedAt,
    required this.isDeleted,
    this.deletedByAdmin = false,
    this.mentionedUserIds = const [],
    required this.createdAt,
    this.payload,
    this.decryptionFailed = false,
    this.signatureVerified = false,
  });

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
    final rawMentions = map['mentioned_user_ids'];
    final mentions = rawMentions is List
        ? rawMentions.map((e) => e.toString()).toList()
        : const <String>[];
    return ChatMessage(
      id: map['id'] as String,
      conversationId: map['conversation_id'] as String,
      senderId: map['sender_id'] as String,
      epoch: (map['epoch'] as num?)?.toInt() ?? 1,
      messageType: map['message_type'] as String? ?? 'text',
      ciphertext: map['ciphertext'] as String? ?? '',
      nonce: map['nonce'] as String? ?? '',
      msgSalt: map['msg_salt'] as String? ?? '',
      signature: map['signature'] as String? ?? '',
      replyToId: map['reply_to_id'] as String?,
      editedAt: map['edited_at'] != null
          ? DateTime.tryParse(map['edited_at'] as String)
          : null,
      isDeleted: map['is_deleted'] as bool? ?? false,
      deletedByAdmin: map['deleted_by_admin'] as bool? ?? false,
      mentionedUserIds: mentions,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  ChatMessage copyWith({
    DecryptedPayload? payload,
    bool? decryptionFailed,
    bool? signatureVerified,
    String? ciphertext,
    String? nonce,
    String? msgSalt,
    String? signature,
    DateTime? editedAt,
    bool? isDeleted,
    bool? deletedByAdmin,
    List<String>? mentionedUserIds,
  }) {
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      senderId: senderId,
      epoch: epoch,
      messageType: messageType,
      ciphertext: ciphertext ?? this.ciphertext,
      nonce: nonce ?? this.nonce,
      msgSalt: msgSalt ?? this.msgSalt,
      signature: signature ?? this.signature,
      replyToId: replyToId,
      editedAt: editedAt ?? this.editedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      deletedByAdmin: deletedByAdmin ?? this.deletedByAdmin,
      mentionedUserIds: mentionedUserIds ?? this.mentionedUserIds,
      createdAt: createdAt,
      payload: payload ?? this.payload,
      decryptionFailed: decryptionFailed ?? this.decryptionFailed,
      signatureVerified: signatureVerified ?? this.signatureVerified,
    );
  }
}

class ConversationItem {
  final String id;
  final bool isGroup;
  final String? title;
  final String description;
  final String avatarColor;
  final String? avatarUrl;
  final bool profanityFilterEnabled;
  final bool allowMemberNameEdit;
  final bool allowMemberDescEdit;
  final bool allowMemberAvatarEdit;
  final bool allowMemberAddUsers;
  final int currentEpoch;
  final String? createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ConversationMember> members;
  final ChatMessage? lastMessage;
  final int unreadCount;
  final int unreadMentionCount;

  const ConversationItem({
    required this.id,
    required this.isGroup,
    required this.title,
    required this.description,
    required this.avatarColor,
    this.avatarUrl,
    this.profanityFilterEnabled = false,
    this.allowMemberNameEdit = false,
    this.allowMemberDescEdit = false,
    this.allowMemberAvatarEdit = false,
    this.allowMemberAddUsers = false,
    required this.currentEpoch,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.members = const [],
    this.lastMessage,
    this.unreadCount = 0,
    this.unreadMentionCount = 0,
  });

  UserProfile? peerProfile(String myUserId) {
    if (isGroup) return null;
    for (final m in members) {
      if (m.userId != myUserId && m.profile != null) {
        return m.profile;
      }
    }
    return null;
  }

  String displayTitle(String myUserId) {
    if (isGroup) {
      return (title != null && title!.trim().isNotEmpty)
          ? title!.trim()
          : 'Grup Sohbeti';
    }
    final peer = peerProfile(myUserId);
    if (peer != null) return peer.displayName;
    return 'Sohbet';
  }

  String displayColor(String myUserId) {
    if (isGroup) return avatarColor;
    return peerProfile(myUserId)?.avatarColor ?? avatarColor;
  }

  String? displayAvatarUrl(String myUserId) {
    if (isGroup) return avatarUrl;
    return peerProfile(myUserId)?.avatarUrl;
  }

  String displayInitials(String myUserId) {
    if (!isGroup) {
      final peer = peerProfile(myUserId);
      if (peer != null) return peer.initials;
    }
    final name = displayTitle(myUserId).trim();
    if (name.isEmpty) return '?';
    final parts = name.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase();
  }

  bool amIAdmin(String myUserId) {
    for (final m in members) {
      if (m.userId == myUserId) return m.isAdmin;
    }
    return false;
  }

  DateTime? myMutedUntil(String myUserId) {
    for (final m in members) {
      if (m.userId == myUserId) return m.mutedUntil;
    }
    return null;
  }

  bool amIMuted(String myUserId) {
    for (final m in members) {
      if (m.userId == myUserId) return m.isMuted;
    }
    return false;
  }

  MessageDeliveryStatus deliveryStatusFor(ChatMessage msg, String myUserId) {
    final others = members.where((m) => m.userId != myUserId).toList();
    if (others.isEmpty) return MessageDeliveryStatus.sent;

    final allRead = others.every((m) => !m.lastReadAt.isBefore(msg.createdAt));
    if (allRead) return MessageDeliveryStatus.read;

    final anyDelivered = others.any(
      (m) =>
          !m.lastReadAt.isBefore(msg.createdAt) ||
          (m.lastDeliveredAt != null &&
              !m.lastDeliveredAt!.isBefore(msg.createdAt)),
    );
    if (anyDelivered) return MessageDeliveryStatus.delivered;

    return MessageDeliveryStatus.sent;
  }

  ConversationItem copyWith({
    String? title,
    String? description,
    String? avatarColor,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    bool? profanityFilterEnabled,
    bool? allowMemberNameEdit,
    bool? allowMemberDescEdit,
    bool? allowMemberAvatarEdit,
    bool? allowMemberAddUsers,
    int? currentEpoch,
    DateTime? updatedAt,
    List<ConversationMember>? members,
    ChatMessage? lastMessage,
    bool clearLastMessage = false,
    int? unreadCount,
    int? unreadMentionCount,
  }) {
    return ConversationItem(
      id: id,
      isGroup: isGroup,
      title: title ?? this.title,
      description: description ?? this.description,
      avatarColor: avatarColor ?? this.avatarColor,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      profanityFilterEnabled:
          profanityFilterEnabled ?? this.profanityFilterEnabled,
      allowMemberNameEdit: allowMemberNameEdit ?? this.allowMemberNameEdit,
      allowMemberDescEdit: allowMemberDescEdit ?? this.allowMemberDescEdit,
      allowMemberAvatarEdit:
          allowMemberAvatarEdit ?? this.allowMemberAvatarEdit,
      allowMemberAddUsers: allowMemberAddUsers ?? this.allowMemberAddUsers,
      currentEpoch: currentEpoch ?? this.currentEpoch,
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      members: members ?? this.members,
      lastMessage: clearLastMessage ? null : (lastMessage ?? this.lastMessage),
      unreadCount: unreadCount ?? this.unreadCount,
      unreadMentionCount: unreadMentionCount ?? this.unreadMentionCount,
    );
  }
}

class CallLogItem {
  final String id;
  final String conversationId;
  final String initiatorId;
  final bool isVideo;
  final String status;
  final List<String> participantIds;
  final DateTime startedAt;
  final DateTime? endedAt;

  const CallLogItem({
    required this.id,
    required this.conversationId,
    required this.initiatorId,
    required this.isVideo,
    required this.status,
    required this.participantIds,
    required this.startedAt,
    required this.endedAt,
  });

  factory CallLogItem.fromMap(Map<String, dynamic> map) {
    final rawParts = map['participant_ids'] as List<dynamic>? ?? const [];
    return CallLogItem(
      id: map['id'] as String,
      conversationId: map['conversation_id'] as String,
      initiatorId: map['initiator_id'] as String,
      isVideo: map['is_video'] as bool? ?? false,
      status: map['status'] as String? ?? 'ended',
      participantIds: rawParts.map((e) => e.toString()).toList(),
      startedAt: DateTime.tryParse(map['started_at'] as String? ?? '') ??
          DateTime.now(),
      endedAt: map['ended_at'] != null
          ? DateTime.tryParse(map['ended_at'] as String)
          : null,
    );
  }
}

class GroupModerationState {
  final String conversationId;
  final String userId;
  final int violationCount;
  final DateTime? mutedUntil;
  final DateTime? bannedUntil;

  const GroupModerationState({
    required this.conversationId,
    required this.userId,
    required this.violationCount,
    this.mutedUntil,
    this.bannedUntil,
  });

  factory GroupModerationState.fromMap(Map<String, dynamic> map) {
    return GroupModerationState(
      conversationId: map['conversation_id'] as String,
      userId: map['user_id'] as String,
      violationCount: (map['violation_count'] as num?)?.toInt() ?? 0,
      mutedUntil: map['muted_until'] != null
          ? DateTime.tryParse(map['muted_until'] as String)
          : null,
      bannedUntil: map['banned_until'] != null
          ? DateTime.tryParse(map['banned_until'] as String)
          : null,
    );
  }

  bool get isMuted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());
  bool get isBanned =>
      bannedUntil != null && bannedUntil!.isAfter(DateTime.now());
  bool get isRestricted => isMuted || isBanned;

  Duration get remainingMute =>
      isMuted ? mutedUntil!.difference(DateTime.now()) : Duration.zero;
  Duration get remainingBan =>
      isBanned ? bannedUntil!.difference(DateTime.now()) : Duration.zero;
}

class ModerationPenaltyResult {
  final int violationCount;
  final String action; // warn, mute, ban, admin_filtered, none
  final int durationMinutes;
  final String maskedText;

  const ModerationPenaltyResult({
    required this.violationCount,
    required this.action,
    required this.durationMinutes,
    required this.maskedText,
  });

  factory ModerationPenaltyResult.fromRpc(
    Map<String, dynamic> map,
    String maskedText,
  ) {
    return ModerationPenaltyResult(
      violationCount: (map['violation_count'] as num?)?.toInt() ?? 0,
      action: map['action'] as String? ?? 'warn',
      durationMinutes: (map['duration_minutes'] as num?)?.toInt() ?? 0,
      maskedText: maskedText,
    );
  }
}

class MessageReaction {
  final String messageId;
  final String conversationId;
  final String userId;
  final int epoch;
  final String emoji;
  final DateTime updatedAt;

  const MessageReaction({
    required this.messageId,
    required this.conversationId,
    required this.userId,
    required this.epoch,
    required this.emoji,
    required this.updatedAt,
  });
}

enum TicketCategory {
  webAccount('web_account', 'Web Hesap Oluşturma'),
  passwordReset('password_reset', 'Şifre Sıfırlama'),
  connection('connection', 'Bağlantı'),
  accountAccess('account_access', 'Hesap & Giriş'),
  bugReport('bug_report', 'Hata Bildirimi'),
  callMedia('call_media', 'Arama & Medya'),
  other('other', 'Diğer');

  final String dbValue;
  final String label;

  const TicketCategory(this.dbValue, this.label);

  String get prefixBadge => '[$label]';

  String localizedLabel(bool isTr) {
    if (isTr) return label;
    return switch (this) {
      TicketCategory.webAccount => 'Web Account Request',
      TicketCategory.passwordReset => 'Password Reset',
      TicketCategory.connection => 'Connection',
      TicketCategory.accountAccess => 'Account & Login',
      TicketCategory.bugReport => 'Bug Report',
      TicketCategory.callMedia => 'Calls & Media',
      TicketCategory.other => 'Other',
    };
  }

  String localizedPrefixBadge(bool isTr) => '[${localizedLabel(isTr)}]';

  static TicketCategory fromDb(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final cat in TicketCategory.values) {
      if (cat.dbValue == normalized) return cat;
    }
    return TicketCategory.other;
  }
}

class SupportTicketMessage {
  final String id;
  final String? senderUserId;
  final String senderName;
  final bool isModReply;
  final String body;
  final DateTime createdAt;

  const SupportTicketMessage({
    required this.id,
    this.senderUserId,
    required this.senderName,
    required this.isModReply,
    required this.body,
    required this.createdAt,
  });

  factory SupportTicketMessage.fromMap(Map<String, dynamic> map) {
    return SupportTicketMessage(
      id: map['id'] as String? ?? '',
      senderUserId: map['sender_user_id'] as String?,
      senderName: map['sender_name'] as String? ?? 'Kullanıcı',
      isModReply: map['is_mod_reply'] as bool? ?? false,
      body: map['body'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class SupportTicket {
  final String id;
  final int ticketNumber;
  final String ticketCode;
  final TicketCategory category;
  final String status;
  final String subject;
  final String description;
  final String? requestedUsername;
  final String contactName;
  final String? userId;
  final String? assignedModId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<SupportTicketMessage> messages;

  const SupportTicket({
    required this.id,
    required this.ticketNumber,
    required this.ticketCode,
    required this.category,
    required this.status,
    required this.subject,
    required this.description,
    this.requestedUsername,
    required this.contactName,
    this.userId,
    this.assignedModId,
    required this.createdAt,
    required this.updatedAt,
    this.messages = const [],
  });

  String get statusLabel {
    switch (status) {
      case 'answered':
        return 'Yanıtlandı';
      case 'closed':
        return 'Kapalı';
      default:
        return 'Açık';
    }
  }

  String localizedStatusLabel(bool isTr) {
    if (isTr) return statusLabel;
    switch (status) {
      case 'answered':
        return 'Answered';
      case 'closed':
        return 'Closed';
      default:
        return 'Open';
    }
  }

  /// Display name / username of the latest moderator who replied to this ticket.
  String? get lastResponderModName {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.isModReply) {
        final name = m.senderName.trim();
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  /// User-facing status line indicating which moderator answered the ticket.
  String? get modAnsweredBannerText {
    final modName = lastResponderModName;
    if (modName == null) return null;
    return 'Ticketiniz $modName tarafından yanıtlandı';
  }

  String? localizedModAnsweredBanner(bool isTr) {
    final modName = lastResponderModName;
    if (modName == null) return null;
    return isTr
        ? 'Ticketiniz $modName tarafından yanıtlandı'
        : 'Your ticket was answered by $modName';
  }

  factory SupportTicket.fromMap(Map<String, dynamic> map) {
    final rawMsgs = map['messages'];
    final msgs = rawMsgs is List
        ? rawMsgs
            .whereType<Map>()
            .map((m) =>
                SupportTicketMessage.fromMap(Map<String, dynamic>.from(m)))
            .toList()
        : const <SupportTicketMessage>[];

    return SupportTicket(
      id: map['id'] as String? ?? '',
      ticketNumber: (map['ticket_number'] as num?)?.toInt() ?? 0,
      ticketCode: map['ticket_code'] as String? ?? '',
      category: TicketCategory.fromDb(map['category'] as String?),
      status: map['status'] as String? ?? 'open',
      subject: map['subject'] as String? ?? '',
      description: map['description'] as String? ?? '',
      requestedUsername: map['requested_username'] as String?,
      contactName: map['contact_name'] as String? ?? '',
      userId: map['user_id'] as String?,
      assignedModId: map['assigned_mod_id'] as String?,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
      messages: msgs,
    );
  }
}

class CreatedTicketResult {
  final SupportTicket ticket;
  final String accessCode;

  const CreatedTicketResult({
    required this.ticket,
    required this.accessCode,
  });
}

class IssuedInviteResult {
  final String inviteCode;
  final String? allowedUsername;
  final SupportTicket ticket;

  const IssuedInviteResult({
    required this.inviteCode,
    this.allowedUsername,
    required this.ticket,
  });
}

class IssuedPasswordResetResult {
  final String resetCode;
  final String targetUsername;
  final SupportTicket ticket;

  const IssuedPasswordResetResult({
    required this.resetCode,
    required this.targetUsername,
    required this.ticket,
  });
}

enum PostVisibility {
  public('public', 'Herkese Açık'),
  followers('followers', 'Takipçilerim'),
  closeFriends('close_friends', 'Yakın Arkadaşlarım');

  final String dbValue;
  final String label;

  const PostVisibility(this.dbValue, this.label);

  String localizedLabel(bool isTr) {
    if (isTr) return label;
    return switch (this) {
      PostVisibility.public => 'Public',
      PostVisibility.followers => 'Followers',
      PostVisibility.closeFriends => 'Close Friends',
    };
  }

  static PostVisibility fromDb(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final v in PostVisibility.values) {
      if (v.dbValue == normalized) return v;
    }
    return PostVisibility.public;
  }
}

class FeedMediaItem {
  final String driveFileId;
  final String mediaKey;
  final String mediaNonce;
  final String mediaMime;

  const FeedMediaItem({
    required this.driveFileId,
    required this.mediaKey,
    required this.mediaNonce,
    this.mediaMime = 'image/jpeg',
  });

  factory FeedMediaItem.fromMap(Map<String, dynamic> map) {
    return FeedMediaItem(
      driveFileId: (map['drive_file_id'] as String? ?? '').trim(),
      mediaKey: (map['media_key'] as String? ?? '').trim(),
      mediaNonce: (map['media_nonce'] as String? ?? '').trim(),
      mediaMime: (map['media_mime'] as String? ?? 'image/jpeg').trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'drive_file_id': driveFileId,
        'media_key': mediaKey,
        'media_nonce': mediaNonce,
        'media_mime': mediaMime,
      };

  bool get isValid =>
      driveFileId.isNotEmpty && mediaKey.isNotEmpty && mediaNonce.isNotEmpty;
}

class MusicTrack {
  final String trackId;
  final String title;
  final String artist;
  final String artworkUrl;
  final String previewUrl;
  final int trackTimeMillis;

  const MusicTrack({
    required this.trackId,
    required this.title,
    required this.artist,
    this.artworkUrl = '',
    required this.previewUrl,
    this.trackTimeMillis = 0,
  });

  factory MusicTrack.fromMap(Map<String, dynamic> map) {
    return MusicTrack(
      trackId: (map['trackId'] ?? map['track_id'] ?? '').toString().trim(),
      title: (map['title'] ?? map['trackName'] ?? '').toString().trim(),
      artist: (map['artist'] ?? map['artistName'] ?? 'Bilinmeyen Sanatçı')
          .toString()
          .trim(),
      artworkUrl: (map['artworkUrl'] ?? map['artworkUrl100'] ?? '')
          .toString()
          .trim(),
      previewUrl: (map['previewUrl'] ?? '').toString().trim(),
      trackTimeMillis: (map['trackTimeMillis'] as num?)?.toInt() ?? 0,
    );
  }
}

class PostMusic {
  final String trackId;
  final String title;
  final String artist;
  final String artworkUrl;
  final String previewUrl;
  final int startMs;
  final int clipDurationMs;

  const PostMusic({
    required this.trackId,
    required this.title,
    required this.artist,
    this.artworkUrl = '',
    required this.previewUrl,
    this.startMs = 0,
    this.clipDurationMs = 15000,
  });

  int get endMs => (startMs + clipDurationMs).clamp(3000, 30000);

  factory PostMusic.fromTrack(
    MusicTrack track, {
    int startMs = 0,
    int clipDurationMs = 15000,
  }) {
    final safeStart = startMs.clamp(0, 27000);
    final safeDur = clipDurationMs.clamp(3000, 30000);
    return PostMusic(
      trackId: track.trackId,
      title: track.title,
      artist: track.artist,
      artworkUrl: track.artworkUrl,
      previewUrl: track.previewUrl,
      startMs: safeStart,
      clipDurationMs: safeDur,
    );
  }

  static PostMusic? fromPostMap(Map<String, dynamic> map) {
    final trackId = (map['music_track_id'] as String? ?? '').trim();
    final title = (map['music_title'] as String? ?? '').trim();
    if (trackId.isEmpty || title.isEmpty) return null;
    final rawStart = (map['music_start_ms'] as num?)?.toInt() ?? 0;
    final rawDur = (map['music_duration_ms'] as num?)?.toInt() ?? 15000;
    return PostMusic(
      trackId: trackId,
      title: title,
      artist: (map['music_artist'] as String? ?? 'Bilinmeyen Sanatçı').trim(),
      artworkUrl: (map['music_artwork_url'] as String? ?? '').trim(),
      previewUrl: (map['music_preview_url'] as String? ?? '').trim(),
      startMs: rawStart.clamp(0, 29000),
      clipDurationMs: rawDur.clamp(3000, 30000),
    );
  }

  PostMusic copyWith({
    int? startMs,
    int? clipDurationMs,
    String? previewUrl,
  }) {
    return PostMusic(
      trackId: trackId,
      title: title,
      artist: artist,
      artworkUrl: artworkUrl,
      previewUrl: previewUrl ?? this.previewUrl,
      startMs: (startMs ?? this.startMs).clamp(0, 29000),
      clipDurationMs: (clipDurationMs ?? this.clipDurationMs).clamp(3000, 30000),
    );
  }
}

class FeedPost {
  final String id;
  final String authorId;
  final PostVisibility visibility;
  final String schoolScope; // 'all' | 'school'
  final String? schoolCode;
  final String mediaType;
  final String body;
  final String? driveFileId;
  final String? mediaKey;
  final String? mediaNonce;
  final String? mediaMime;
  final String? thumbDriveFileId;
  final String? thumbMediaKey;
  final String? thumbMediaNonce;
  final int? mediaDurationMs;
  final bool isLiveReplay;
  final List<FeedMediaItem> mediaItems;
  final PostMusic? music;
  final String? quotedPostId;
  final FeedPost? quotedPost;
  final String? pollId;
  final List<String> hashtags;
  final List<String> mentionedUserIds;
  final String moderationStatus;
  final int reportCount;
  final int encryptionVersion;
  final DateTime createdAt;
  final DateTime updatedAt;
  final UserProfile? author;
  final int likeCount;
  final int commentCount;
  final bool likedByMe;

  const FeedPost({
    required this.id,
    required this.authorId,
    required this.visibility,
    this.schoolScope = 'all',
    this.schoolCode,
    this.mediaType = 'text',
    required this.body,
    this.driveFileId,
    this.mediaKey,
    this.mediaNonce,
    this.mediaMime,
    this.thumbDriveFileId,
    this.thumbMediaKey,
    this.thumbMediaNonce,
    this.mediaDurationMs,
    this.isLiveReplay = false,
    this.mediaItems = const [],
    this.music,
    this.quotedPostId,
    this.quotedPost,
    this.pollId,
    this.hashtags = const [],
    this.mentionedUserIds = const [],
    this.moderationStatus = 'active',
    this.reportCount = 0,
    this.encryptionVersion = 0,
    required this.createdAt,
    required this.updatedAt,
    this.author,
    this.likeCount = 0,
    this.commentCount = 0,
    this.likedByMe = false,
  });

  factory FeedPost.fromMap(
    Map<String, dynamic> map, {
    String? myUserId,
  }) {
    final rawAuthor = map['profiles'];
    final rawLikes = map['feed_likes'];
    final rawComments = map['feed_comments'];
    final rawMediaItems = map['media_items'];

    var likes = (map['like_count'] as num?)?.toInt() ?? 0;
    var liked = map['liked_by_me'] as bool? ?? false;
    if (rawLikes is List) {
      likes = rawLikes.length;
      if (myUserId != null) {
        liked = rawLikes.any(
          (l) => l is Map && l['user_id'] == myUserId,
        );
      }
    }

    var comments = (map['comment_count'] as num?)?.toInt() ?? 0;
    if (rawComments is List) {
      comments = rawComments.length;
    }

    final parsedItems = <FeedMediaItem>[];
    if (rawMediaItems is List) {
      for (final raw in rawMediaItems) {
        if (raw is Map) {
          final item = FeedMediaItem.fromMap(Map<String, dynamic>.from(raw));
          if (item.isValid) {
            parsedItems.add(item);
          }
        }
      }
    }

    final driveFileId = map['drive_file_id'] as String?;
    final mediaKey = map['media_key'] as String?;
    final mediaNonce = map['media_nonce'] as String?;
    final mediaMime = map['media_mime'] as String?;
    if (parsedItems.isEmpty &&
        driveFileId != null &&
        driveFileId.trim().isNotEmpty &&
        mediaKey != null &&
        mediaKey.trim().isNotEmpty &&
        mediaNonce != null &&
        mediaNonce.trim().isNotEmpty) {
      parsedItems.add(
        FeedMediaItem(
          driveFileId: driveFileId.trim(),
          mediaKey: mediaKey.trim(),
          mediaNonce: mediaNonce.trim(),
          mediaMime: (mediaMime ?? 'image/jpeg').trim(),
        ),
      );
    }

    final rawSchoolScope = (map['school_scope'] as String? ?? 'all').trim();
    final rawSchoolCode = (map['school_code'] as String?)?.trim().toLowerCase();
    final rawQuotedId = (map['quoted_post_id'] as String?)?.trim();
    final rawPollId = (map['poll_id'] as String?)?.trim();
    final rawHashtags = map['hashtags'];
    final parsedHashtags = rawHashtags is List
        ? rawHashtags
            .map((e) => e.toString().trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final rawMentionedIds = map['mentioned_user_ids'];
    final parsedMentionedIds = rawMentionedIds is List
        ? rawMentionedIds
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final rawModStatus = (map['moderation_status'] as String? ?? 'active').trim();
    final rawQuotedMap = map['quoted_post'];
    return FeedPost(
      id: map['id'] as String? ?? '',
      authorId: map['author_id'] as String? ?? '',
      visibility: PostVisibility.fromDb(map['visibility'] as String?),
      schoolScope: rawSchoolScope == 'school' ? 'school' : 'all',
      schoolCode: (rawSchoolCode != null && rawSchoolCode.isNotEmpty)
          ? rawSchoolCode
          : null,
      mediaType: map['media_type'] as String? ?? 'text',
      body: map['body'] as String? ?? '',
      driveFileId: driveFileId,
      mediaKey: mediaKey,
      mediaNonce: mediaNonce,
      mediaMime: mediaMime,
      thumbDriveFileId: map['thumb_drive_file_id'] as String?,
      thumbMediaKey: map['thumb_media_key'] as String?,
      thumbMediaNonce: map['thumb_media_nonce'] as String?,
      mediaDurationMs: (map['media_duration_ms'] as num?)?.toInt(),
      isLiveReplay: map['is_live_replay'] as bool? ?? false,
      mediaItems: parsedItems,
      music: PostMusic.fromPostMap(map),
      quotedPostId:
          (rawQuotedId != null && rawQuotedId.isNotEmpty) ? rawQuotedId : null,
      quotedPost: rawQuotedMap is Map
          ? FeedPost.fromMap(
              Map<String, dynamic>.from(rawQuotedMap),
              myUserId: myUserId,
            )
          : null,
      pollId: (rawPollId != null && rawPollId.isNotEmpty) ? rawPollId : null,
      hashtags: parsedHashtags,
      mentionedUserIds: parsedMentionedIds,
      moderationStatus: rawModStatus.isNotEmpty ? rawModStatus : 'active',
      reportCount: (map['report_count'] as num?)?.toInt() ?? 0,
      encryptionVersion: (map['encryption_version'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
      author: rawAuthor is Map
          ? UserProfile.fromMap(Map<String, dynamic>.from(rawAuthor))
          : null,
      likeCount: likes,
      commentCount: comments,
      likedByMe: liked,
    );
  }

  FeedPost copyWith({
    PostVisibility? visibility,
    String? body,
    FeedPost? quotedPost,
    bool clearQuotedPost = false,
    String? pollId,
    List<String>? hashtags,
    List<String>? mentionedUserIds,
    String? moderationStatus,
    int? reportCount,
    int? likeCount,
    int? commentCount,
    bool? likedByMe,
    UserProfile? author,
  }) {
    return FeedPost(
      id: id,
      authorId: authorId,
      visibility: visibility ?? this.visibility,
      schoolScope: schoolScope,
      schoolCode: schoolCode,
      mediaType: mediaType,
      body: body ?? this.body,
      driveFileId: driveFileId,
      mediaKey: mediaKey,
      mediaNonce: mediaNonce,
      mediaMime: mediaMime,
      thumbDriveFileId: thumbDriveFileId,
      thumbMediaKey: thumbMediaKey,
      thumbMediaNonce: thumbMediaNonce,
      mediaDurationMs: mediaDurationMs,
      isLiveReplay: isLiveReplay,
      mediaItems: mediaItems,
      music: music,
      quotedPostId: quotedPostId,
      quotedPost: clearQuotedPost ? null : (quotedPost ?? this.quotedPost),
      pollId: pollId ?? this.pollId,
      hashtags: hashtags ?? this.hashtags,
      mentionedUserIds: mentionedUserIds ?? this.mentionedUserIds,
      moderationStatus: moderationStatus ?? this.moderationStatus,
      reportCount: reportCount ?? this.reportCount,
      encryptionVersion: encryptionVersion,
      createdAt: createdAt,
      updatedAt: updatedAt,
      author: author ?? this.author,
      likeCount: likeCount ?? this.likeCount,
      commentCount: commentCount ?? this.commentCount,
      likedByMe: likedByMe ?? this.likedByMe,
    );
  }

  bool get isUnderReview => moderationStatus == 'under_review';

  bool get hasPoll => pollId != null && pollId!.isNotEmpty;

  bool get isQuotePost => quotedPostId != null && quotedPostId!.isNotEmpty;

  bool get isVideo => mediaType == 'video';

  bool get isSchoolOnly => schoolScope == 'school';

  bool get hasImage => !isVideo && mediaItems.isNotEmpty;

  bool get hasMedia => mediaItems.isNotEmpty;

  bool get hasThumbnail =>
      thumbDriveFileId != null &&
      thumbDriveFileId!.trim().isNotEmpty &&
      thumbMediaKey != null &&
      thumbMediaKey!.trim().isNotEmpty &&
      thumbMediaNonce != null &&
      thumbMediaNonce!.trim().isNotEmpty;

  FeedMediaItem? get thumbnailItem => hasThumbnail
      ? FeedMediaItem(
          driveFileId: thumbDriveFileId!.trim(),
          mediaKey: thumbMediaKey!.trim(),
          mediaNonce: thumbMediaNonce!.trim(),
          mediaMime: 'image/jpeg',
        )
      : null;

  bool get hasMusic => music != null && music!.trackId.isNotEmpty;
}

class FeedComment {
  final String id;
  final String postId;
  final String authorId;
  final String? parentCommentId;
  final String body;
  final DateTime createdAt;
  final UserProfile? author;
  final int likeCount;
  final bool likedByMe;

  const FeedComment({
    required this.id,
    required this.postId,
    required this.authorId,
    this.parentCommentId,
    required this.body,
    required this.createdAt,
    this.author,
    this.likeCount = 0,
    this.likedByMe = false,
  });

  factory FeedComment.fromMap(
    Map<String, dynamic> map, {
    String? myUserId,
  }) {
    final rawAuthor = map['profiles'];
    final rawLikes = map['feed_comment_likes'];
    final rawParent = (map['parent_comment_id'] as String?)?.trim();

    var likes = (map['like_count'] as num?)?.toInt() ?? 0;
    var liked = map['liked_by_me'] as bool? ?? false;
    if (rawLikes is List) {
      likes = rawLikes.length;
      if (myUserId != null) {
        liked = rawLikes.any(
          (l) => l is Map && l['user_id'] == myUserId,
        );
      }
    }

    return FeedComment(
      id: map['id'] as String? ?? '',
      postId: map['post_id'] as String? ?? '',
      authorId: map['author_id'] as String? ?? '',
      parentCommentId: (rawParent != null && rawParent.isNotEmpty) ? rawParent : null,
      body: map['body'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      author: rawAuthor is Map
          ? UserProfile.fromMap(Map<String, dynamic>.from(rawAuthor))
          : null,
      likeCount: likes,
      likedByMe: liked,
    );
  }

  FeedComment copyWith({
    int? likeCount,
    bool? likedByMe,
  }) {
    return FeedComment(
      id: id,
      postId: postId,
      authorId: authorId,
      parentCommentId: parentCommentId,
      body: body,
      createdAt: createdAt,
      author: author,
      likeCount: likeCount ?? this.likeCount,
      likedByMe: likedByMe ?? this.likedByMe,
    );
  }
}

enum FeedReportReason {
  spam('spam', 'Spam / İstenmeyen'),
  harassment('harassment', 'Taciz / Zorbalık'),
  inappropriate('inappropriate', 'Uygunsuz İçerik'),
  misinformation('misinformation', 'Yanıltıcı Bilgi'),
  other('other', 'Diğer');

  final String dbValue;
  final String label;

  const FeedReportReason(this.dbValue, this.label);

  String localizedLabel(bool isTr) {
    if (isTr) return label;
    return switch (this) {
      FeedReportReason.spam => 'Spam / Unwanted',
      FeedReportReason.harassment => 'Harassment / Bullying',
      FeedReportReason.inappropriate => 'Inappropriate Content',
      FeedReportReason.misinformation => 'Misinformation',
      FeedReportReason.other => 'Other',
    };
  }

  static FeedReportReason fromDb(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final r in FeedReportReason.values) {
      if (r.dbValue == normalized) return r;
    }
    return FeedReportReason.other;
  }
}

class FeedPostReport {
  final String id;
  final String postId;
  final String reporterId;
  final FeedReportReason reason;
  final String details;
  final String status;
  final DateTime createdAt;
  final UserProfile? reporter;

  const FeedPostReport({
    required this.id,
    required this.postId,
    required this.reporterId,
    required this.reason,
    this.details = '',
    this.status = 'open',
    required this.createdAt,
    this.reporter,
  });

  factory FeedPostReport.fromMap(Map<String, dynamic> map) {
    final rawReporter = map['profiles'];
    return FeedPostReport(
      id: map['id'] as String? ?? '',
      postId: map['post_id'] as String? ?? '',
      reporterId: map['reporter_id'] as String? ?? '',
      reason: FeedReportReason.fromDb(map['reason'] as String?),
      details: (map['details'] as String? ?? '').trim(),
      status: (map['status'] as String? ?? 'open').trim(),
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      reporter: rawReporter is Map
          ? UserProfile.fromMap(Map<String, dynamic>.from(rawReporter))
          : null,
    );
  }
}

class FeedReportResult {
  final int reportCount;
  final bool movedToReview;
  final String moderationStatus;

  const FeedReportResult({
    required this.reportCount,
    required this.movedToReview,
    required this.moderationStatus,
  });

  factory FeedReportResult.fromMap(Map<String, dynamic> map) {
    return FeedReportResult(
      reportCount: (map['report_count'] as num?)?.toInt() ?? 0,
      movedToReview: map['moved_to_review'] as bool? ?? false,
      moderationStatus:
          (map['moderation_status'] as String? ?? 'active').trim(),
    );
  }
}

class ProfileSocialStats {
  final int postCount;
  final int followerCount;
  final int followingCount;
  final bool isPrivate;
  final bool canViewContent;
  final bool isRequested;
  final int pendingRequestCount;

  const ProfileSocialStats({
    this.postCount = 0,
    this.followerCount = 0,
    this.followingCount = 0,
    this.isPrivate = false,
    this.canViewContent = true,
    this.isRequested = false,
    this.pendingRequestCount = 0,
  });

  factory ProfileSocialStats.fromMap(Map<String, dynamic> map) {
    return ProfileSocialStats(
      postCount: (map['post_count'] as num?)?.toInt() ?? 0,
      followerCount: (map['follower_count'] as num?)?.toInt() ?? 0,
      followingCount: (map['following_count'] as num?)?.toInt() ?? 0,
      isPrivate: map['is_private'] as bool? ?? false,
      canViewContent: map['can_view_content'] as bool? ?? true,
      isRequested: map['is_requested'] as bool? ?? false,
      pendingRequestCount: (map['pending_request_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class FollowRequestItem {
  final String requesterId;
  final String targetId;
  final DateTime createdAt;
  final UserProfile? requester;

  const FollowRequestItem({
    required this.requesterId,
    required this.targetId,
    required this.createdAt,
    this.requester,
  });

  factory FollowRequestItem.fromMap(Map<String, dynamic> map) {
    final profileRaw = map['profiles'];
    return FollowRequestItem(
      requesterId: map['requester_id'] as String? ?? '',
      targetId: map['target_id'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      requester: profileRaw is Map<String, dynamic>
          ? UserProfile.fromMap(profileRaw)
          : (profileRaw is Map
              ? UserProfile.fromMap(Map<String, dynamic>.from(profileRaw))
              : null),
    );
  }
}

class LiveStreamItem {
  final String id;
  final String hostId;
  final String title;
  final String visibility; // 'public' | 'followers'
  final String schoolScope; // 'all' | 'school'
  final String? schoolCode;
  final String status; // 'live' | 'ended'
  final String sourceType; // 'webrtc' | 'obs'
  final String? playbackUrl;
  final String? hlsUrl;
  final int viewerCount;
  final DateTime startedAt;
  final DateTime? endedAt;
  final UserProfile? host;

  const LiveStreamItem({
    required this.id,
    required this.hostId,
    required this.title,
    required this.visibility,
    required this.schoolScope,
    this.schoolCode,
    required this.status,
    this.sourceType = 'webrtc',
    this.playbackUrl,
    this.hlsUrl,
    required this.viewerCount,
    required this.startedAt,
    this.endedAt,
    this.host,
  });

  bool get isLive => status == 'live';
  bool get isObs => sourceType == 'obs' && (playbackUrl?.isNotEmpty ?? false);

  factory LiveStreamItem.fromMap(Map<String, dynamic> map) {
    final profileRaw = map['profiles'];
    final rawSchool = (map['school_code'] as String?)?.trim().toLowerCase();
    final rawPlayback = (map['playback_url'] as String?)?.trim();
    final rawHls = (map['hls_url'] as String?)?.trim();
    return LiveStreamItem(
      id: map['id'] as String? ?? '',
      hostId: map['host_id'] as String? ?? '',
      title: map['title'] as String? ?? '',
      visibility: map['visibility'] as String? ?? 'followers',
      schoolScope: map['school_scope'] as String? ?? 'all',
      schoolCode: (rawSchool != null && rawSchool.isNotEmpty) ? rawSchool : null,
      status: map['status'] as String? ?? 'live',
      sourceType: (map['source_type'] as String?)?.trim().toLowerCase() ?? 'webrtc',
      playbackUrl: (rawPlayback != null && rawPlayback.isNotEmpty) ? rawPlayback : null,
      hlsUrl: (rawHls != null && rawHls.isNotEmpty) ? rawHls : null,
      viewerCount: (map['viewer_count'] as num?)?.toInt() ?? 0,
      startedAt: DateTime.tryParse(map['started_at'] as String? ?? '') ??
          DateTime.now(),
      endedAt: DateTime.tryParse(map['ended_at'] as String? ?? ''),
      host: profileRaw is Map<String, dynamic>
          ? UserProfile.fromMap(profileRaw)
          : (profileRaw is Map
              ? UserProfile.fromMap(Map<String, dynamic>.from(profileRaw))
              : null),
    );
  }

  LiveStreamItem copyWith({
    String? title,
    String? status,
    String? sourceType,
    String? playbackUrl,
    String? hlsUrl,
    int? viewerCount,
    DateTime? endedAt,
    UserProfile? host,
  }) {
    return LiveStreamItem(
      id: id,
      hostId: hostId,
      title: title ?? this.title,
      visibility: visibility,
      schoolScope: schoolScope,
      schoolCode: schoolCode,
      status: status ?? this.status,
      sourceType: sourceType ?? this.sourceType,
      playbackUrl: playbackUrl ?? this.playbackUrl,
      hlsUrl: hlsUrl ?? this.hlsUrl,
      viewerCount: viewerCount ?? this.viewerCount,
      startedAt: startedAt,
      endedAt: endedAt ?? this.endedAt,
      host: host ?? this.host,
    );
  }
}

class LiveStreamViewerItem {
  final String streamId;
  final String viewerId;
  final DateTime joinedAt;
  final DateTime lastSeenAt;
  final UserProfile? profile;

  const LiveStreamViewerItem({
    required this.streamId,
    required this.viewerId,
    required this.joinedAt,
    required this.lastSeenAt,
    this.profile,
  });

  factory LiveStreamViewerItem.fromMap(Map<String, dynamic> map) {
    final profileRaw = map['profiles'];
    return LiveStreamViewerItem(
      streamId: map['stream_id'] as String? ?? '',
      viewerId: map['viewer_id'] as String? ?? '',
      joinedAt: DateTime.tryParse(map['joined_at'] as String? ?? '') ??
          DateTime.now(),
      lastSeenAt: DateTime.tryParse(map['last_seen_at'] as String? ?? '') ??
          DateTime.now(),
      profile: profileRaw is Map<String, dynamic>
          ? UserProfile.fromMap(profileRaw)
          : (profileRaw is Map
              ? UserProfile.fromMap(Map<String, dynamic>.from(profileRaw))
              : null),
    );
  }
}

class LiveStreamMessageItem {
  final String id;
  final String streamId;
  final String authorId;
  final String body;
  final DateTime createdAt;
  final UserProfile? author;

  const LiveStreamMessageItem({
    required this.id,
    required this.streamId,
    required this.authorId,
    required this.body,
    required this.createdAt,
    this.author,
  });

  factory LiveStreamMessageItem.fromMap(Map<String, dynamic> map) {
    final profileRaw = map['profiles'];
    return LiveStreamMessageItem(
      id: map['id'] as String? ?? '',
      streamId: map['stream_id'] as String? ?? '',
      authorId: map['author_id'] as String? ?? '',
      body: map['body'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      author: profileRaw is Map<String, dynamic>
          ? UserProfile.fromMap(profileRaw)
          : (profileRaw is Map
              ? UserProfile.fromMap(Map<String, dynamic>.from(profileRaw))
              : null),
    );
  }
}

class ModReviewPostItem {
  final FeedPost post;
  final List<FeedPostReport> reports;

  const ModReviewPostItem({
    required this.post,
    this.reports = const [],
  });
}

class PollOptionItem {
  final String id;
  final int optionIndex;
  final String label;
  final int voteCount;

  const PollOptionItem({
    required this.id,
    required this.optionIndex,
    required this.label,
    required this.voteCount,
  });

  factory PollOptionItem.fromMap(Map<String, dynamic> map) {
    return PollOptionItem(
      id: map['id'] as String? ?? '',
      optionIndex: (map['option_index'] as num?)?.toInt() ?? 0,
      label: map['label'] as String? ?? '',
      voteCount: (map['vote_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class PollItem {
  final String id;
  final String creatorId;
  final String contextType; // 'feed' | 'group'
  final String? feedPostId;
  final String? conversationId;
  final String question;
  final bool showVoters;
  final bool allowMultiple;
  final DateTime? closesAt;
  final DateTime createdAt;
  final bool isClosed;
  final int totalVoters;
  final int totalVotes;
  final Set<String> myOptionIds;
  final List<PollOptionItem> options;

  const PollItem({
    required this.id,
    required this.creatorId,
    required this.contextType,
    this.feedPostId,
    this.conversationId,
    required this.question,
    required this.showVoters,
    required this.allowMultiple,
    this.closesAt,
    required this.createdAt,
    required this.isClosed,
    required this.totalVoters,
    required this.totalVotes,
    required this.myOptionIds,
    required this.options,
  });

  bool get isEffectivelyClosed =>
      isClosed ||
      (closesAt != null && !DateTime.now().toUtc().isBefore(closesAt!.toUtc()));

  bool get hasVoted => myOptionIds.isNotEmpty;

  factory PollItem.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'];
    final parsedOptions = <PollOptionItem>[];
    if (rawOptions is List) {
      for (final raw in rawOptions) {
        if (raw is Map) {
          parsedOptions.add(
            PollOptionItem.fromMap(Map<String, dynamic>.from(raw)),
          );
        }
      }
      parsedOptions.sort((a, b) => a.optionIndex.compareTo(b.optionIndex));
    }

    final rawMyIds = map['my_option_ids'];
    final myIds = <String>{};
    if (rawMyIds is List) {
      for (final id in rawMyIds) {
        final s = id.toString().trim();
        if (s.isNotEmpty) myIds.add(s);
      }
    }

    final rawClosesAt = map['closes_at'] as String?;
    return PollItem(
      id: map['id'] as String? ?? '',
      creatorId: map['creator_id'] as String? ?? '',
      contextType: map['context_type'] as String? ?? 'feed',
      feedPostId: map['feed_post_id'] as String?,
      conversationId: map['conversation_id'] as String?,
      question: map['question'] as String? ?? '',
      showVoters: map['show_voters'] as bool? ?? false,
      allowMultiple: map['allow_multiple'] as bool? ?? false,
      closesAt: rawClosesAt != null ? DateTime.tryParse(rawClosesAt) : null,
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      isClosed: map['is_closed'] as bool? ?? false,
      totalVoters: (map['total_voters'] as num?)?.toInt() ?? 0,
      totalVotes: (map['total_votes'] as num?)?.toInt() ?? 0,
      myOptionIds: myIds,
      options: parsedOptions,
    );
  }
}

class PollVoterProfile {
  final String id;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final String avatarColor;
  final int? memberNumber;

  const PollVoterProfile({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    required this.avatarColor,
    this.memberNumber,
  });

  String get initials {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      return username.isNotEmpty ? username[0].toUpperCase() : '?';
    }
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return trimmed[0].toUpperCase();
  }

  factory PollVoterProfile.fromMap(Map<String, dynamic> map) {
    return PollVoterProfile(
      id: map['id'] as String? ?? '',
      username: map['username'] as String? ?? '',
      displayName: map['display_name'] as String? ?? '',
      avatarUrl: map['avatar_url'] as String?,
      avatarColor: map['avatar_color'] as String? ?? '#007AFF',
      memberNumber: (map['member_number'] as num?)?.toInt(),
    );
  }
}

class PollOptionVoters {
  final String optionId;
  final int optionIndex;
  final String label;
  final List<PollVoterProfile> voters;

  const PollOptionVoters({
    required this.optionId,
    required this.optionIndex,
    required this.label,
    required this.voters,
  });

  factory PollOptionVoters.fromMap(Map<String, dynamic> map) {
    final rawVoters = map['voters'];
    final parsed = <PollVoterProfile>[];
    if (rawVoters is List) {
      for (final raw in rawVoters) {
        if (raw is Map) {
          parsed.add(
            PollVoterProfile.fromMap(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return PollOptionVoters(
      optionId: map['option_id'] as String? ?? '',
      optionIndex: (map['option_index'] as num?)?.toInt() ?? 0,
      label: map['label'] as String? ?? '',
      voters: parsed,
    );
  }
}

class PollDraft {
  final String question;
  final List<String> options;
  final bool showVoters;
  final bool allowMultiple;
  final DateTime? closesAt;
  final String caption;
  final PostVisibility visibility;
  final String schoolScope;

  const PollDraft({
    required this.question,
    required this.options,
    required this.showVoters,
    required this.allowMultiple,
    this.closesAt,
    this.caption = '',
    this.visibility = PostVisibility.public,
    this.schoolScope = 'all',
  });
}
