import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/crypto_service.dart';
import '../theme/hig_theme.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/linkified_text.dart';
import '../widgets/member_tag_badge.dart';

class ChatInfoScreen extends StatefulWidget {
  final String conversationId;
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;

  const ChatInfoScreen({
    super.key,
    required this.conversationId,
    required this.authService,
    required this.chatService,
    required this.callService,
  });

  @override
  State<ChatInfoScreen> createState() => _ChatInfoScreenState();
}

class _ChatInfoScreenState extends State<ChatInfoScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _togglingFilter = false;
  bool _uploadingAvatar = false;

  @override
  void initState() {
    super.initState();
    widget.chatService.addListener(_onUpdate);
    widget.callService.addListener(_onUpdate);
    widget.chatService.loadModerationStates(widget.conversationId);
  }

  @override
  void dispose() {
    widget.chatService.removeListener(_onUpdate);
    widget.callService.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  ConversationItem? get _conv {
    for (final c in widget.chatService.conversations) {
      if (c.id == widget.conversationId) return c;
    }
    return null;
  }

  void _showSafetyNumberDialog(UserProfile peer) {
    final s = AppStrings.of(context);
    final me = widget.authService.currentProfile;
    if (me == null) return;
    final code = CryptoService.computePairwiseSafetyNumber(me, peer);

    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('${s.safetyNumbers}\n${peer.displayName}'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            children: [
              Text(
                code,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                s.safetyNumberDesc,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              Navigator.of(ctx).pop();
            },
            child: Text(s.copy),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.done),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAndUploadGroupAvatar(
    ConversationItem conv,
    ImageSource source,
  ) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 84,
    );
    if (picked == null) return;
    if (mounted) setState(() => _uploadingAvatar = true);
    try {
      final bytes = await picked.readAsBytes();
      await widget.chatService.uploadGroupAvatar(conv.id, bytes);
    } catch (e) {
      if (mounted) _showBlockError(e.toString());
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  void _showGroupAvatarOptions(ConversationItem conv) {
    final s = AppStrings.of(context);
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetCtx).pop();
              _pickAndUploadGroupAvatar(conv, ImageSource.gallery);
            },
            child: Text(s.sendPhotoGallery),
          ),
          if (!kIsWeb)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                _pickAndUploadGroupAvatar(conv, ImageSource.camera);
              },
              child: Text(s.takePhotoCamera),
            ),
          if (conv.avatarUrl != null && conv.avatarUrl!.isNotEmpty)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                try {
                  await widget.chatService.updateGroupDetails(
                    conv.id,
                    clearAvatar: true,
                  );
                } catch (e) {
                  if (mounted) _showBlockError(e.toString());
                }
              },
              child: Text(s.removePhoto),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(sheetCtx).pop(),
          child: Text(s.cancel),
        ),
      ),
    );
  }

  void _openEditGroupDialog(ConversationItem conv) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final amIAdmin = conv.amIAdmin(myId);
    final canEditName = amIAdmin || conv.allowMemberNameEdit;
    final canEditDesc = amIAdmin || conv.allowMemberDescEdit;
    final canEditAvatar = amIAdmin || conv.allowMemberAvatarEdit;

    final titleCtrl = TextEditingController(text: conv.title ?? '');
    final descCtrl = TextEditingController(text: conv.description);
    var colorHex = conv.avatarColor;
    var avatarUrl = conv.avatarUrl;
    var clearAvatar = false;
    var saving = false;
    var uploadingModalAvatar = false;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            middle: Text(s.editGroupDetails),
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(s.cancel),
            ),
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: saving || uploadingModalAvatar
                  ? null
                  : () async {
                      if (canEditName && titleCtrl.text.trim().isEmpty) return;
                      setModalState(() => saving = true);
                      try {
                        await widget.chatService.updateGroupDetails(
                          conv.id,
                          title: canEditName ? titleCtrl.text : null,
                          description: canEditDesc ? descCtrl.text : null,
                          avatarColor: canEditAvatar ? colorHex : null,
                          clearAvatar: canEditAvatar && clearAvatar,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (e) {
                        if (ctx.mounted) {
                          _showBlockError(e.toString());
                        }
                      } finally {
                        if (ctx.mounted) setModalState(() => saving = false);
                      }
                    },
              child: saving
                  ? const CupertinoActivityIndicator()
                  : Text(
                      s.save,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
            ),
          ),
          child: SafeArea(
            child: ListView(
              children: [
                const SizedBox(height: 18),
                Center(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      HigAvatar(
                        initials: conv.displayInitials(myId),
                        colorHex: colorHex,
                        avatarUrl: avatarUrl,
                        size: 84,
                        isGroup: true,
                      ),
                      if (uploadingModalAvatar)
                        Container(
                          width: 84,
                          height: 84,
                          decoration: const BoxDecoration(
                            color: Color(0x66000000),
                            shape: BoxShape.circle,
                          ),
                          child: const CupertinoActivityIndicator(
                            color: CupertinoColors.white,
                          ),
                        ),
                    ],
                  ),
                ),
                if (canEditAvatar)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        onPressed: uploadingModalAvatar
                            ? null
                            : () async {
                                final picked = await _picker.pickImage(
                                  source: ImageSource.gallery,
                                  maxWidth: 512,
                                  maxHeight: 512,
                                  imageQuality: 84,
                                );
                                if (picked == null) return;
                                setModalState(
                                    () => uploadingModalAvatar = true);
                                try {
                                  final bytes = await picked.readAsBytes();
                                  final url = await widget.chatService
                                      .uploadGroupAvatar(conv.id, bytes);
                                  if (ctx.mounted) {
                                    setModalState(() {
                                      avatarUrl = url;
                                      clearAvatar = false;
                                    });
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    _showBlockError(e.toString());
                                  }
                                } finally {
                                  if (ctx.mounted) {
                                    setModalState(
                                        () => uploadingModalAvatar = false);
                                  }
                                }
                              },
                        child: Text(
                          s.changePhoto,
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                      if (avatarUrl != null && avatarUrl!.isNotEmpty)
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          onPressed: uploadingModalAvatar
                              ? null
                              : () {
                                  setModalState(() {
                                    avatarUrl = null;
                                    clearAvatar = true;
                                  });
                                },
                          child: Text(
                            s.remove,
                            style: const TextStyle(
                              fontSize: 15,
                              color: CupertinoColors.systemRed,
                            ),
                          ),
                        ),
                    ],
                  ),
                CupertinoListSection.insetGrouped(
                  children: [
                    CupertinoTextFormFieldRow(
                      controller: titleCtrl,
                      prefix: Text(s.groupName),
                      enabled: canEditName,
                      textAlign: TextAlign.end,
                    ),
                    CupertinoTextFormFieldRow(
                      controller: descCtrl,
                      prefix: Text(s.groupDescription),
                      enabled: canEditDesc,
                      textAlign: TextAlign.end,
                    ),
                  ],
                ),
                if (canEditAvatar)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: HigTheme.avatarPaletteHex.map((hex) {
                        final selected = hex == colorHex;
                        return HigPointer(
                          child: GestureDetector(
                            onTap: () => setModalState(() => colorHex = hex),
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: HigTheme.parseHexColor(hex),
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(
                                        color: CupertinoColors.label
                                            .resolveFrom(ctx),
                                        width: 2.5,
                                      )
                                    : null,
                              ),
                              child: selected
                                  ? const Icon(
                                      CupertinoIcons.check_mark,
                                      color: CupertinoColors.white,
                                      size: 18,
                                    )
                                  : null,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openAddMemberPicker(ConversationItem conv) async {
    final existingIds = conv.members.map((m) => m.userId).toSet();
    final allUsers = await widget.chatService.searchUsers('');
    final candidates =
        allUsers.where((u) => !existingIds.contains(u.id)).toList();

    if (!mounted) return;
    final selected = <String, UserProfile>{};

    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final s = AppStrings.of(ctx);
          return CupertinoPageScaffold(
            navigationBar: CupertinoNavigationBar(
              middle: Text(s.addMember),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              trailing: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        await widget.chatService.addGroupMembers(
                          conv.id,
                          selected.values.toList(),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                child: Text(
                  '${s.add} (${selected.length})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            child: SafeArea(
              child: candidates.isEmpty
                  ? Center(child: Text(s.noUsersFound))
                  : ListView.builder(
                      itemCount: candidates.length,
                      itemBuilder: (ctx, i) {
                        final u = candidates[i];
                        final checked = selected.containsKey(u.id);
                        return HigListTile(
                          leading: HigAvatar(
                            initials: u.initials,
                            colorHex: u.avatarColor,
                            avatarUrl: u.avatarUrl,
                            size: 40,
                            liveUserId: u.id,
                          ),
                          title: Text(u.displayName),
                          subtitle: Text(u.handleWithTag),
                          trailing: Icon(
                            checked
                                ? CupertinoIcons.check_mark_circled_solid
                                : CupertinoIcons.circle,
                            color: checked
                                ? CupertinoColors.systemBlue
                                : CupertinoColors.tertiaryLabel
                                    .resolveFrom(ctx),
                          ),
                          onTap: () {
                            setModalState(() {
                              if (checked) {
                                selected.remove(u.id);
                              } else {
                                selected[u.id] = u;
                              }
                            });
                          },
                        );
                      },
                    ),
            ),
          );
        },
      ),
    );
  }

  void _onMemberTap(ConversationItem conv, ConversationMember member) {
    final profile = member.profile;
    final myId = widget.authService.currentProfile?.id ?? '';
    if (profile == null || member.userId == myId) return;

    final s = AppStrings.of(context);
    final amIAdmin = conv.amIAdmin(myId);
    final modState =
        widget.chatService.moderationFor(conv.id, member.userId);

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(profile.displayName),
        message: Text(profile.handleWithTag),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              _showSafetyNumberDialog(profile);
            },
            child: Text(s.safetyNumbers),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction:
                !widget.chatService.isBlockedByMe(profile.id),
            onPressed: () {
              Navigator.of(ctx).pop();
              _toggleBlockUser(profile);
            },
            child: Text(
              widget.chatService.isBlockedByMe(profile.id)
                  ? s.unblockUser
                  : s.blockUser,
            ),
          ),
          if (conv.isGroup &&
              amIAdmin &&
              modState != null &&
              (modState.isRestricted || modState.violationCount > 0))
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await widget.chatService.clearMemberModeration(
                  conv.id,
                  profile,
                );
              },
              child: Text(
                s.isTr ? 'Susturmayı / Banı Kaldır' : 'Lift Mute / Ban',
              ),
            ),
          if (conv.isGroup && amIAdmin && !member.isAdmin)
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await widget.chatService.promoteMemberToAdmin(
                  conv.id,
                  member.userId,
                );
              },
              child: Text(s.makeAdmin),
            ),
          if (conv.isGroup && amIAdmin)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(ctx).pop();
                _confirmRemoveMember(conv.id, profile);
              },
              child: Text(s.remove),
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

  Future<void> _toggleBlockUser(UserProfile user) async {
    final s = AppStrings.of(context);
    final isBlocked = widget.chatService.isBlockedByMe(user.id);
    if (isBlocked) {
      try {
        await widget.chatService.unblockUser(user.id);
      } catch (e) {
        if (!mounted) return;
        _showBlockError(
          ChatService.formatBlockError(
            e,
            fallback: s.isTr ? 'Engel kaldırılamadı.' : 'Could not unblock user.',
          ),
        );
      }
      return;
    }

    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(
          s.isTr
              ? '${user.displayName} Engellensin mi?'
              : 'Block ${user.displayName}?',
        ),
        content: Text(
          s.isTr
              ? 'Engellediğiniz kişi size doğrudan mesaj gönderemez, tepki bırakamaz ve sizi arayamaz.'
              : 'A blocked user cannot send you direct messages, react, or call you.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppStrings.of(ctx).cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(s.isTr ? 'Engelle' : 'Block'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await widget.chatService.blockUser(user.id);
    } catch (e) {
      if (!mounted) return;
      _showBlockError(
        ChatService.formatBlockError(
          e,
          fallback: s.isTr ? 'Kullanıcı engellenemedi.' : 'Could not block user.',
        ),
      );
    }
  }

  void _showBlockError(String message) {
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

  void _confirmRemoveMember(String convId, UserProfile member) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(member.displayName),
        content: Text(s.removeMemberConfirm),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.of(ctx).pop();
              await widget.chatService.removeGroupMember(convId, member);
            },
            child: Text(s.remove),
          ),
        ],
      ),
    );
  }

  void _showMuteOptions(ConversationItem conv) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final isMuted = conv.amIMuted(myId);

    Future<void> applyMute(DateTime? until) async {
      try {
        await widget.chatService.setConversationMute(conv.id, until);
      } catch (e) {
        if (mounted) _showBlockError(e.toString());
      }
    }

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(s.muteNotifications),
        message: Text(
          conv.isGroup
              ? (s.isTr
                  ? 'Sessize alınsa bile @etiketlendiğiniz mesajlarda bildirim almaya devam edersiniz.'
                  : 'Even when muted, you will still be notified when @mentioned.')
              : (s.isTr
                  ? 'Bu sohbetten gelecek bildirimleri geçici veya süresiz olarak kapatın.'
                  : 'Temporarily or permanently silence notifications from this chat.'),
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

  String _muteStatusLabel(ConversationItem conv, String myId) {
    final s = AppStrings.of(context);
    final until = conv.myMutedUntil(myId);
    if (until == null || !until.isAfter(DateTime.now())) {
      return s.isTr ? 'Açık' : 'On';
    }
    if (until.year >= 2090) {
      return s.isTr ? 'Süresiz Sessiz' : 'Muted Forever';
    }
    return DateFormat('dd.MM HH:mm').format(until.toLocal());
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
              await widget.chatService.leaveGroup(conv.id);
              if (mounted) {
                Navigator.of(context).popUntil((route) => route.isFirst);
              }
            },
            child: Text(s.leaveGroup),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final conv = _conv;
    final myId = widget.authService.currentProfile?.id ?? '';

    if (conv == null) {
      return CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(middle: Text(s.chatInfo)),
        child: const Center(child: CupertinoActivityIndicator()),
      );
    }

    final peer = conv.peerProfile(myId);
    final amIAdmin = conv.amIAdmin(myId);
    final canEditAnyGroupInfo = conv.isGroup &&
        (amIAdmin ||
            conv.allowMemberNameEdit ||
            conv.allowMemberDescEdit ||
            conv.allowMemberAvatarEdit);
    final canEditAvatar = conv.isGroup && (amIAdmin || conv.allowMemberAvatarEdit);
    final canAddUsers = conv.isGroup && (amIAdmin || conv.allowMemberAddUsers);

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(conv.isGroup ? s.groupInfo : s.chatInfo),
        trailing: canEditAnyGroupInfo
            ? HigPointer(
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => _openEditGroupDialog(conv),
                  child: Text(s.edit),
                ),
              )
            : null,
      ),
      child: SafeArea(
        child: ListView(
          children: [
            const SizedBox(height: 20),
            Center(
              child: HigPointer(
                enabled: canEditAvatar && !_uploadingAvatar,
                child: GestureDetector(
                  onTap: (canEditAvatar && !_uploadingAvatar)
                      ? () => _showGroupAvatarOptions(conv)
                      : null,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      HigAvatar(
                        initials: conv.displayInitials(myId),
                        colorHex: conv.displayColor(myId),
                        avatarUrl: conv.displayAvatarUrl(myId),
                        size: 84,
                        isGroup: conv.isGroup,
                        liveUserId:
                            conv.isGroup ? null : conv.peerProfile(myId)?.id,
                      ),
                      if (_uploadingAvatar)
                        Container(
                          width: 84,
                          height: 84,
                          decoration: const BoxDecoration(
                            color: Color(0x66000000),
                            shape: BoxShape.circle,
                          ),
                          child: const CupertinoActivityIndicator(
                            color: CupertinoColors.white,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              conv.displayTitle(myId),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            if (conv.isGroup)
              Text(
                '${conv.members.length} ${s.membersCount} · Epoch #${conv.currentEpoch}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(
                      '@${peer?.username ?? ''}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: CupertinoColors.secondaryLabel
                            .resolveFrom(context),
                      ),
                    ),
                    if (peer?.memberTag != null)
                      MemberTagBadge(tag: peer!.memberTag!),
                    if (peer?.isModerator == true) const ModBadge(),
                  ],
                ),
              ),
            if (conv.isGroup && conv.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: LinkifiedText(
                  text: conv.description,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ),
            ] else if (!conv.isGroup && (peer?.bio.isNotEmpty ?? false)) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: LinkifiedText(
                  text: peer!.bio,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: HigActionCardButton(
                      icon: CupertinoIcons.phone_fill,
                      label: s.voiceCall,
                      onPressed: (!conv.isGroup &&
                              peer != null &&
                              widget.chatService.isDmBlocked(peer.id))
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.callService.startCall(
                                conversationId: conv.id,
                                isVideo: false,
                              );
                            },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: HigActionCardButton(
                      icon: CupertinoIcons.video_camera_solid,
                      label: s.videoCall,
                      onPressed: (!widget.callService.hasCamera ||
                              (!conv.isGroup &&
                                  peer != null &&
                                  widget.chatService.isDmBlocked(peer.id)))
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              widget.callService.startCall(
                                conversationId: conv.id,
                                isVideo: true,
                              );
                            },
                    ),
                  ),
                ],
              ),
            ),
            CupertinoListSection.insetGrouped(
              children: [
                HigListTile(
                  leading: Icon(
                    conv.amIMuted(myId)
                        ? CupertinoIcons.bell_slash_fill
                        : CupertinoIcons.bell_fill,
                    color: conv.amIMuted(myId)
                        ? CupertinoColors.systemOrange
                        : CupertinoColors.systemBlue,
                  ),
                  title: Text(
                    conv.amIMuted(myId)
                        ? s.notificationsMuted
                        : (s.isTr ? 'Bildirimler' : 'Notifications'),
                  ),
                  subtitle: conv.isGroup && conv.amIMuted(myId)
                      ? Text(
                          s.isTr
                              ? '@etiketlemeler yine de bildirim gönderir'
                              : '@mentions still send notifications',
                        )
                      : null,
                  additionalInfo: Text(_muteStatusLabel(conv, myId)),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () => _showMuteOptions(conv),
                ),
              ],
            ),
            if (!conv.isGroup && peer != null)
              CupertinoListSection.insetGrouped(
                footer: widget.chatService.hasBlockedMe(peer.id)
                    ? Text(
                        s.isTr
                            ? 'Bu kişi sizi engelledi.'
                            : 'This user has blocked you.',
                      )
                    : null,
                children: [
                  HigListTile(
                    leading: const Icon(
                      CupertinoIcons.lock_shield_fill,
                      color: CupertinoColors.systemGreen,
                    ),
                    title: Text(s.safetyNumbers),
                    trailing: const CupertinoListTileChevron(),
                    onTap: () => _showSafetyNumberDialog(peer),
                  ),
                  HigListTile(
                    leading: Icon(
                      widget.chatService.isBlockedByMe(peer.id)
                          ? CupertinoIcons.check_mark_circled
                          : CupertinoIcons.nosign,
                      color: widget.chatService.isBlockedByMe(peer.id)
                          ? CupertinoColors.systemBlue
                          : CupertinoColors.systemRed,
                    ),
                    title: Text(
                      widget.chatService.isBlockedByMe(peer.id)
                          ? s.unblockUser
                          : s.blockUser,
                      style: TextStyle(
                        color: widget.chatService.isBlockedByMe(peer.id)
                            ? CupertinoColors.systemBlue
                            : CupertinoColors.systemRed,
                      ),
                    ),
                    onTap: () => _toggleBlockUser(peer),
                  ),
                ],
              ),
            if (conv.isGroup) ...[
              if (amIAdmin)
                CupertinoListSection.insetGrouped(
                  children: [
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.slider_horizontal_3,
                        color: CupertinoColors.systemBlue,
                      ),
                      title: Text(s.groupSettings),
                      subtitle: Text(
                        s.isTr
                            ? 'Grup ismi, açıklama, avatar ve üye ekleme izinleri'
                            : 'Group name, description, avatar and member permissions',
                      ),
                      trailing: const CupertinoListTileChevron(),
                      onTap: () {
                        Navigator.of(context).push(
                          CupertinoPageRoute(
                            builder: (_) => _GroupSettingsScreen(
                              conversationId: conv.id,
                              chatService: widget.chatService,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              CupertinoListSection.insetGrouped(
                header: Text(
                  s.isTr ? 'MODERASYON VE FİLTRELER' : 'MODERATION & FILTERS',
                ),
                footer: Text(
                  amIAdmin
                      ? (s.isTr
                          ? 'Küfür filtresi açıkken küfürler ### ile gizlenir ve ihlallerde artan susturma/ban uygulanır.'
                          : 'When enabled, profanity is masked with ### and repeated violations trigger escalating mutes/bans.')
                      : (s.isTr
                          ? 'Küfür filtresi yalnızca grup yöneticisi tarafından açılıp kapatılabilir.'
                          : 'Only group admins can toggle the profanity filter.'),
                ),
                children: [
                  CupertinoListTile(
                    leading: const Icon(
                      CupertinoIcons.shield_lefthalf_fill,
                      color: CupertinoColors.systemIndigo,
                    ),
                    title: Text(
                      s.isTr ? 'Küfür Filtresi' : 'Profanity Filter',
                    ),
                    trailing: amIAdmin
                        ? (_togglingFilter
                            ? const CupertinoActivityIndicator()
                            : CupertinoSwitch(
                                value: conv.profanityFilterEnabled,
                                onChanged: (val) async {
                                  setState(() => _togglingFilter = true);
                                  try {
                                    await widget.chatService
                                        .setGroupProfanityFilter(conv.id, val);
                                  } finally {
                                    if (mounted) {
                                      setState(() => _togglingFilter = false);
                                    }
                                  }
                                },
                              ))
                        : Text(
                            conv.profanityFilterEnabled
                                ? (s.isTr ? 'Açık' : 'On')
                                : (s.isTr ? 'Kapalı' : 'Off'),
                            style: TextStyle(
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                  ),
                ],
              ),
              CupertinoListSection.insetGrouped(
                header: Text('${conv.members.length} ${s.membersCount.toUpperCase()}'),
                children: [
                  if (canAddUsers)
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.person_add_solid,
                        color: CupertinoColors.systemBlue,
                      ),
                      title: Text(
                        s.addMember,
                        style: const TextStyle(
                          color: CupertinoColors.systemBlue,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onTap: () => _openAddMemberPicker(conv),
                    ),
                  ...conv.members.map((m) {
                    final p = m.profile;
                    if (p == null) return const SizedBox.shrink();
                    final isMe = m.userId == myId;
                    final mod =
                        widget.chatService.moderationFor(conv.id, m.userId);
                    return HigListTile(
                      leading: HigAvatar(
                        initials: p.initials,
                        colorHex: p.avatarColor,
                        avatarUrl: p.avatarUrl,
                        size: 38,
                        liveUserId: p.id,
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              isMe ? '${p.displayName} (Sen)' : p.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (p.isModerator) ...[
                            const SizedBox(width: 6),
                            const ModBadge(fontSize: 10),
                          ],
                        ],
                      ),
                      subtitle: Text(p.handleWithTag),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (mod != null && mod.isRestricted)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (mod.isBanned
                                        ? CupertinoColors.systemRed
                                        : CupertinoColors.systemOrange)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                mod.isBanned ? 'Banlı' : 'Susturuldu',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: mod.isBanned
                                      ? CupertinoColors.systemRed
                                      : CupertinoColors.systemOrange,
                                ),
                              ),
                            ),
                          if (m.isAdmin)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: CupertinoColors.systemBlue
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                s.adminBadge,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.systemBlue,
                                ),
                              ),
                            ),
                          if (!isMe) ...[
                            const SizedBox(width: 6),
                            const CupertinoListTileChevron(),
                          ],
                        ],
                      ),
                      onTap: isMe ? null : () => _onMemberTap(conv, m),
                    );
                  }),
                ],
              ),
              CupertinoListSection.insetGrouped(
                children: [
                  HigListTile(
                    leading: const Icon(
                      CupertinoIcons.square_arrow_right,
                      color: CupertinoColors.systemRed,
                    ),
                    title: Text(
                      s.leaveGroup,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onTap: () => _confirmLeaveGroup(conv),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GroupSettingsScreen extends StatefulWidget {
  final String conversationId;
  final ChatService chatService;

  const _GroupSettingsScreen({
    required this.conversationId,
    required this.chatService,
  });

  @override
  State<_GroupSettingsScreen> createState() => _GroupSettingsScreenState();
}

class _GroupSettingsScreenState extends State<_GroupSettingsScreen> {
  String? _busyKey;

  @override
  void initState() {
    super.initState();
    widget.chatService.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.chatService.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  ConversationItem? get _conv {
    for (final c in widget.chatService.conversations) {
      if (c.id == widget.conversationId) return c;
    }
    return null;
  }

  Future<void> _setSetting(String key, bool allowEveryone) async {
    if (_busyKey != null) return;
    setState(() => _busyKey = key);
    try {
      await widget.chatService.updateGroupSetting(
        widget.conversationId,
        settingKey: key,
        allowEveryone: allowEveryone,
      );
    } catch (e) {
      if (mounted) {
        showCupertinoDialog<void>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: const Text('Hata'),
            content: Text(e.toString()),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Tamam'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Widget _buildPermissionRow({
    required String settingKey,
    required IconData icon,
    required Color iconColor,
    required String title,
    required bool currentAllowEveryone,
  }) {
    final isBusy = _busyKey == settingKey;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: iconColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  currentAllowEveryone
                      ? (AppStrings.of(context).isTr ? 'Herkes' : 'Everyone')
                      : (AppStrings.of(context).isTr
                          ? 'Sadece Yöneticiler'
                          : 'Admins Only'),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isBusy)
            const CupertinoActivityIndicator()
          else
            CupertinoSlidingSegmentedControl<bool>(
              groupValue: currentAllowEveryone,
              onValueChanged: (val) {
                if (val == null || val == currentAllowEveryone) return;
                HapticFeedback.selectionClick();
                _setSetting(settingKey, val);
              },
              children: {
                false: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    AppStrings.of(context).isTr ? 'Yöneticiler' : 'Admins',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                true: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    AppStrings.of(context).isTr ? 'Herkes' : 'Everyone',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final conv = _conv;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.groupSettings),
      ),
      child: SafeArea(
        child: conv == null
            ? const Center(child: CupertinoActivityIndicator())
            : ListView(
                children: [
                  CupertinoListSection.insetGrouped(
                    header: Text(
                      s.isTr
                          ? 'GRUP DÜZENLEME İZİNLERİ'
                          : 'GROUP EDIT PERMISSIONS',
                    ),
                    footer: Text(
                      s.isTr
                          ? 'Bu ayarları yalnızca grup yöneticileri görebilir ve değiştirebilir. Yapılan değişiklikler sohbete sistem mesajı olarak bildirilir.'
                          : 'Only group admins can view and change these settings. Changes are announced in the chat.',
                    ),
                    children: [
                      _buildPermissionRow(
                        settingKey: 'name',
                        icon: CupertinoIcons.textformat,
                        iconColor: CupertinoColors.systemBlue,
                        title: s.isTr
                            ? 'Grup İsmini Değiştirme'
                            : 'Edit Group Name',
                        currentAllowEveryone: conv.allowMemberNameEdit,
                      ),
                      _buildPermissionRow(
                        settingKey: 'description',
                        icon: CupertinoIcons.text_alignleft,
                        iconColor: CupertinoColors.systemTeal,
                        title: s.isTr
                            ? 'Grup Açıklamasını Değiştirme'
                            : 'Edit Group Description',
                        currentAllowEveryone: conv.allowMemberDescEdit,
                      ),
                      _buildPermissionRow(
                        settingKey: 'avatar',
                        icon: CupertinoIcons.photo_fill,
                        iconColor: CupertinoColors.systemPurple,
                        title: s.isTr
                            ? 'Grup Avatarını Değiştirme'
                            : 'Edit Group Avatar',
                        currentAllowEveryone: conv.allowMemberAvatarEdit,
                      ),
                    ],
                  ),
                  CupertinoListSection.insetGrouped(
                    header: Text(
                      s.isTr ? 'ÜYE YÖNETİMİ' : 'MEMBER MANAGEMENT',
                    ),
                    children: [
                      _buildPermissionRow(
                        settingKey: 'add_users',
                        icon: CupertinoIcons.person_badge_plus_fill,
                        iconColor: CupertinoColors.systemGreen,
                        title: s.isTr ? 'Kullanıcı Ekleme' : 'Add Members',
                        currentAllowEveryone: conv.allowMemberAddUsers,
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
