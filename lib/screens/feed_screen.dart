import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_service.dart';
import '../services/image_metadata_stripper.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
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
  final ImagePicker _imagePicker = ImagePicker();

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
    var pickingPhoto = false;
    Uint8List? photoBytes;
    String? errMsg;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final count = bodyCtrl.text.trim().length;
          final canShare = !posting && !pickingPhoto && (count > 0 || photoBytes != null);

          Future<void> pickPhoto(ImageSource source) async {
            if (posting || pickingPhoto) return;
            setModalState(() {
              pickingPhoto = true;
              errMsg = null;
            });
            try {
              final picked = await _imagePicker.pickImage(
                source: source,
                maxWidth: 1600,
                maxHeight: 1600,
                imageQuality: 84,
              );
              if (picked == null) {
                if (ctx.mounted) setModalState(() => pickingPhoto = false);
                return;
              }
              final raw = await picked.readAsBytes();
              final clean = ImageMetadataStripper.strip(raw);
              if (!ctx.mounted) return;
              if (clean.length > FeedService.maxFeedPhotoBytes) {
                setModalState(() {
                  pickingPhoto = false;
                  errMsg = 'Fotoğraf 8 MB sınırını aşıyor.';
                });
                return;
              }
              setModalState(() {
                photoBytes = clean;
                pickingPhoto = false;
              });
            } catch (e) {
              if (ctx.mounted) {
                setModalState(() {
                  pickingPhoto = false;
                  errMsg = e.toString();
                });
              }
            }
          }

          return CupertinoPageScaffold(
            navigationBar: CupertinoNavigationBar(
              middle: Text(s.newPost),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: posting ? null : () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              trailing: HigPointer(
                enabled: canShare,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: !canShare
                      ? null
                      : () async {
                          setModalState(() {
                            posting = true;
                            errMsg = null;
                          });
                          try {
                            await widget.feedService.createPost(
                              body: bodyCtrl.text,
                              visibility: visibility,
                              imageBytes: photoBytes,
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
                          minLines: 4,
                          maxLines: 12,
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
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          HigHoverSurface(
                            onTap: () => pickPhoto(ImageSource.gallery),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            baseColor: CupertinoColors
                                .secondarySystemGroupedBackground
                                .resolveFrom(ctx),
                            border: Border.all(
                              color: CupertinoColors.separator.resolveFrom(ctx),
                              width: 0.6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (pickingPhoto)
                                  const CupertinoActivityIndicator(radius: 8)
                                else
                                  const Icon(
                                    CupertinoIcons.photo_fill,
                                    size: 16,
                                    color: CupertinoColors.systemBlue,
                                  ),
                                const SizedBox(width: 7),
                                Text(
                                  s.sendPhotoGallery,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!kIsWeb)
                            HigHoverSurface(
                              onTap: () => pickPhoto(ImageSource.camera),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              borderRadius: BorderRadius.circular(12),
                              baseColor: CupertinoColors
                                  .secondarySystemGroupedBackground
                                  .resolveFrom(ctx),
                              border: Border.all(
                                color:
                                    CupertinoColors.separator.resolveFrom(ctx),
                                width: 0.6,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    CupertinoIcons.camera_fill,
                                    size: 16,
                                    color: CupertinoColors.systemBlue,
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    s.takePhotoCamera,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      if (photoBytes != null) ...[
                        const SizedBox(height: 12),
                        Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.memory(
                                photoBytes!,
                                width: double.infinity,
                                height: 240,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: HigPointer(
                                child: GestureDetector(
                                  onTap: posting
                                      ? null
                                      : () => setModalState(
                                            () => photoBytes = null,
                                          ),
                                  child: Container(
                                    width: 30,
                                    height: 30,
                                    decoration: const BoxDecoration(
                                      color: Color(0xB3000000),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      CupertinoIcons.xmark,
                                      color: CupertinoColors.white,
                                      size: 16,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Row(
                          children: [
                            Icon(
                              CupertinoIcons.lock_shield_fill,
                              size: 13,
                              color: CupertinoColors.systemGreen,
                            ),
                            SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                'EXIF ve konum verileri temizlendi · Şifreli depolama',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: CupertinoColors.systemGreen,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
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
                largeTitle: const Text('EkipChat'),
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
                          CupertinoIcons.add,
                          size: 27,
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
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<String>(
                      groupValue: activeFilter,
                      onValueChanged: (v) {
                        if (v == null || v == activeFilter) return;
                        HapticFeedback.selectionClick();
                        unawaited(widget.feedService.refreshFeed(filter: v));
                      },
                      children: const {
                        'all': HigSegmentLabel('Tümü'),
                        'following': HigSegmentLabel('Takip Edilenler'),
                        'close_friends': HigSegmentLabel('Yakın Arkadaşlar'),
                      },
                    ),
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
                const SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 28),
                  sliver: HigFeedSkeletonSliver(),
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
                              : 'Sağ üstteki + butonundan ilk gönderini paylaşabilir veya yıldız simgesinden arkadaşlarını takip edebilirsin.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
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
                          feedService: widget.feedService,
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

class _EncryptedFeedPhoto extends StatefulWidget {
  final FeedPost post;
  final FeedService feedService;

  const _EncryptedFeedPhoto({
    required this.post,
    required this.feedService,
  });

  @override
  State<_EncryptedFeedPhoto> createState() => _EncryptedFeedPhotoState();
}

class _EncryptedFeedPhotoState extends State<_EncryptedFeedPhoto> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _EncryptedFeedPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      _load();
    }
  }

  Future<void> _load() async {
    final cached = widget.feedService.getCachedPostImage(widget.post.id);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _loading = false;
          _failed = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }

    try {
      final clear = await widget.feedService.loadPostImage(widget.post);
      if (mounted) {
        setState(() {
          _bytes = clear;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _openViewer() {
    final bytes = _bytes;
    if (bytes == null) return;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoPageScaffold(
        backgroundColor: CupertinoColors.black,
        navigationBar: CupertinoNavigationBar(
          backgroundColor: CupertinoColors.black,
          leading: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Icon(
              CupertinoIcons.xmark,
              color: CupertinoColors.white,
            ),
          ),
        ),
        child: SafeArea(
          child: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const HigSkeletonBox(
        width: double.infinity,
        height: 220,
        borderRadius: 12,
      );
    }

    if (_failed || _bytes == null) {
      return Container(
        width: double.infinity,
        height: 150,
        decoration: BoxDecoration(
          color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: HigPointer(
            child: CupertinoButton(
              onPressed: _load,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.arrow_clockwise, size: 22),
                  SizedBox(height: 4),
                  Text('Fotoğraf yüklenemedi · Tekrar dene', style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return HigPointer(
      child: GestureDetector(
        onTap: _openViewer,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380),
            child: Image.memory(
              _bytes!,
              width: double.infinity,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}

class _FeedPostCard extends StatelessWidget {
  final FeedPost post;
  final FeedService feedService;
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
    required this.feedService,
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
                        Flexible(
                          child: Text(
                            '@$username · $relativeTime',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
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
          if (post.hasImage) ...[
            const SizedBox(height: 10),
            _EncryptedFeedPhoto(post: post, feedService: feedService),
          ],
          if (post.body.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              post.body,
              style: const TextStyle(fontSize: 15.5, height: 1.38),
            ),
          ],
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
                        0: const HigSegmentLabel('Kişi Bul'),
                        1: HigSegmentLabel(
                          'Yakın (${widget.feedService.closeFriendIds.length})',
                        ),
                        2: HigSegmentLabel(
                          'Takipçi (${widget.feedService.followerIds.length})',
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
                      ? const HigPeopleSkeletonList()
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
                      ? const HigCommentsSkeletonList()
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
