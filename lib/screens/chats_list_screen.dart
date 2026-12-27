import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_context_menu.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/member_tag_badge.dart';
import '../widgets/message_bubble.dart';
import 'chat_room_screen.dart';
import 'create_group_screen.dart';
import 'new_chat_screen.dart';

class ChatsListScreen extends StatefulWidget {
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;
  final String? selectedConversationId;
  final ValueChanged<ConversationItem>? onSelectConversation;

  const ChatsListScreen({
    super.key,
    required this.authService,
    required this.chatService,
    required this.callService,
    this.selectedConversationId,
    this.onSelectConversation,
  });

  @override
  State<ChatsListScreen> createState() => _ChatsListScreenState();
}

class _ChatsListScreenState extends State<ChatsListScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.chatService.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.chatService.removeListener(_onUpdate);
    _searchController.dispose();
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  void _openComposeMenu() {
    final s = AppStrings.of(context);
    HapticFeedback.lightImpact();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context, rootNavigator: true).push(
                CupertinoPageRoute(
                  builder: (_) => NewChatScreen(
                    authService: widget.authService,
                    chatService: widget.chatService,
                    callService: widget.callService,
                  ),
                ),
              );
            },
            child: Text(s.newChat),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context, rootNavigator: true).push(
                CupertinoPageRoute(
                  builder: (_) => CreateGroupScreen(
                    authService: widget.authService,
                    chatService: widget.chatService,
                    callService: widget.callService,
                  ),
                ),
              );
            },
            child: Text(s.newGroup),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _confirmDeleteChat(ConversationItem conv) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('${conv.displayTitle(myId)} · ${s.deleteChat}'),
        content: Text(
          conv.isGroup
              ? (s.isTr
                  ? 'Bu grup sohbetini sohbet listenizden kaldırmak ve mevcut geçmişi cihazınızdan temizlemek istiyor musunuz? Yeni mesaj geldiğinde grup tekrar görünecektir.'
                  : 'Remove this group from your chat list and clear its local history? It will reappear when a new message arrives.')
              : s.deleteChatConfirm,
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await widget.chatService.deleteConversationForMe(conv.id);
              } catch (e) {
                if (mounted) _showChatError(e.toString());
              }
            },
            child: Text(s.delete),
          ),
        ],
      ),
    );
  }

  void _confirmLeaveGroup(ConversationItem conv) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.leaveGroup),
        content: Text(s.leaveGroupConfirm),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.of(ctx).pop();
              try {
                await widget.chatService.leaveGroup(conv.id);
              } catch (e) {
                if (mounted) _showChatError(e.toString());
              }
            },
            child: Text(s.leaveGroup),
          ),
        ],
      ),
    );
  }

  void _showChatError(String message) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.errorTitle),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.ok),
          ),
        ],
      ),
    );
  }

  void _openMuteOptions(ConversationItem conv) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final isMuted = conv.amIMuted(myId);

    Future<void> applyMute(DateTime? until) async {
      try {
        await widget.chatService.setConversationMute(conv.id, until);
      } catch (e) {
        if (mounted) _showChatError(e.toString());
      }
    }

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text('${conv.displayTitle(myId)} · ${s.muteNotifications}'),
        message: Text(
          conv.isGroup
              ? (s.isTr
                  ? 'Sessize aldığınızda normal grup bildirimleri gelmez; ancak @etiketlendiğinizde bildirim almaya devam edersiniz.'
                  : 'Regular group notifications are silenced, but you will still be notified when @mentioned.')
              : (s.isTr
                  ? 'Sessize aldığınızda bu sohbetten bildirim gelmez.'
                  : 'Notifications from this chat will be silenced.'),
        ),
        actions: [
          if (isMuted)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(applyMute(null));
              },
              child: Text(s.unmuteNotifications),
            ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(applyMute(DateTime.now().add(const Duration(hours: 1))));
            },
            child: Text(s.mute1Hour),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(applyMute(DateTime.now().add(const Duration(hours: 8))));
            },
            child: Text(s.mute8Hours),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(applyMute(DateTime.now().add(const Duration(days: 7))));
            },
            child: Text(s.mute1Week),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(applyMute(DateTime.utc(2099, 1, 1)));
            },
            child: Text(s.muteAlways),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _showChatActionSheet(ConversationItem conv) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final isMuted = conv.amIMuted(myId);
    HapticFeedback.mediumImpact();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(conv.displayTitle(myId)),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              if (isMuted) {
                unawaited(widget.chatService
                    .setConversationMute(conv.id, null)
                    .catchError((e) {
                  if (mounted) _showChatError(e.toString());
                }));
              } else {
                _openMuteOptions(conv);
              }
            },
            child: Text(isMuted ? s.unmuteNotifications : s.muteNotifications),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(ctx).pop();
              _confirmDeleteChat(conv);
            },
            child: Text(s.deleteChat),
          ),
          if (conv.isGroup)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(ctx).pop();
                _confirmLeaveGroup(conv);
              },
              child: Text(s.leaveGroup),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _showDesktopChatMenu(ConversationItem conv, Offset globalPosition) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final isMuted = conv.amIMuted(myId);
    showHigCursorMenu(
      context: context,
      position: globalPosition,
      actions: [
        HigContextMenuAction(
          label: isMuted ? s.unmuteNotifications : s.muteNotifications,
          icon: isMuted
              ? CupertinoIcons.bell_fill
              : CupertinoIcons.bell_slash_fill,
          onPressed: () {
            if (isMuted) {
              unawaited(widget.chatService
                  .setConversationMute(conv.id, null)
                  .catchError((e) {
                if (mounted) _showChatError(e.toString());
              }));
            } else {
              _openMuteOptions(conv);
            }
          },
        ),
        HigContextMenuAction(
          label: s.deleteChat,
          icon: CupertinoIcons.trash,
          isDestructive: true,
          onPressed: () => _confirmDeleteChat(conv),
        ),
        if (conv.isGroup)
          HigContextMenuAction(
            label: s.leaveGroup,
            icon: CupertinoIcons.square_arrow_right,
            isDestructive: true,
            onPressed: () => _confirmLeaveGroup(conv),
          ),
      ],
    );
  }

  String _formatPreview(ConversationItem conv, AppStrings s) {
    final msg = conv.lastMessage;
    if (msg == null) return s.e2eeBanner;
    if (msg.isDeleted) {
      return msg.deletedByAdmin ? s.deletedByAdminMessage : s.deletedMessage;
    }
    if (msg.decryptionFailed) return s.decryptionError;
    final prefix = conv.isGroup && msg.messageType != 'system'
        ? '${_senderShortName(conv, msg.senderId)}: '
        : '';
    return switch (msg.messageType) {
      'image' => '$prefix📷 ${s.photoPreview}',
      'file' => '$prefix📎 ${msg.payload?.fileName ?? s.filePreview}',
      'audio' => '$prefix🎤 ${s.audioPreview}',
      'call' => '$prefix📞 ${msg.payload?.text ?? s.callPreview}',
      _ => '$prefix${msg.payload?.text ?? s.encryptedMessagePreview}',
    };
  }

  String _senderShortName(ConversationItem conv, String senderId) {
    if (senderId == widget.authService.currentProfile?.id) {
      return AppStrings.of(context).isTr ? 'Sen' : 'You';
    }
    for (final m in conv.members) {
      if (m.userId == senderId && m.profile != null) {
        return m.profile!.displayName;
      }
    }
    return '';
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return DateFormat.Hm().format(local);
    }
    return DateFormat('dd.MM').format(local);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final q = _query.trim().toLowerCase();
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    final filtered = widget.chatService.conversations.where((c) {
      if (q.isEmpty) return true;
      final title = c.displayTitle(myId).toLowerCase();
      final peerUsername =
          c.peerProfile(myId)?.username.toLowerCase() ?? '';
      return title.contains(q) || peerUsername.contains(q);
    }).toList();

    return CupertinoPageScaffold(
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: Text(s.tabChats),
            trailing: HigPointer(
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: _openComposeMenu,
                child: const Icon(CupertinoIcons.square_pencil),
              ),
            ),
          ),
          CupertinoSliverRefreshControl(
            onRefresh: widget.chatService.refreshConversations,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: CupertinoSearchTextField(
                controller: _searchController,
                placeholder: s.search,
                onChanged: (val) => setState(() => _query = val),
              ),
            ),
          ),
          if (filtered.isEmpty && widget.chatService.isLoadingConversations)
            const HigChatListSkeletonSliver()
          else if (filtered.isEmpty && !widget.chatService.isLoadingConversations)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(32, 0, 32, 24 + bottomPad),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.chat_bubble_2,
                      size: 56,
                      color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      s.noChatsTitle,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.noChatsBody,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color:
                            CupertinoColors.secondaryLabel.resolveFrom(context),
                      ),
                    ),
                    const SizedBox(height: 20),
                    HigPointer(
                      child: CupertinoButton.filled(
                        onPressed: _openComposeMenu,
                        child: Text(s.newChat),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final conv = filtered[index];
                  final title = conv.displayTitle(myId);
                  final typingIds = widget.chatService.typingUsersFor(conv.id);
                  final isTypingNow = typingIds.isNotEmpty;
                  String preview = _formatPreview(conv, s);
                  if (isTypingNow) {
                    if (conv.isGroup) {
                      final typerName = _senderShortName(conv, typingIds.first);
                      preview = typerName.isNotEmpty
                          ? '$typerName ${s.typingText}'
                          : s.typingText;
                    } else {
                      preview = s.typingText;
                    }
                  }
                  final lastMsg = conv.lastMessage;
                  final MessageDeliveryStatus? lastReceipt = (!isTypingNow &&
                          lastMsg != null &&
                          lastMsg.senderId == myId &&
                          !lastMsg.isDeleted &&
                          lastMsg.messageType != 'system' &&
                          lastMsg.messageType != 'call')
                      ? conv.deliveryStatusFor(lastMsg, myId)
                      : null;
                  final timeText =
                      _formatTime(conv.lastMessage?.createdAt ?? conv.updatedAt);
                  final isSelected =
                      widget.selectedConversationId == conv.id;
                  final peerMod =
                      !conv.isGroup && (conv.peerProfile(myId)?.isModerator ?? false);

                  final baseBg =
                      CupertinoColors.systemBackground.resolveFrom(context);

                  final isDesktopWeb =
                      kIsWeb && MediaQuery.of(context).size.width >= 820;

                  return HigHoverSurface(
                    onTap: () {
                      if (widget.onSelectConversation != null) {
                        widget.onSelectConversation!(conv);
                        return;
                      }
                      Navigator.of(context, rootNavigator: true).push(
                        CupertinoPageRoute(
                          builder: (_) => ChatRoomScreen(
                            conversationId: conv.id,
                            authService: widget.authService,
                            chatService: widget.chatService,
                            callService: widget.callService,
                          ),
                        ),
                      );
                    },
                    onLongPress: isDesktopWeb
                        ? null
                        : () => _showChatActionSheet(conv),
                    onSecondaryTapPosition: kIsWeb
                        ? (pos) => _showDesktopChatMenu(conv, pos)
                        : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    baseColor: baseBg,
                    selected: isSelected,
                    selectedColor: Color.alphaBlend(
                      CupertinoColors.systemBlue.withValues(alpha: 0.16),
                      baseBg,
                    ),
                    border: Border(
                      bottom: BorderSide(
                        color: CupertinoColors.separator.resolveFrom(context),
                        width: 0.5,
                      ),
                    ),
                    child: Row(
                        children: [
                          HigAvatar(
                            initials: conv.displayInitials(myId),
                            colorHex: conv.displayColor(myId),
                            avatarUrl: conv.displayAvatarUrl(myId),
                            size: 52,
                            isGroup: conv.isGroup,
                            liveUserId: conv.isGroup
                                ? null
                                : conv.peerProfile(myId)?.id,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          if (peerMod) ...[
                                            const SizedBox(width: 6),
                                            const ModBadge(fontSize: 10),
                                          ],
                                          if (conv.amIMuted(myId)) ...[
                                            const SizedBox(width: 6),
                                            Icon(
                                              CupertinoIcons.bell_slash_fill,
                                              size: 13,
                                              color: CupertinoColors
                                                  .secondaryLabel
                                                  .resolveFrom(context),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      timeText,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: conv.unreadCount > 0
                                            ? CupertinoColors.systemBlue
                                            : CupertinoColors.secondaryLabel
                                                .resolveFrom(context),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    if (lastReceipt != null) ...[
                                      DeliveryStatusDot(
                                        status: lastReceipt,
                                        onBlueBubble: false,
                                        size: 9,
                                      ),
                                      const SizedBox(width: 6),
                                    ] else if (!isTypingNow) ...[
                                      Icon(
                                        CupertinoIcons.lock_fill,
                                        size: 12,
                                        color: CupertinoColors.tertiaryLabel
                                            .resolveFrom(context),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: Text(
                                        preview,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: isTypingNow
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                          color: isTypingNow
                                              ? CupertinoColors.systemBlue
                                              : CupertinoColors.secondaryLabel
                                                  .resolveFrom(context),
                                        ),
                                      ),
                                    ),
                                    if (conv.unreadMentionCount > 0) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: CupertinoColors.systemBlue
                                              .withValues(alpha: 0.16),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: const Text(
                                          '@',
                                          style: TextStyle(
                                            color: CupertinoColors.systemBlue,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (conv.unreadCount > 0) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: CupertinoColors.systemBlue,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          '${conv.unreadCount}',
                                          style: const TextStyle(
                                            color: CupertinoColors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                },
                childCount: filtered.length,
              ),
            ),
          if (filtered.isNotEmpty)
            SliverToBoxAdapter(
              child: SizedBox(height: 24 + bottomPad),
            ),
        ],
      ),
    );
  }
}
