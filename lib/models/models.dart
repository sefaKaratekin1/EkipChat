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
    required this.identityDhPub,
    required this.identitySignPub,
    required this.lastSeenAt,
  });

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    return UserProfile(
      id: map['id'] as String,
      username: (map['username'] as String? ?? '').toLowerCase(),
      displayName: map['display_name'] as String? ??
          (map['username'] as String? ?? 'Kullanıcı'),
      bio: map['bio'] as String? ?? '',
      avatarColor: map['avatar_color'] as String? ?? '#007AFF',
      avatarUrl: map['avatar_url'] as String?,
      memberNumber: (map['member_number'] as num?)?.toInt(),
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
  final UserProfile? profile;

  const ConversationMember({
    required this.conversationId,
    required this.userId,
    required this.role,
    required this.lastReadAt,
    this.lastDeliveredAt,
    this.profile,
  });

  bool get isAdmin => role == 'admin';

  ConversationMember copyWith({
    String? role,
    DateTime? lastReadAt,
    DateTime? lastDeliveredAt,
    UserProfile? profile,
  }) {
    return ConversationMember(
      conversationId: conversationId,
      userId: userId,
      role: role ?? this.role,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      lastDeliveredAt: lastDeliveredAt ?? this.lastDeliveredAt,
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
    required this.createdAt,
    this.payload,
    this.decryptionFailed = false,
    this.signatureVerified = false,
  });

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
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
  final bool profanityFilterEnabled;
  final int currentEpoch;
  final String? createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ConversationMember> members;
  final ChatMessage? lastMessage;
  final int unreadCount;

  const ConversationItem({
    required this.id,
    required this.isGroup,
    required this.title,
    required this.description,
    required this.avatarColor,
    this.profanityFilterEnabled = false,
    required this.currentEpoch,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.members = const [],
    this.lastMessage,
    this.unreadCount = 0,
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
    if (isGroup) return null;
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
    bool? profanityFilterEnabled,
    int? currentEpoch,
    DateTime? updatedAt,
    List<ConversationMember>? members,
    ChatMessage? lastMessage,
    int? unreadCount,
  }) {
    return ConversationItem(
      id: id,
      isGroup: isGroup,
      title: title ?? this.title,
      description: description ?? this.description,
      avatarColor: avatarColor ?? this.avatarColor,
      profanityFilterEnabled:
          profanityFilterEnabled ?? this.profanityFilterEnabled,
      currentEpoch: currentEpoch ?? this.currentEpoch,
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      members: members ?? this.members,
      lastMessage: lastMessage ?? this.lastMessage,
      unreadCount: unreadCount ?? this.unreadCount,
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
