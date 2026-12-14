import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/crypto_service.dart';
import '../theme/hig_theme.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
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
  bool _togglingFilter = false;
  bool _togglingNsfwFilter = false;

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

  void _openEditGroupDialog(ConversationItem conv) {
    final s = AppStrings.of(context);
    final titleCtrl = TextEditingController(text: conv.title ?? '');
    final descCtrl = TextEditingController(text: conv.description);
    var colorHex = conv.avatarColor;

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
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                await widget.chatService.updateGroupDetails(
                  conv.id,
                  title: titleCtrl.text,
                  description: descCtrl.text,
                  avatarColor: colorHex,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(
                s.save,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          child: SafeArea(
            child: ListView(
              children: [
                CupertinoListSection.insetGrouped(
                  children: [
                    CupertinoTextFormFieldRow(
                      controller: titleCtrl,
                      prefix: Text(s.groupName),
                      textAlign: TextAlign.end,
                    ),
                    CupertinoTextFormFieldRow(
                      controller: descCtrl,
                      prefix: Text(s.groupDescription),
                      textAlign: TextAlign.end,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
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
                            size: 40,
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
                  ? 'Engeli Kaldır'
                  : 'Kişiyi Engelle',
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
              child: const Text('Susturmayı / Banı Kaldır'),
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
    final isBlocked = widget.chatService.isBlockedByMe(user.id);
    if (isBlocked) {
      try {
        await widget.chatService.unblockUser(user.id);
      } catch (e) {
        if (!mounted) return;
        _showBlockError(
          ChatService.formatBlockError(e, fallback: 'Engel kaldırılamadı.'),
        );
      }
      return;
    }

    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('${user.displayName} Engellensin mi?'),
        content: const Text(
          'Engellediğiniz kişi size doğrudan mesaj gönderemez, tepki bırakamaz ve sizi arayamaz.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppStrings.of(ctx).cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Engelle'),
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
        ChatService.formatBlockError(e, fallback: 'Kullanıcı engellenemedi.'),
      );
    }
  }

  void _showBlockError(String message) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Hata'),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tamam'),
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

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(conv.isGroup ? s.groupInfo : s.chatInfo),
        trailing: conv.isGroup && amIAdmin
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
              child: HigAvatar(
                initials: conv.displayInitials(myId),
                colorHex: conv.displayColor(myId),
                avatarUrl: conv.displayAvatarUrl(myId),
                size: 84,
                isGroup: conv.isGroup,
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
                child: Text(
                  conv.description,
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
                child: Text(
                  peer!.bio,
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
            if (!conv.isGroup && peer != null)
              CupertinoListSection.insetGrouped(
                footer: widget.chatService.hasBlockedMe(peer.id)
                    ? const Text('Bu kişi sizi engelledi.')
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
                          ? 'Engeli Kaldır'
                          : 'Kişiyi Engelle',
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
              CupertinoListSection.insetGrouped(
                header: const Text('MODERASYON VE FİLTRELER'),
                footer: Text(
                  amIAdmin
                      ? 'Küfür filtresi açıkken küfürler ### ile gizlenir ve ihlallerde artan susturma/ban uygulanır. NSFW filtresi açıkken uygunsuz görüntüler gönderilemez; kapalıyken herkeste bulanık görünür.'
                      : 'Küfür ve NSFW filtreleri yalnızca grup yöneticisi tarafından açılıp kapatılabilir. NSFW filtresi kapalıyken hassas görüntüler bulanık gösterilir.',
                ),
                children: [
                  CupertinoListTile(
                    leading: const Icon(
                      CupertinoIcons.shield_lefthalf_fill,
                      color: CupertinoColors.systemIndigo,
                    ),
                    title: const Text('Küfür Filtresi'),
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
                            conv.profanityFilterEnabled ? 'Açık' : 'Kapalı',
                            style: TextStyle(
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                  ),
                  CupertinoListTile(
                    leading: const Icon(
                      CupertinoIcons.eye_slash_fill,
                      color: CupertinoColors.systemPink,
                    ),
                    title: const Text('NSFW Filtresi'),
                    trailing: amIAdmin
                        ? (_togglingNsfwFilter
                            ? const CupertinoActivityIndicator()
                            : CupertinoSwitch(
                                value: conv.nsfwFilterEnabled,
                                onChanged: (val) async {
                                  setState(() => _togglingNsfwFilter = true);
                                  try {
                                    await widget.chatService
                                        .setGroupNsfwFilter(conv.id, val);
                                  } finally {
                                    if (mounted) {
                                      setState(
                                          () => _togglingNsfwFilter = false);
                                    }
                                  }
                                },
                              ))
                        : Text(
                            conv.nsfwFilterEnabled ? 'Açık' : 'Kapalı',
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
                  if (amIAdmin)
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
