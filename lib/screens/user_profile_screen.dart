import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../widgets/feed_post_card.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/linkified_text.dart';
import '../widgets/member_tag_badge.dart';
import 'chat_room_screen.dart';

/// Instagram-style user profile screen with stats, bio, follow/close-friend/message actions,
/// and a 3-column square posts grid.
class UserProfileScreen extends StatefulWidget {
  final UserProfile initialProfile;
  final AuthService authService;
  final FeedService feedService;
  final FeedAudioController feedAudioController;
  final ChatService? chatService;
  final CallService? callService;
  final VoidCallback? onEditProfile;
  final VoidCallback? onCreatePost;
  final ValueChanged<FeedPost>? onQuotePost;
  final ValueChanged<String>? onHashtagSelected;

  const UserProfileScreen({
    super.key,
    required this.initialProfile,
    required this.authService,
    required this.feedService,
    required this.feedAudioController,
    this.chatService,
    this.callService,
    this.onEditProfile,
    this.onCreatePost,
    this.onQuotePost,
    this.onHashtagSelected,
  });

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  late UserProfile _profile;
  ProfileSocialStats _stats = const ProfileSocialStats();
  List<FeedPost> _posts = [];
  bool _loading = true;
  bool _openingDm = false;
  String? _error;

  bool get _isOwnProfile =>
      _profile.id == widget.authService.currentProfile?.id;

  @override
  void initState() {
    super.initState();
    _profile = widget.initialProfile;
    widget.feedService.addListener(_onServiceChanged);
    widget.authService.addListener(_onAuthChanged);
    _loadProfileData();
  }

  @override
  void dispose() {
    widget.feedService.removeListener(_onServiceChanged);
    widget.authService.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  void _onAuthChanged() {
    if (_isOwnProfile && widget.authService.currentProfile != null && mounted) {
      setState(() => _profile = widget.authService.currentProfile!);
    }
  }

  Future<void> _loadProfileData() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        widget.feedService.loadProfileSocialStats(_profile.id),
        widget.feedService.loadUserPosts(_profile.id),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0] as ProfileSocialStats;
        _posts = results[1] as List<FeedPost>;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _toggleFollow() async {
    HapticFeedback.selectionClick();
    final wasFollowing = widget.feedService.isFollowing(_profile.id);
    try {
      final resultStatus = await widget.feedService.toggleFollow(_profile.id);
      if (mounted) {
        final nowFollowing = resultStatus == 'following';
        final nowRequested = resultStatus == 'requested';
        final delta = nowFollowing == wasFollowing
            ? 0
            : (nowFollowing ? 1 : -1);
        final nextFollowers =
            (_stats.followerCount + delta).clamp(0, 1 << 30);
        setState(() {
          _stats = ProfileSocialStats(
            postCount: _stats.postCount,
            followerCount: nextFollowers,
            followingCount: _stats.followingCount,
            isPrivate: _stats.isPrivate,
            canViewContent: _stats.canViewContent || nowFollowing,
            isRequested: nowRequested,
            pendingRequestCount: _stats.pendingRequestCount,
          );
        });
        if (nowFollowing && !wasFollowing) {
          await _loadProfileData();
        }
      }
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _openConnectionsSheet(String kind) async {
    final s = AppStrings.of(context);
    final isLocked = !_isOwnProfile &&
        (_profile.isPrivate || _stats.isPrivate) &&
        !_stats.canViewContent;
    if (isLocked) {
      showFriendlyErrorDialog(
        context,
        s.isTr
            ? 'Bu hesap gizli. Takipçi ve takip edilen listesini görmek için takip edin.'
            : 'This account is private. Follow to view followers and following.',
      );
      return;
    }

    HapticFeedback.selectionClick();
    final title = kind == 'followers'
        ? (s.isTr ? 'Takipçiler' : 'Followers')
        : (s.isTr ? 'Takip Edilenler' : 'Following');
    final future = widget.feedService.loadProfileConnections(_profile.id, kind);

    await showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => FutureBuilder<List<UserProfile>>(
        future: future,
        builder: (ctx, snap) {
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final sep = CupertinoColors.separator.resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
          final users = snap.data ?? const <UserProfile>[];

          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.62,
            decoration: BoxDecoration(
              color: bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sep,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        HigPointer(
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.5, color: sep),
                  Expanded(
                    child: snap.connectionState == ConnectionState.waiting
                        ? const Center(child: CupertinoActivityIndicator())
                        : snap.hasError
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    FriendlyError.from(
                                      snap.error!,
                                      isTr: s.isTr,
                                    ).message,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: secondary),
                                  ),
                                ),
                              )
                            : users.isEmpty
                                ? Center(
                                    child: Text(
                                      kind == 'followers'
                                          ? (s.isTr
                                              ? 'Henüz takipçi yok.'
                                              : 'No followers yet.')
                                          : (s.isTr
                                              ? 'Kimseyi takip etmiyor.'
                                              : 'Not following anyone yet.'),
                                      style: TextStyle(color: secondary),
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.all(14),
                                    itemCount: users.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 8),
                                    itemBuilder: (_, idx) {
                                      final u = users[idx];
                                      return HigHoverSurface(
                                        onTap: () {
                                          Navigator.of(sheetCtx).pop();
                                          if (u.id == _profile.id) return;
                                          Navigator.of(context).push(
                                            CupertinoPageRoute<void>(
                                              builder: (_) => UserProfileScreen(
                                                initialProfile: u,
                                                authService: widget.authService,
                                                feedService: widget.feedService,
                                                feedAudioController:
                                                    widget.feedAudioController,
                                                chatService: widget.chatService,
                                                callService: widget.callService,
                                                onQuotePost: widget.onQuotePost,
                                                onHashtagSelected:
                                                    widget.onHashtagSelected,
                                              ),
                                            ),
                                          );
                                        },
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                        baseColor: cardBg,
                                        child: Row(
                                          children: [
                                            HigAvatar(
                                              initials: u.initials,
                                              colorHex: u.avatarColor,
                                              avatarUrl: u.avatarUrl,
                                              size: 40,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          u.displayName,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 14.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                      if (u.isPrivate) ...[
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Icon(
                                                          CupertinoIcons
                                                              .lock_fill,
                                                          size: 12,
                                                          color: secondary,
                                                        ),
                                                      ],
                                                      if (u.memberTag !=
                                                          null) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        MemberTagBadge(
                                                          tag: u.memberTag!,
                                                          fontSize: 9.5,
                                                        ),
                                                      ],
                                                      if (u.isModerator) ...[
                                                        const SizedBox(
                                                          width: 5,
                                                        ),
                                                        const ModBadge(
                                                          fontSize: 9.5,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  Text(
                                                    '@${u.username}',
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      color: secondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const CupertinoListTileChevron(),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _toggleCloseFriend() async {
    HapticFeedback.selectionClick();
    try {
      await widget.feedService.toggleCloseFriend(_profile.id);
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _openMessage() async {
    final chat = widget.chatService;
    final call = widget.callService;
    if (chat == null || call == null || _openingDm) return;
    setState(() => _openingDm = true);
    try {
      final conv = await chat.createOrOpenDm(_profile);
      if (!mounted) return;
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => ChatRoomScreen(
            conversationId: conv.id,
            authService: widget.authService,
            chatService: chat,
            callService: call,
          ),
        ),
      );
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _openingDm = false);
    }
  }

  void _openPostDetail(FeedPost post) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => ProfilePostDetailScreen(
          initialPost: post,
          authService: widget.authService,
          feedService: widget.feedService,
          feedAudioController: widget.feedAudioController,
          chatService: widget.chatService,
          callService: widget.callService,
          onQuotePost: widget.onQuotePost,
          onHashtagSelected: widget.onHashtagSelected,
          onPostChanged: (updated) {
            if (!mounted) return;
            setState(() {
              final idx = _posts.indexWhere((p) => p.id == updated.id);
              if (idx != -1) {
                final copy = List<FeedPost>.from(_posts);
                copy[idx] = updated;
                _posts = copy;
              }
            });
          },
          onPostRemoved: (postId) {
            if (!mounted) return;
            setState(() {
              _posts = _posts.where((p) => p.id != postId).toList();
              _stats = ProfileSocialStats(
                postCount: _stats.postCount > 0 ? _stats.postCount - 1 : 0,
                followerCount: _stats.followerCount,
                followingCount: _stats.followingCount,
              );
            });
          },
        ),
      ),
    );
  }

  Future<void> _openProfileByUsername(String username) async {
    if (username.toLowerCase() == _profile.username.toLowerCase()) return;
    try {
      final user = await widget.feedService.findProfileByUsername(username);
      if (!mounted) return;
      if (user == null) {
        final s = AppStrings.of(context);
        showFriendlyErrorDialog(
          context,
          s.isTr ? '@$username bulunamadı.' : '@$username was not found.',
        );
        return;
      }
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => UserProfileScreen(
            initialProfile: user,
            authService: widget.authService,
            feedService: widget.feedService,
            feedAudioController: widget.feedAudioController,
            chatService: widget.chatService,
            callService: widget.callService,
            onQuotePost: widget.onQuotePost,
            onHashtagSelected: widget.onHashtagSelected,
          ),
        ),
      );
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  void _handleHashtagTap(String tag) {
    if (widget.onHashtagSelected != null) {
      widget.onHashtagSelected!(tag);
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    unawaited(widget.feedService.refreshFeed(hashtag: tag));
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _statColumn(
    BuildContext context, {
    required int count,
    required String label,
    VoidCallback? onTap,
  }) {
    final col = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$count',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            color: CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
        ),
      ],
    );
    if (onTap == null) {
      return Expanded(child: col);
    }
    return Expanded(
      child: HigPointer(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: col,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isFollowing = widget.feedService.isFollowing(_profile.id);
    final isRequested = _stats.isRequested ||
        widget.feedService.hasPendingFollowRequest(_profile.id);
    final isProfilePrivate = _profile.isPrivate || _stats.isPrivate;
    final isLockedForViewer =
        !_isOwnProfile && isProfilePrivate && !_stats.canViewContent;
    final isCloseFriend = widget.feedService.isCloseFriend(_profile.id);
    final incomingRequests = _isOwnProfile
        ? widget.feedService.incomingFollowRequests
        : const <FollowRequestItem>[];
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isProfilePrivate) ...[
              Icon(CupertinoIcons.lock_fill, size: 14, color: secondary),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                '@${_profile.username}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        trailing: _isOwnProfile && widget.onEditProfile != null
            ? HigPointer(
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: widget.onEditProfile,
                  child: const Icon(CupertinoIcons.pencil, size: 22),
                ),
              )
            : null,
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (_, constraints) {
            final sidePad =
                ((constraints.maxWidth - 680) / 2).clamp(0.0, double.infinity);

            return CustomScrollView(
              slivers: [
                CupertinoSliverRefreshControl(
                  onRefresh: _loadProfileData,
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    sidePad + 16,
                    18,
                    sidePad + 16,
                    14,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            HigAvatar(
                              initials: _profile.initials,
                              colorHex: _profile.avatarColor,
                              avatarUrl: _profile.avatarUrl,
                              size: 80,
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: Row(
                                children: [
                                  _statColumn(
                                    context,
                                    count: _stats.postCount,
                                    label: s.isTr ? 'Gönderi' : 'Posts',
                                  ),
                                  _statColumn(
                                    context,
                                    count: _stats.followerCount,
                                    label: s.isTr ? 'Takipçi' : 'Followers',
                                    onTap: () => unawaited(
                                      _openConnectionsSheet('followers'),
                                    ),
                                  ),
                                  _statColumn(
                                    context,
                                    count: _stats.followingCount,
                                    label: s.isTr ? 'Takip' : 'Following',
                                    onTap: () => unawaited(
                                      _openConnectionsSheet('following'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Text(
                              _profile.displayName,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (_profile.memberTag != null)
                              MemberTagBadge(
                                tag: _profile.memberTag!,
                                fontSize: 10.5,
                              ),
                            if (_profile.isModerator)
                              const ModBadge(fontSize: 10),
                          ],
                        ),
                        if (_profile.schoolCode != null &&
                            _profile.schoolCode!.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: CupertinoColors.systemOrange
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  CupertinoIcons.building_2_fill,
                                  size: 12,
                                  color: CupertinoColors.systemOrange,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    SchoolsData.fullLabel(_profile.schoolCode),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: CupertinoColors.systemOrange,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_profile.bio.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          LinkifiedText(
                            text: _profile.bio,
                            style: const TextStyle(fontSize: 14, height: 1.35),
                            highlightMentions: true,
                            highlightHashtags: true,
                            onMentionTap: (u) =>
                                unawaited(_openProfileByUsername(u)),
                            onHashtagTap: _handleHashtagTap,
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (_isOwnProfile)
                          Row(
                            children: [
                              if (widget.onEditProfile != null)
                                Expanded(
                                  child: HigHoverSurface(
                                    onTap: widget.onEditProfile,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                    baseColor: CupertinoColors
                                        .tertiarySystemFill
                                        .resolveFrom(context),
                                    child: Center(
                                      child: Text(
                                        s.isTr
                                            ? 'Profili Düzenle'
                                            : 'Edit Profile',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (widget.onEditProfile != null &&
                                  widget.onCreatePost != null)
                                const SizedBox(width: 8),
                              if (widget.onCreatePost != null)
                                Expanded(
                                  child: HigHoverSurface(
                                    onTap: widget.onCreatePost,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                    baseColor: CupertinoColors.systemBlue,
                                    child: Center(
                                      child: Text(
                                        s.newPost,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: CupertinoColors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: HigHoverSurface(
                                  onTap: _toggleFollow,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 9,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  baseColor: (isFollowing || isRequested)
                                      ? CupertinoColors.tertiarySystemFill
                                          .resolveFrom(context)
                                      : CupertinoColors.systemBlue,
                                  child: Center(
                                    child: Text(
                                      isFollowing
                                          ? s.following
                                          : (isRequested
                                              ? (s.isTr
                                                  ? 'İstek Gönderildi'
                                                  : 'Requested')
                                              : (isProfilePrivate
                                                  ? (s.isTr
                                                      ? 'İstek Gönder'
                                                      : 'Request')
                                                  : s.follow)),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: (isFollowing || isRequested)
                                            ? CupertinoColors.label
                                                .resolveFrom(context)
                                            : CupertinoColors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (widget.chatService != null &&
                                  widget.callService != null) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: HigHoverSurface(
                                    onTap: _openingDm ? null : _openMessage,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                    baseColor: CupertinoColors
                                        .tertiarySystemFill
                                        .resolveFrom(context),
                                    child: Center(
                                      child: _openingDm
                                          ? const CupertinoActivityIndicator(
                                              radius: 8,
                                            )
                                          : Text(
                                              s.isTr ? 'Mesaj' : 'Message',
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              HigHoverSurface(
                                onTap: _toggleCloseFriend,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                borderRadius: BorderRadius.circular(10),
                                selected: isCloseFriend,
                                selectedColor: CupertinoColors.systemGreen
                                    .withValues(alpha: 0.16),
                                baseColor: CupertinoColors.tertiarySystemFill
                                    .resolveFrom(context),
                                child: Icon(
                                  isCloseFriend
                                      ? CupertinoIcons.star_fill
                                      : CupertinoIcons.star,
                                  size: 18,
                                  color: isCloseFriend
                                      ? CupertinoColors.systemGreen
                                      : secondary,
                                ),
                              ),
                            ],
                          ),
                        if (incomingRequests.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: CupertinoColors.systemOrange
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: CupertinoColors.systemOrange
                                    .withValues(alpha: 0.35),
                                width: 0.7,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.isTr
                                      ? 'Takip İstekleri (${incomingRequests.length})'
                                      : 'Follow Requests (${incomingRequests.length})',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: CupertinoColors.systemOrange,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                for (final req in incomingRequests.take(3)) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      children: [
                                        HigAvatar(
                                          initials:
                                              req.requester?.initials ?? '?',
                                          colorHex:
                                              req.requester?.avatarColor ??
                                                  '#007AFF',
                                          avatarUrl: req.requester?.avatarUrl,
                                          size: 30,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            req.requester?.displayName ??
                                                '@${req.requester?.username ?? ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        HigPointer(
                                          child: CupertinoButton(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 4,
                                            ),
                                            minimumSize: const Size(26, 26),
                                            color: CupertinoColors.systemBlue,
                                            borderRadius:
                                                BorderRadius.circular(7),
                                            onPressed: () async {
                                              try {
                                                await widget.feedService
                                                    .respondFollowRequest(
                                                  req.requesterId,
                                                  accept: true,
                                                );
                                                if (mounted) {
                                                  await _loadProfileData();
                                                }
                                              } catch (e) {
                                                if (mounted) {
                                                  showFriendlyErrorDialog(
                                                    context,
                                                    e,
                                                  );
                                                }
                                              }
                                            },
                                            child: Text(
                                              s.isTr ? 'Onayla' : 'Accept',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: CupertinoColors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        HigPointer(
                                          child: CupertinoButton(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 4,
                                            ),
                                            minimumSize: const Size(26, 26),
                                            color: CupertinoColors
                                                .tertiarySystemFill
                                                .resolveFrom(context),
                                            borderRadius:
                                                BorderRadius.circular(7),
                                            onPressed: () async {
                                              try {
                                                await widget.feedService
                                                    .respondFollowRequest(
                                                  req.requesterId,
                                                  accept: false,
                                                );
                                              } catch (e) {
                                                if (mounted) {
                                                  showFriendlyErrorDialog(
                                                    context,
                                                    e,
                                                  );
                                                }
                                              }
                                            },
                                            child: Icon(
                                              CupertinoIcons.xmark,
                                              size: 13,
                                              color: CupertinoColors.label
                                                  .resolveFrom(context),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: CupertinoColors.separator
                                    .resolveFrom(context),
                                width: 0.6,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(CupertinoIcons.square_grid_3x2_fill,
                                  size: 16),
                              const SizedBox(width: 6),
                              Text(
                                s.isTr
                                    ? 'Gönderiler (${_posts.length})'
                                    : 'Posts (${_posts.length})',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: CupertinoColors.systemRed,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (isLockedForViewer)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: sidePad + 28,
                        vertical: 44,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: CupertinoColors.separator
                                    .resolveFrom(context),
                                width: 1.4,
                              ),
                            ),
                            child: Icon(
                              CupertinoIcons.lock_fill,
                              size: 30,
                              color: secondary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            s.isTr
                                ? 'Bu Hesap Gizli'
                                : 'This Account is Private',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            s.isTr
                                ? 'Gönderilerini, takipçilerini ve canlı yayınlarını görmek için bu hesabı takip edin.'
                                : 'Follow this account to see their posts, followers, and live streams.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13.5, color: secondary),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (_loading && _posts.isEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: sidePad + 2),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 3,
                        mainAxisSpacing: 3,
                        childAspectRatio: 1.0,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (_, __) => const HigSkeletonBox(
                          width: double.infinity,
                          height: double.infinity,
                          borderRadius: 4,
                        ),
                        childCount: 9,
                      ),
                    ),
                  )
                else if (_posts.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: sidePad + 24,
                        vertical: 40,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            CupertinoIcons.square_grid_3x2,
                            size: 46,
                            color: CupertinoColors.tertiaryLabel
                                .resolveFrom(context),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            s.isTr ? 'Henüz gönderi yok' : 'No posts yet',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      sidePad + 2,
                      0,
                      sidePad + 2,
                      28,
                    ),
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 3,
                        mainAxisSpacing: 3,
                        childAspectRatio: 1.0,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (ctx, index) {
                          final post = _posts[index];
                          return _ProfilePostGridTile(
                            key: ValueKey('grid-${post.id}'),
                            post: post,
                            feedService: widget.feedService,
                            onTap: () => _openPostDetail(post),
                          );
                        },
                        childCount: _posts.length,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ProfilePostGridTile extends StatelessWidget {
  final FeedPost post;
  final FeedService feedService;
  final VoidCallback onTap;

  const _ProfilePostGridTile({
    super.key,
    required this.post,
    required this.feedService,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final bg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);

    Widget content;
    if (post.hasImage) {
      content = EncryptedFeedMediaTile(
        post: post,
        item: post.mediaItems.first,
        feedService: feedService,
        height: double.infinity,
        borderRadius: 0,
      );
    } else if (post.isVideo && post.thumbnailItem != null) {
      content = EncryptedFeedMediaTile(
        post: post,
        item: post.thumbnailItem!,
        feedService: feedService,
        height: double.infinity,
        borderRadius: 0,
      );
    } else if (post.isVideo) {
      content = Container(
        color: const Color(0xFF1C1C1E),
        child: const Center(
          child: Icon(
            CupertinoIcons.play_circle_fill,
            size: 32,
            color: CupertinoColors.white,
          ),
        ),
      );
    } else {
      content = Container(
        padding: const EdgeInsets.all(8),
        color: bg,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (post.isQuotePost)
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Icon(
                    CupertinoIcons.arrow_2_squarepath,
                    size: 14,
                    color: CupertinoColors.systemBlue,
                  ),
                ),
              if (post.body.trim().isNotEmpty)
                LinkifiedText(
                  text: post.body.trim(),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  highlightMentions: true,
                  highlightHashtags: true,
                  style: const TextStyle(fontSize: 11.5, height: 1.25),
                )
              else if (post.hasMusic)
                const Icon(
                  CupertinoIcons.music_note_2,
                  size: 26,
                  color: CupertinoColors.systemPink,
                ),
            ],
          ),
        ),
      );
    }

    return HigHoverBuilder(
      onTap: onTap,
      builder: (context, hovered, pressed) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(
            fit: StackFit.expand,
            children: [
              content,
              if (post.hasImage && post.mediaItems.length > 1)
                const Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(
                    CupertinoIcons.square_on_square,
                    size: 16,
                    color: CupertinoColors.white,
                  ),
                ),
              if (post.isVideo)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x9E000000),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(
                      CupertinoIcons.videocam_fill,
                      size: 12,
                      color: CupertinoColors.white,
                    ),
                  ),
                ),
              if (post.hasMusic)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Color(0xA6000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      CupertinoIcons.music_note_2,
                      size: 11,
                      color: CupertinoColors.systemPink,
                    ),
                  ),
                ),
              if (post.isUnderReview)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: CupertinoColors.systemOrange,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      s.isTr ? 'İncelemede' : 'Review',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ),
                ),
              if (hovered || pressed)
                Container(
                  color: const Color(0x7A000000),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.heart_fill,
                          size: 15,
                          color: CupertinoColors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${post.likeCount}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Icon(
                          CupertinoIcons.chat_bubble_fill,
                          size: 14,
                          color: CupertinoColors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${post.commentCount}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class ProfilePostDetailScreen extends StatefulWidget {
  final FeedPost initialPost;
  final AuthService authService;
  final FeedService feedService;
  final FeedAudioController feedAudioController;
  final ChatService? chatService;
  final CallService? callService;
  final ValueChanged<FeedPost>? onQuotePost;
  final ValueChanged<String>? onHashtagSelected;
  final ValueChanged<FeedPost>? onPostChanged;
  final ValueChanged<String>? onPostRemoved;

  const ProfilePostDetailScreen({
    super.key,
    required this.initialPost,
    required this.authService,
    required this.feedService,
    required this.feedAudioController,
    this.chatService,
    this.callService,
    this.onQuotePost,
    this.onHashtagSelected,
    this.onPostChanged,
    this.onPostRemoved,
  });

  @override
  State<ProfilePostDetailScreen> createState() =>
      _ProfilePostDetailScreenState();
}

class _ProfilePostDetailScreenState extends State<ProfilePostDetailScreen> {
  late FeedPost _post;

  @override
  void initState() {
    super.initState();
    _post = widget.initialPost;
    widget.feedService.addListener(_syncFromFeed);
    widget.feedAudioController.addListener(_onAudioChanged);
  }

  @override
  void dispose() {
    widget.feedService.removeListener(_syncFromFeed);
    widget.feedAudioController.removeListener(_onAudioChanged);
    super.dispose();
  }

  void _syncFromFeed() {
    if (!mounted) return;
    for (final p in widget.feedService.posts) {
      if (p.id == _post.id) {
        setState(() => _post = p);
        widget.onPostChanged?.call(p);
        return;
      }
    }
    setState(() {});
  }

  void _onAudioChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleFollow() async {
    try {
      await widget.feedService.toggleFollow(_post.authorId);
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _toggleLike() async {
    final prev = _post;
    final nextLiked = !prev.likedByMe;
    final nextCount = nextLiked
        ? prev.likeCount + 1
        : (prev.likeCount > 0 ? prev.likeCount - 1 : 0);
    final optimistic = prev.copyWith(likedByMe: nextLiked, likeCount: nextCount);
    setState(() => _post = optimistic);
    widget.onPostChanged?.call(optimistic);
    try {
      await widget.feedService.toggleLike(prev);
    } catch (e) {
      if (mounted) {
        setState(() => _post = prev);
        widget.onPostChanged?.call(prev);
        showFriendlyErrorDialog(context, e);
      }
    }
  }

  Future<void> _openComments() async {
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => FeedCommentsModal(
        post: _post,
        authService: widget.authService,
        feedService: widget.feedService,
        onAuthorTap: (u) => _openProfile(u),
        onMentionTap: (u) => unawaited(_openProfileByUsername(u)),
        onHashtagTap: _onHashtagTap,
      ),
    );
  }

  void _openProfile(UserProfile user) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => UserProfileScreen(
          initialProfile: user,
          authService: widget.authService,
          feedService: widget.feedService,
          feedAudioController: widget.feedAudioController,
          chatService: widget.chatService,
          callService: widget.callService,
          onQuotePost: widget.onQuotePost,
          onHashtagSelected: widget.onHashtagSelected,
        ),
      ),
    );
  }

  Future<void> _openProfileByUsername(String username) async {
    try {
      final user = await widget.feedService.findProfileByUsername(username);
      if (!mounted || user == null) return;
      _openProfile(user);
    } catch (_) {}
  }

  void _onHashtagTap(String tag) {
    if (widget.onHashtagSelected != null) {
      widget.onHashtagSelected!(tag);
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    unawaited(widget.feedService.refreshFeed(hashtag: tag));
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _confirmDelete() {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.isTr ? 'Gönderiyi Sil' : 'Delete Post'),
        content: Text(
          s.isTr
              ? 'Bu gönderi kalıcı olarak silinecek.'
              : 'This post will be permanently deleted.',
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
                await widget.feedService.deletePost(_post.id);
                widget.onPostRemoved?.call(_post.id);
                if (mounted) Navigator.of(context).pop();
              } catch (e) {
                if (mounted) showFriendlyErrorDialog(context, e);
              }
            },
            child: Text(s.delete),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final me = widget.authService.currentProfile;
    final isOwn = _post.authorId == me?.id;
    final canDelete = isOwn || me?.isModerator == true;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.isTr ? 'Gönderi' : 'Post'),
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (_, constraints) {
            final sidePad =
                ((constraints.maxWidth - 620) / 2).clamp(0.0, double.infinity);
            return ListView(
              padding: EdgeInsets.fromLTRB(
                sidePad + 16,
                14,
                sidePad + 16,
                28,
              ),
              children: [
                FeedPostCard(
                  post: _post,
                  feedService: widget.feedService,
                  audioController: widget.feedAudioController,
                  isOwn: isOwn,
                  canDelete: canDelete,
                  isFollowingAuthor:
                      widget.feedService.isFollowing(_post.authorId),
                  isReported: widget.feedService.hasReportedPost(_post.id),
                  relativeTime:
                      formatFeedRelativeTime(_post.createdAt, isTr: s.isTr),
                  onAuthorTap: _post.author != null
                      ? () => _openProfile(_post.author!)
                      : null,
                  onToggleFollow:
                      isOwn ? null : () => unawaited(_toggleFollow()),
                  onToggleLike: () => unawaited(_toggleLike()),
                  onOpenComments: () => unawaited(_openComments()),
                  onQuotePost: widget.onQuotePost != null
                      ? () {
                          final q = widget.onQuotePost!;
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                          q(_post);
                        }
                      : null,
                  onOpenQuotedPost: _post.quotedPost != null
                      ? () {
                          Navigator.of(context).push(
                            CupertinoPageRoute<void>(
                              builder: (_) => ProfilePostDetailScreen(
                                initialPost: _post.quotedPost!,
                                authService: widget.authService,
                                feedService: widget.feedService,
                                feedAudioController: widget.feedAudioController,
                                chatService: widget.chatService,
                                callService: widget.callService,
                                onQuotePost: widget.onQuotePost,
                                onHashtagSelected: widget.onHashtagSelected,
                              ),
                            ),
                          );
                        }
                      : null,
                  onQuotedAuthorTap: _openProfile,
                  onReportPost: isOwn
                      ? null
                      : () => unawaited(
                            showReportFeedPostSheet(
                              context,
                              post: _post,
                              feedService: widget.feedService,
                            ),
                          ),
                  onDelete: canDelete ? _confirmDelete : null,
                  onMentionTap: (u) => unawaited(_openProfileByUsername(u)),
                  onHashtagTap: _onHashtagTap,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
