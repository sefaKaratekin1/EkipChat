import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_service.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/member_tag_badge.dart';

class FeedScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService feedService;

  const FeedScreen({
    super.key,
    required this.authService,
    required this.feedService,
  });

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  @override
  void initState() {
    super.initState();
    widget.feedService.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.feedService.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  void _showError(String msg) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.errorTitle),
        content: Text(msg),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.ok),
          ),
        ],
      ),
    );
  }

  String _formatRelativeTime(DateTime dt) {
    final local = dt.toLocal();
    final diff = DateTime.now().difference(local);
    if (diff.inSeconds < 45) return 'az önce';
    if (diff.inMinutes < 60) return '${diff.inMinutes} dk';
    if (diff.inHours < 24) return '${diff.inHours} sa';
    if (diff.inDays < 7) return '${diff.inDays} g';
    return DateFormat('dd.MM.yyyy').format(local);
  }

  void _openCreatePostSheet() {
    final s = AppStrings.of(context);
    final bodyCtrl = TextEditingController();
    var visibility = PostVisibility.public;
    var posting = false;
    String? errMsg;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final count = bodyCtrl.text.trim().length;
          return CupertinoPageScaffold(
            navigationBar: CupertinoNavigationBar(
              middle: Text(s.newPost),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: posting ? null : () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              trailing: HigPointer(
                enabled: !posting && count > 0,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: (posting || count == 0)
                      ? null
                      : () async {
                          setModalState(() {
                            posting = true;
                            errMsg = null;
                          });
                          try {
                            await widget.feedService.createTextPost(
                              body: bodyCtrl.text,
                              visibility: visibility,
                            );
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop();
                          } catch (e) {
                            if (ctx.mounted) {
                              setModalState(() {
                                posting = false;
                                errMsg = e.toString();
                              });
                            }
                          }
                        },
                  child: posting
                      ? const CupertinoActivityIndicator()
                      : Text(
                          s.sharePost,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'KİM GÖREBİLİR?',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(ctx),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: PostVisibility.values.map((v) {
                          final selected = visibility == v;
                          final accent = switch (v) {
                            PostVisibility.closeFriends =>
                              CupertinoColors.systemGreen,
                            PostVisibility.followers =>
                              CupertinoColors.systemIndigo,
                            PostVisibility.public => CupertinoColors.systemBlue,
                          };
                          final icon = switch (v) {
                            PostVisibility.closeFriends =>
                              CupertinoIcons.star_fill,
                            PostVisibility.followers =>
                              CupertinoIcons.person_2_fill,
                            PostVisibility.public => CupertinoIcons.globe,
                          };
                          final baseBg = CupertinoColors
                              .secondarySystemGroupedBackground
                              .resolveFrom(ctx);
                          return HigHoverSurface(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setModalState(() => visibility = v);
                            },
                            selected: selected,
                            selectedColor: accent,
                            baseColor: baseBg,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: selected
                                  ? accent
                                  : CupertinoColors.separator.resolveFrom(ctx),
                              width: 0.8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  icon,
                                  size: 14,
                                  color: selected ? CupertinoColors.white : accent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  v.label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: selected
                                        ? CupertinoColors.white
                                        : CupertinoColors.label.resolveFrom(ctx),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        switch (visibility) {
                          PostVisibility.public =>
                            'Engellemediğin tüm EkipChat kullanıcıları bu gönderiyi görebilir.',
                          PostVisibility.followers =>
                            'Seni takip edenler ve Yakın Arkadaş listen bu gönderiyi görebilir.',
                          PostVisibility.closeFriends =>
                            'Yalnızca Yakın Arkadaşlarım listene eklediğin kişiler görebilir.',
                        },
                        style: TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(ctx),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: CupertinoColors
                              .secondarySystemGroupedBackground
                              .resolveFrom(ctx),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: CupertinoTextField.borderless(
                          controller: bodyCtrl,
                          placeholder: 'Aklından ne geçiyor?',
                          minLines: 6,
                          maxLines: 14,
                          maxLength: 2000,
                          autofocus: true,
                          onChanged: (_) => setModalState(() {}),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          '$count / 2000',
                          style: TextStyle(
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: CupertinoColors.tertiaryLabel
                                .resolveFrom(ctx),
                          ),
                        ),
                      ),
                      if (errMsg != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          errMsg!,
                          style: const TextStyle(
                            color: CupertinoColors.systemRed,
                            fontSize: 13.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openPeopleAndCloseFriendsSheet() {
    Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        builder: (_) => _PeopleAndCloseFriendsScreen(
          authService: widget.authService,
          feedService: widget.feedService,
        ),
      ),
    );
  }

  void _openCommentsSheet(FeedPost post) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => _PostCommentsModal(
        post: post,
        authService: widget.authService,
        feedService: widget.feedService,
      ),
    );
  }

  void _confirmDeletePost(FeedPost post) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Gönderiyi Sil'),
        content: const Text(
          'Bu gönderi ve üzerindeki tüm beğeniler/yorumlar kalıcı olarak silinecek.',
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
                await widget.feedService.deletePost(post.id);
              } catch (e) {
                if (mounted) _showError(e.toString());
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
    final posts = widget.feedService.posts;
    final activeFilter = widget.feedService.activeFilter;

    return CupertinoPageScaffold(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: CustomScrollView(
            slivers: [
              CupertinoSliverNavigationBar(
                largeTitle: Text(s.tabFeed),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HigPointer(
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(34, 34),
                        onPressed: _openPeopleAndCloseFriendsSheet,
                        child: const Icon(
                          CupertinoIcons.star_circle_fill,
                          color: CupertinoColors.systemGreen,
                          size: 25,
                        ),
                      ),
                    ),
                    HigPointer(
                      child: CupertinoButton(
                        padding: const EdgeInsets.only(left: 4),
                        minimumSize: const Size(34, 34),
                        onPressed: _openCreatePostSheet,
                        child: const Icon(
                          CupertinoIcons.square_pencil,
                          size: 24,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              CupertinoSliverRefreshControl(
                onRefresh: () async {
                  await widget.feedService.refreshSocialGraph();
                  await widget.feedService.refreshFeed();
                },
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: CupertinoSlidingSegmentedControl<String>(
                          groupValue: activeFilter,
                          onValueChanged: (v) {
                            if (v == null || v == activeFilter) return;
                            HapticFeedback.selectionClick();
                            unawaited(widget.feedService.refreshFeed(filter: v));
                          },
                          children: const {
                            'all': Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: Text('Tümü', style: TextStyle(fontSize: 13)),
                            ),
                            'following': Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                'Takip Edilenler',
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                            'close_friends': Padding(
                              padding: EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                'Yakın Arkadaşlar',
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      HigHoverSurface(
                        onTap: _openCreatePostSheet,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        baseColor: CupertinoColors
                            .secondarySystemGroupedBackground
                            .resolveFrom(context),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: CupertinoColors.separator.resolveFrom(context),
                          width: 0.5,
                        ),
                        child: Row(
                          children: [
                            if (me != null)
                              HigAvatar(
                                initials: me.initials,
                                colorHex: me.avatarColor,
                                avatarUrl: me.avatarUrl,
                                size: 36,
                              ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Aklından ne geçiyor? Metin gönderisi paylaş...',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              CupertinoIcons.plus_circle_fill,
                              color: CupertinoColors.systemBlue,
                              size: 22,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.feedService.error != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Text(
                      widget.feedService.error!,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              if (widget.feedService.isLoading && posts.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (posts.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.sparkles,
                          size: 52,
                          color: CupertinoColors.tertiaryLabel
                              .resolveFrom(context),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Akış Henüz Boş',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          activeFilter == 'close_friends'
                              ? 'Yakın arkadaşlara özel henüz gönderi yok. Sağ üstteki yıldız simgesinden Yakın Arkadaşlarını düzenleyebilirsin.'
                              : 'İlk metin gönderisini paylaş veya sağ üstten arkadaşlarını takip et.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                        const SizedBox(height: 18),
                        HigPointer(
                          child: CupertinoButton.filled(
                            onPressed: _openCreatePostSheet,
                            child: Text(s.newPost),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final post = posts[index];
                        final isOwn = post.authorId == me?.id;
                        final canDelete = isOwn || (me?.isModerator == true);
                        final isFollowingAuthor =
                            widget.feedService.isFollowing(post.authorId);

                        return _FeedPostCard(
                          post: post,
                          isOwn: isOwn,
                          canDelete: canDelete,
                          isFollowingAuthor: isFollowingAuthor,
                          relativeTime: _formatRelativeTime(post.createdAt),
                          onToggleFollow: isOwn
                              ? null
                              : () async {
                                  try {
                                    await widget.feedService
                                        .toggleFollow(post.authorId);
                                  } catch (e) {
                                    if (mounted) _showError(e.toString());
                                  }
                                },
                          onToggleLike: () async {
                            try {
                              await widget.feedService.toggleLike(post);
                            } catch (e) {
                              if (mounted) _showError(e.toString());
                            }
                          },
                          onOpenComments: () => _openCommentsSheet(post),
                          onDelete: canDelete
                              ? () => _confirmDeletePost(post)
                              : null,
                        );
                      },
                      childCount: posts.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedPostCard extends StatelessWidget {
  final FeedPost post;
  final bool isOwn;
  final bool canDelete;
  final bool isFollowingAuthor;
  final String relativeTime;
  final VoidCallback? onToggleFollow;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback? onDelete;

  const _FeedPostCard({
    required this.post,
    required this.isOwn,
    required this.canDelete,
    required this.isFollowingAuthor,
    required this.relativeTime,
    this.onToggleFollow,
    required this.onToggleLike,
    required this.onOpenComments,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final author = post.author;
    final displayName = author?.displayName ?? 'EkipChat Kullanıcısı';
    final username = author?.username ?? '';
    final visColor = switch (post.visibility) {
      PostVisibility.closeFriends => CupertinoColors.systemGreen,
      PostVisibility.followers => CupertinoColors.systemIndigo,
      PostVisibility.public => CupertinoColors.secondaryLabel.resolveFrom(context),
    };
    final visIcon = switch (post.visibility) {
      PostVisibility.closeFriends => CupertinoIcons.star_fill,
      PostVisibility.followers => CupertinoIcons.person_2_fill,
      PostVisibility.public => CupertinoIcons.globe,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color:
            CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: CupertinoColors.separator.resolveFrom(context),
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HigAvatar(
                initials: author?.initials ?? '?',
                colorHex: author?.avatarColor ?? '#007AFF',
                avatarUrl: author?.avatarUrl,
                size: 40,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (author?.memberTag != null) ...[
                          const SizedBox(width: 5),
                          MemberTagBadge(tag: author!.memberTag!, fontSize: 10),
                        ],
                        if (author?.isModerator == true) ...[
                          const SizedBox(width: 5),
                          const ModBadge(fontSize: 9.5),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          '@$username · $relativeTime',
                          style: TextStyle(
                            fontSize: 12,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: visColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(visIcon, size: 10.5, color: visColor),
                              const SizedBox(width: 3),
                              Text(
                                post.visibility.label,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: visColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (onToggleFollow != null)
                HigHoverSurface(
                  onTap: onToggleFollow,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  borderRadius: BorderRadius.circular(14),
                  baseColor: isFollowingAuthor
                      ? CupertinoColors.tertiarySystemFill.resolveFrom(context)
                      : CupertinoColors.systemBlue.withValues(alpha: 0.14),
                  child: Text(
                    isFollowingAuthor ? 'Takiptesin' : 'Takip Et',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isFollowingAuthor
                          ? CupertinoColors.secondaryLabel.resolveFrom(context)
                          : CupertinoColors.systemBlue,
                    ),
                  ),
                ),
              if (canDelete && onDelete != null) ...[
                const SizedBox(width: 4),
                HigPointer(
                  child: CupertinoButton(
                    padding: const EdgeInsets.all(4),
                    minimumSize: const Size(28, 28),
                    onPressed: onDelete,
                    child: Icon(
                      CupertinoIcons.trash,
                      size: 17,
                      color:
                          CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Text(
            post.body,
            style: const TextStyle(fontSize: 15.5, height: 1.38),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              HigHoverSurface(
                onTap: onToggleLike,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      post.likedByMe
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      size: 18,
                      color: post.likedByMe
                          ? CupertinoColors.systemRed
                          : CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${post.likeCount}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: post.likedByMe
                            ? CupertinoColors.systemRed
                            : CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              HigHoverSurface(
                onTap: onOpenComments,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.chat_bubble,
                      size: 17,
                      color: CupertinoColors.secondaryLabel
                          .resolveFrom(context),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${post.commentCount}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: CupertinoColors.secondaryLabel
                            .resolveFrom(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PeopleAndCloseFriendsScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService feedService;

  const _PeopleAndCloseFriendsScreen({
    required this.authService,
    required this.feedService,
  });

  @override
  State<_PeopleAndCloseFriendsScreen> createState() =>
      _PeopleAndCloseFriendsScreenState();
}

class _PeopleAndCloseFriendsScreenState
    extends State<_PeopleAndCloseFriendsScreen> {
  final _searchCtrl = TextEditingController();
  int _tab = 0; // 0=Kişi Bul, 1=Yakın Arkadaşlarım, 2=Takipçilerim
  bool _loading = true;
  List<UserProfile> _people = [];

  @override
  void initState() {
    super.initState();
    widget.feedService.addListener(_onChanged);
    _loadCurrentTab();
  }

  @override
  void dispose() {
    widget.feedService.removeListener(_onChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadCurrentTab() async {
    setState(() => _loading = true);
    try {
      await widget.feedService.refreshSocialGraph();
      final List<UserProfile> res;
      if (_tab == 1) {
        res = await widget.feedService.loadProfilesByIds(
          widget.feedService.closeFriendIds.toList(),
        );
      } else if (_tab == 2) {
        res = await widget.feedService.loadProfilesByIds(
          widget.feedService.followerIds.toList(),
        );
      } else {
        res = await widget.feedService.searchPeople(_searchCtrl.text);
      }
      if (mounted) setState(() => _people = res);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Kişiler ve Yakın Arkadaşlar'),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<int>(
                      groupValue: _tab,
                      onValueChanged: (v) {
                        if (v == null || v == _tab) return;
                        setState(() => _tab = v);
                        _loadCurrentTab();
                      },
                      children: {
                        0: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('Kişi Bul', style: TextStyle(fontSize: 13)),
                        ),
                        1: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'Yakın (${widget.feedService.closeFriendIds.length})',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        2: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'Takipçi (${widget.feedService.followerIds.length})',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      },
                    ),
                  ),
                ),
                if (_tab == 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: CupertinoSearchTextField(
                      controller: _searchCtrl,
                      placeholder: 'Kullanıcı adı veya #001 ile ara...',
                      onChanged: (_) => _loadCurrentTab(),
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(child: CupertinoActivityIndicator())
                      : _people.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  _tab == 1
                                      ? 'Yakın Arkadaşlarım listen henüz boş. Yıldız butonuna basarak kişi ekleyebilirsin.'
                                      : (_tab == 2
                                          ? 'Henüz seni takip eden kimse yok.'
                                          : s.noUsersFound),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: CupertinoColors.secondaryLabel
                                        .resolveFrom(context),
                                  ),
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: _people.length,
                              itemBuilder: (ctx, i) {
                                final u = _people[i];
                                final following =
                                    widget.feedService.isFollowing(u.id);
                                final isCf =
                                    widget.feedService.isCloseFriend(u.id);

                                return HigListTile(
                                  leading: HigAvatar(
                                    initials: u.initials,
                                    colorHex: u.avatarColor,
                                    avatarUrl: u.avatarUrl,
                                    size: 42,
                                  ),
                                  title: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          u.displayName,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (u.memberTag != null) ...[
                                        const SizedBox(width: 6),
                                        MemberTagBadge(
                                          tag: u.memberTag!,
                                          fontSize: 10,
                                        ),
                                      ],
                                      if (u.isModerator) ...[
                                        const SizedBox(width: 6),
                                        const ModBadge(fontSize: 10),
                                      ],
                                    ],
                                  ),
                                  subtitle: Text('@${u.username}'),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HigHoverSurface(
                                        onTap: () => widget.feedService
                                            .toggleCloseFriend(u.id),
                                        padding: const EdgeInsets.all(6),
                                        shape: BoxShape.circle,
                                        selected: isCf,
                                        selectedColor: CupertinoColors
                                            .systemGreen
                                            .withValues(alpha: 0.16),
                                        child: Icon(
                                          isCf
                                              ? CupertinoIcons.star_fill
                                              : CupertinoIcons.star,
                                          size: 20,
                                          color: isCf
                                              ? CupertinoColors.systemGreen
                                              : CupertinoColors.systemGrey,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      HigHoverSurface(
                                        onTap: () => widget.feedService
                                            .toggleFollow(u.id),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        borderRadius: BorderRadius.circular(14),
                                        baseColor: following
                                            ? CupertinoColors.tertiarySystemFill
                                                .resolveFrom(ctx)
                                            : CupertinoColors.systemBlue,
                                        child: Text(
                                          following ? s.following : s.follow,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: following
                                                ? CupertinoColors.label
                                                    .resolveFrom(ctx)
                                                : CupertinoColors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PostCommentsModal extends StatefulWidget {
  final FeedPost post;
  final AuthService authService;
  final FeedService feedService;

  const _PostCommentsModal({
    required this.post,
    required this.authService,
    required this.feedService,
  });

  @override
  State<_PostCommentsModal> createState() => _PostCommentsModalState();
}

class _PostCommentsModalState extends State<_PostCommentsModal> {
  final _commentCtrl = TextEditingController();
  List<FeedComment> _comments = [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.feedService.loadComments(widget.post.id);
      if (mounted) setState(() => _comments = list);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final created = await widget.feedService.addComment(
        postId: widget.post.id,
        body: text,
      );
      _commentCtrl.clear();
      if (mounted) {
        setState(() => _comments = [..._comments, created]);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final me = widget.authService.currentProfile;
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.comments),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.close),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Expanded(
                  child: _loading
                      ? const Center(child: CupertinoActivityIndicator())
                      : _comments.isEmpty
                          ? Center(
                              child: Text(
                                'Henüz yorum yok. İlk yorumu sen yaz!',
                                style: TextStyle(
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(14),
                              itemCount: _comments.length,
                              itemBuilder: (ctx, i) {
                                final c = _comments[i];
                                final author = c.author;
                                final canDel = c.authorId == me?.id ||
                                    widget.post.authorId == me?.id ||
                                    me?.isModerator == true;
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: CupertinoColors
                                        .secondarySystemGroupedBackground
                                        .resolveFrom(ctx),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      HigAvatar(
                                        initials: author?.initials ?? '?',
                                        colorHex:
                                            author?.avatarColor ?? '#007AFF',
                                        avatarUrl: author?.avatarUrl,
                                        size: 34,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    author?.displayName ??
                                                        'Kullanıcı',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 13.5,
                                                    ),
                                                  ),
                                                ),
                                                if (author?.memberTag != null)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            left: 5),
                                                    child: MemberTagBadge(
                                                      tag: author!.memberTag!,
                                                      fontSize: 9.5,
                                                    ),
                                                  ),
                                                if (author?.isModerator ==
                                                    true)
                                                  const Padding(
                                                    padding: EdgeInsets.only(
                                                        left: 5),
                                                    child:
                                                        ModBadge(fontSize: 9),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              c.body,
                                              style: const TextStyle(
                                                fontSize: 14,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (canDel)
                                        HigPointer(
                                          child: CupertinoButton(
                                            padding: EdgeInsets.zero,
                                            minimumSize: const Size(26, 26),
                                            onPressed: () async {
                                              try {
                                                await widget.feedService
                                                    .deleteComment(
                                                  postId: widget.post.id,
                                                  commentId: c.id,
                                                );
                                                if (mounted) {
                                                  setState(() {
                                                    _comments = _comments
                                                        .where((x) =>
                                                            x.id != c.id)
                                                        .toList();
                                                  });
                                                }
                                              } catch (e) {
                                                if (mounted) {
                                                  setState(() =>
                                                      _error = e.toString());
                                                }
                                              }
                                            },
                                            child: Icon(
                                              CupertinoIcons.trash,
                                              size: 16,
                                              color: CupertinoColors
                                                  .secondaryLabel
                                                  .resolveFrom(ctx),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: CupertinoColors.separator.resolveFrom(context),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: CupertinoTextField(
                          controller: _commentCtrl,
                          placeholder: 'Yorum yaz...',
                          minLines: 1,
                          maxLines: 4,
                        ),
                      ),
                      const SizedBox(width: 8),
                      HigPointer(
                        enabled: !_sending,
                        child: CupertinoButton.filled(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          onPressed: _sending ? null : _send,
                          child: _sending
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white,
                                )
                              : const Text('Gönder'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
