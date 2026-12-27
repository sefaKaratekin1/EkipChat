import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import 'feed_video_player.dart';
import 'friendly_error_view.dart';
import 'hig_avatar.dart';
import 'hig_hover.dart';
import 'hig_skeleton.dart';
import 'linkified_text.dart';
import 'member_tag_badge.dart';
import 'poll_widgets.dart';

String formatFeedRelativeTime(DateTime dt, {bool isTr = true}) {
  final local = dt.toLocal();
  final diff = DateTime.now().difference(local);
  if (diff.inSeconds < 45) return isTr ? 'az önce' : 'just now';
  if (diff.inMinutes < 60) {
    return isTr ? '${diff.inMinutes} dk' : '${diff.inMinutes}m';
  }
  if (diff.inHours < 24) {
    return isTr ? '${diff.inHours} sa' : '${diff.inHours}h';
  }
  if (diff.inDays < 7) return isTr ? '${diff.inDays} g' : '${diff.inDays}d';
  return DateFormat('dd.MM.yyyy').format(local);
}

String formatFeedClipSeconds(int ms) {
  final secs = (ms / 1000).round().clamp(0, 59);
  return '0:${secs.toString().padLeft(2, '0')}';
}

class EncryptedFeedMediaTile extends StatefulWidget {
  final FeedPost post;
  final FeedMediaItem item;
  final FeedService feedService;
  final VoidCallback? onTap;
  final double? height;
  final double borderRadius;

  const EncryptedFeedMediaTile({
    super.key,
    required this.post,
    required this.item,
    required this.feedService,
    this.onTap,
    this.height = 340,
    this.borderRadius = 12,
  });

  @override
  State<EncryptedFeedMediaTile> createState() => _EncryptedFeedMediaTileState();
}

class _EncryptedFeedMediaTileState extends State<EncryptedFeedMediaTile> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant EncryptedFeedMediaTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id ||
        oldWidget.item.driveFileId != widget.item.driveFileId) {
      _load();
    }
  }

  Future<void> _load() async {
    final cached = widget.feedService.getCachedPostMedia(
      widget.post.id,
      widget.item.driveFileId,
    );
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
      final clear = await widget.feedService.loadPostMediaItem(
        widget.post,
        widget.item,
      );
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

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return HigSkeletonBox(
        width: double.infinity,
        height: widget.height ?? 320,
        borderRadius: widget.borderRadius,
      );
    }

    if (_failed || _bytes == null) {
      return Container(
        width: double.infinity,
        height: widget.height ?? 320,
        decoration: BoxDecoration(
          color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
          borderRadius: BorderRadius.circular(widget.borderRadius),
        ),
        child: Center(
          child: HigPointer(
            child: CupertinoButton(
              onPressed: _load,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.arrow_clockwise, size: 22),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.of(context).isTr
                        ? 'Fotoğraf yüklenemedi · Tekrar dene'
                        : 'Failed to load photo · Retry',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final img = Image.memory(
      _bytes!,
      width: double.infinity,
      height: widget.height,
      fit: BoxFit.cover,
    );

    if (widget.onTap == null) return img;

    return HigPointer(
      child: GestureDetector(
        onTap: widget.onTap,
        child: img,
      ),
    );
  }
}

class _FullScreenCarouselViewer extends StatefulWidget {
  final FeedPost post;
  final FeedService feedService;
  final int initialIndex;

  const _FullScreenCarouselViewer({
    required this.post,
    required this.feedService,
    required this.initialIndex,
  });

  @override
  State<_FullScreenCarouselViewer> createState() =>
      _FullScreenCarouselViewerState();
}

class _FullScreenCarouselViewerState extends State<_FullScreenCarouselViewer> {
  late final PageController _controller;
  late int _page;

  @override
  void initState() {
    super.initState();
    _page = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.post.mediaItems;
    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.black,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: CupertinoColors.black,
        middle: items.length > 1
            ? Text(
                '${_page + 1} / ${items.length}',
                style: const TextStyle(color: CupertinoColors.white),
              )
            : null,
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(
            CupertinoIcons.xmark,
            color: CupertinoColors.white,
          ),
        ),
      ),
      child: SafeArea(
        child: PageView.builder(
          controller: _controller,
          itemCount: items.length,
          onPageChanged: (idx) => setState(() => _page = idx),
          itemBuilder: (ctx, i) {
            final item = items[i];
            final cached = widget.feedService.getCachedPostMedia(
              widget.post.id,
              item.driveFileId,
            );
            return FutureBuilder<Uint8List>(
              future: cached != null
                  ? Future.value(cached)
                  : widget.feedService.loadPostMediaItem(widget.post, item),
              builder: (_, snap) {
                if (!snap.hasData) {
                  return const Center(
                    child: CupertinoActivityIndicator(
                      color: CupertinoColors.white,
                    ),
                  );
                }
                return Center(
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: Image.memory(snap.data!, fit: BoxFit.contain),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class FeedMediaCarousel extends StatefulWidget {
  final FeedPost post;
  final FeedService feedService;
  final FeedAudioController audioController;

  const FeedMediaCarousel({
    super.key,
    required this.post,
    required this.feedService,
    required this.audioController,
  });

  @override
  State<FeedMediaCarousel> createState() => _FeedMediaCarouselState();
}

class _FeedMediaCarouselState extends State<FeedMediaCarousel> {
  final PageController _pageController = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _jumpTo(int target) {
    if (target < 0 || target >= widget.post.mediaItems.length) return;
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _openGallery(int startIndex) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => _FullScreenCarouselViewer(
        post: widget.post,
        feedService: widget.feedService,
        initialIndex: startIndex,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.post.mediaItems;
    final hasMultiple = items.length > 1;
    final isDark = CupertinoTheme.of(context).brightness == Brightness.dark;
    final isPlaying = widget.audioController.isPostPlaying(widget.post.id);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 340,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _pageController,
                  itemCount: items.length,
                  onPageChanged: (idx) => setState(() => _page = idx),
                  itemBuilder: (_, idx) {
                    final item = items[idx];
                    return EncryptedFeedMediaTile(
                      key: ValueKey('${widget.post.id}:${item.driveFileId}'),
                      post: widget.post,
                      item: item,
                      feedService: widget.feedService,
                      onTap: () => _openGallery(idx),
                    );
                  },
                ),
                if (hasMultiple)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x9E000000),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_page + 1}/${items.length}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (hasMultiple && _page > 0)
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: HigPointer(
                        child: GestureDetector(
                          onTap: () => _jumpTo(_page - 1),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(
                              color: Color(0x78000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              CupertinoIcons.chevron_left,
                              color: CupertinoColors.white,
                              size: 17,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (hasMultiple && _page < items.length - 1)
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: HigPointer(
                        child: GestureDetector(
                          onTap: () => _jumpTo(_page + 1),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(
                              color: Color(0x78000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              CupertinoIcons.chevron_right,
                              color: CupertinoColors.white,
                              size: 17,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.post.hasMusic)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: HigPointer(
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          unawaited(
                            widget.audioController.toggleMuteForPost(
                              widget.post,
                            ),
                          );
                        },
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: const BoxDecoration(
                            color: Color(0xA6000000),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            isPlaying
                                ? CupertinoIcons.speaker_2_fill
                                : CupertinoIcons.speaker_slash_fill,
                            color: CupertinoColors.white,
                            size: 17,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (hasMultiple) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(items.length, (i) {
              final active = i == _page;
              final activeColor =
                  isDark ? CupertinoColors.white : CupertinoColors.systemBlue;
              final inactiveColor = isDark
                  ? const Color(0x4DFFFFFF)
                  : const Color(0x4D8E8E93);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: active ? 7.5 : 5.5,
                height: active ? 7.5 : 5.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? activeColor : inactiveColor,
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}

class QuotedPostPreviewBox extends StatelessWidget {
  final FeedPost? quotedPost;
  final FeedService feedService;
  final VoidCallback? onTap;
  final ValueChanged<UserProfile>? onAuthorTap;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onHashtagTap;
  final bool compact;

  const QuotedPostPreviewBox({
    super.key,
    required this.quotedPost,
    required this.feedService,
    this.onTap,
    this.onAuthorTap,
    this.onMentionTap,
    this.onHashtagTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final qp = quotedPost;
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);

    if (qp == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            Icon(
              CupertinoIcons.exclamationmark_bubble,
              size: 15,
              color: secondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.isTr
                    ? 'Yanıtlanan gönderi artık görüntülenemiyor.'
                    : 'Quoted post is no longer available.',
                style: TextStyle(fontSize: 12.5, color: secondary),
              ),
            ),
          ],
        ),
      );
    }

    final qAuthor = qp.author;
    final qName = qAuthor?.displayName ?? (s.isTr ? 'Kullanıcı' : 'User');
    final qUser = qAuthor?.username ?? '';
    final qTime = formatFeedRelativeTime(qp.createdAt, isTr: s.isTr);
    final previewThumb = qp.isVideo
        ? qp.thumbnailItem
        : (qp.hasImage ? qp.mediaItems.first : null);

    final inner = Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 10 : 11),
      decoration: BoxDecoration(
        color: CupertinoColors.tertiarySystemFill
            .resolveFrom(context)
            .withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: CupertinoColors.separator.resolveFrom(context),
          width: 0.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HigPointer(
                enabled: qAuthor != null && onAuthorTap != null,
                child: GestureDetector(
                  onTap: qAuthor != null && onAuthorTap != null
                      ? () => onAuthorTap!(qAuthor)
                      : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HigAvatar(
                        initials: qAuthor?.initials ?? '?',
                        colorHex: qAuthor?.avatarColor ?? '#007AFF',
                        avatarUrl: qAuthor?.avatarUrl,
                        size: 20,
                        liveUserId: qAuthor?.id,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          qName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  '@$qUser · $qTime',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: secondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (qp.body.trim().isNotEmpty)
                      LinkifiedText(
                        text: qp.body,
                        maxLines: compact ? 2 : 4,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, height: 1.32),
                        highlightMentions: true,
                        highlightHashtags: true,
                        mentionStyle: const TextStyle(
                          color: CupertinoColors.systemBlue,
                          fontWeight: FontWeight.w600,
                        ),
                        hashtagStyle: const TextStyle(
                          color: CupertinoColors.systemBlue,
                          fontWeight: FontWeight.w600,
                        ),
                        onMentionTap: onMentionTap,
                        onHashtagTap: onHashtagTap,
                      ),
                    if (qp.hasMusic || qp.isVideo || qp.hasImage) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (qp.hasImage)
                            _miniTagChip(
                              icon: CupertinoIcons.photo,
                              label: qp.mediaItems.length > 1
                                  ? '${qp.mediaItems.length} ${s.isTr ? 'fotoğraf' : 'photos'}'
                                  : (s.isTr ? 'Fotoğraf' : 'Photo'),
                              color: CupertinoColors.systemBlue,
                            ),
                          if (qp.isVideo)
                            _miniTagChip(
                              icon: CupertinoIcons.videocam_fill,
                              label: s.isTr ? 'Video' : 'Video',
                              color: CupertinoColors.systemIndigo,
                            ),
                          if (qp.hasMusic)
                            _miniTagChip(
                              icon: CupertinoIcons.music_note_2,
                              label: qp.music!.title,
                              color: CupertinoColors.systemPink,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (previewThumb != null && !compact) ...[
                const SizedBox(width: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: EncryptedFeedMediaTile(
                      post: qp,
                      item: previewThumb,
                      feedService: feedService,
                      height: 48,
                      borderRadius: 8,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );

    if (onTap == null) return inner;
    return HigPointer(
      child: GestureDetector(
        onTap: onTap,
        child: inner,
      ),
    );
  }

  Widget _miniTagChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FeedPostCard extends StatelessWidget {
  final FeedPost post;
  final FeedService feedService;
  final FeedAudioController audioController;
  final bool isOwn;
  final bool canDelete;
  final bool isFollowingAuthor;
  final bool isReported;
  final bool showReviewBadge;
  final bool showActions;
  final String relativeTime;
  final VoidCallback? onAuthorTap;
  final VoidCallback? onToggleFollow;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback? onQuotePost;
  final VoidCallback? onOpenQuotedPost;
  final ValueChanged<UserProfile>? onQuotedAuthorTap;
  final VoidCallback? onReportPost;
  final VoidCallback? onDelete;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onHashtagTap;

  const FeedPostCard({
    super.key,
    required this.post,
    required this.feedService,
    required this.audioController,
    required this.isOwn,
    required this.canDelete,
    required this.isFollowingAuthor,
    this.isReported = false,
    this.showReviewBadge = true,
    this.showActions = true,
    required this.relativeTime,
    this.onAuthorTap,
    this.onToggleFollow,
    required this.onToggleLike,
    required this.onOpenComments,
    this.onQuotePost,
    this.onOpenQuotedPost,
    this.onQuotedAuthorTap,
    this.onReportPost,
    this.onDelete,
    this.onMentionTap,
    this.onHashtagTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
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
    final music = post.music;
    final isPlaying = audioController.isPostPlaying(post.id);

    final authorHeader = Row(
      children: [
        HigAvatar(
          initials: author?.initials ?? '?',
          colorHex: author?.avatarColor ?? '#007AFF',
          avatarUrl: author?.avatarUrl,
          size: 40,
          liveUserId: author?.id ?? post.authorId,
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
                          post.visibility.localizedLabel(s.isTr),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: visColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (post.isSchoolOnly) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemOrange
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.building_2_fill,
                            size: 10,
                            color: CupertinoColors.systemOrange,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            SchoolsData.shortLabel(post.schoolCode),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemOrange,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );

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
          if (showReviewBadge && post.isUnderReview) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: CupertinoColors.systemOrange.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: CupertinoColors.systemOrange.withValues(alpha: 0.4),
                  width: 0.6,
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.shield_lefthalf_fill,
                    size: 15,
                    color: CupertinoColors.systemOrange,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.isTr
                          ? 'İnceleme Kutusunda (${post.reportCount} şikayet)'
                          : 'In Review Queue (${post.reportCount} reports)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.systemOrange,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              Expanded(
                child: onAuthorTap != null
                    ? HigPointer(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onAuthorTap,
                          child: authorHeader,
                        ),
                      )
                    : authorHeader,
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
                    isFollowingAuthor ? s.following : s.follow,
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
          if (music != null && post.hasImage) ...[
            const SizedBox(height: 8),
            HigHoverSurface(
              onTap: () {
                HapticFeedback.selectionClick();
                unawaited(audioController.toggleMuteForPost(post));
              },
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              borderRadius: BorderRadius.circular(10),
              baseColor: isPlaying
                  ? CupertinoColors.systemPink.withValues(alpha: 0.14)
                  : CupertinoColors.tertiarySystemFill.resolveFrom(context),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: music.artworkUrl.isNotEmpty
                        ? Image.network(
                            music.artworkUrl,
                            width: 22,
                            height: 22,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              CupertinoIcons.music_note_2,
                              size: 15,
                              color: CupertinoColors.systemPink,
                            ),
                          )
                        : const Icon(
                            CupertinoIcons.music_note_2,
                            size: 15,
                            color: CupertinoColors.systemPink,
                          ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '${music.artist} · ${music.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isPlaying
                            ? CupertinoColors.systemPink
                            : CupertinoColors.label.resolveFrom(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    isPlaying
                        ? CupertinoIcons.speaker_2_fill
                        : CupertinoIcons.speaker_slash_fill,
                    size: 14,
                    color: isPlaying
                        ? CupertinoColors.systemPink
                        : CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ],
              ),
            ),
          ],
          if (post.isVideo) ...[
            const SizedBox(height: 10),
            if (post.isLiveReplay) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemRed.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: CupertinoColors.systemRed.withValues(alpha: 0.4),
                    width: 0.6,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.dot_radiowaves_left_right,
                      size: 13,
                      color: CupertinoColors.systemRed,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      s.isTr ? 'YAYIN TEKRARI' : 'LIVE REPLAY',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: CupertinoColors.systemRed,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
            EncryptedFeedVideoCard(
              post: post,
              feedService: feedService,
              audioController: audioController,
            ),
          ] else if (post.hasImage) ...[
            const SizedBox(height: 10),
            FeedMediaCarousel(
              post: post,
              feedService: feedService,
              audioController: audioController,
            ),
          ] else if (music != null) ...[
            const SizedBox(height: 10),
            HigHoverSurface(
              onTap: () {
                HapticFeedback.selectionClick();
                unawaited(audioController.toggleMuteForPost(post));
              },
              padding: const EdgeInsets.all(10),
              borderRadius: BorderRadius.circular(12),
              baseColor: isPlaying
                  ? CupertinoColors.systemPink.withValues(alpha: 0.14)
                  : CupertinoColors.tertiarySystemFill.resolveFrom(context),
              border: Border.all(
                color: isPlaying
                    ? CupertinoColors.systemPink.withValues(alpha: 0.45)
                    : CupertinoColors.separator.resolveFrom(context),
                width: 0.6,
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 44,
                      height: 44,
                      color: CupertinoColors.systemPink.withValues(alpha: 0.16),
                      child: music.artworkUrl.isNotEmpty
                          ? Image.network(
                              music.artworkUrl,
                              width: 44,
                              height: 44,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(
                                CupertinoIcons.music_note_2,
                                color: CupertinoColors.systemPink,
                              ),
                            )
                          : const Icon(
                              CupertinoIcons.music_note_2,
                              color: CupertinoColors.systemPink,
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          music.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${music.artist} · ${formatFeedClipSeconds(music.startMs)}–${formatFeedClipSeconds(music.endMs)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isPlaying
                          ? CupertinoColors.systemPink
                          : CupertinoColors.systemGrey.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaying
                          ? CupertinoIcons.speaker_2_fill
                          : CupertinoIcons.speaker_slash_fill,
                      size: 17,
                      color: CupertinoColors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (post.body.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            LinkifiedText(
              text: post.body,
              style: const TextStyle(fontSize: 15.5, height: 1.38),
              highlightMentions: true,
              highlightHashtags: true,
              mentionStyle: const TextStyle(
                color: CupertinoColors.systemBlue,
                fontWeight: FontWeight.w600,
              ),
              hashtagStyle: const TextStyle(
                color: CupertinoColors.systemBlue,
                fontWeight: FontWeight.w600,
              ),
              onMentionTap: onMentionTap,
              onHashtagTap: onHashtagTap,
            ),
          ],
          if (post.hasPoll) ...[
            const SizedBox(height: 10),
            PollCardWidget(pollId: post.pollId!),
          ],
          if (post.isQuotePost) ...[
            const SizedBox(height: 10),
            QuotedPostPreviewBox(
              quotedPost: post.quotedPost,
              feedService: feedService,
              onTap: onOpenQuotedPost,
              onAuthorTap: onQuotedAuthorTap,
              onMentionTap: onMentionTap,
              onHashtagTap: onHashtagTap,
            ),
          ],
          if (showActions) ...[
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
                            : CupertinoColors.secondaryLabel
                                .resolveFrom(context),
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
                const SizedBox(width: 6),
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
                if (onQuotePost != null) ...[
                  const SizedBox(width: 6),
                  HigHoverSurface(
                    onTap: onQuotePost,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    borderRadius: BorderRadius.circular(12),
                    child: Icon(
                      CupertinoIcons.arrow_2_squarepath,
                      size: 17,
                      color:
                          CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ],
                const Spacer(),
                if (!isOwn && onReportPost != null)
                  HigHoverSurface(
                    onTap: onReportPost,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    borderRadius: BorderRadius.circular(12),
                    child: Icon(
                      isReported
                          ? CupertinoIcons.flag_fill
                          : CupertinoIcons.flag,
                      size: 16.5,
                      color: isReported
                          ? CupertinoColors.systemOrange
                          : CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> showReportFeedPostSheet(
  BuildContext context, {
  required FeedPost post,
  required FeedService feedService,
}) async {
  var selectedReason = FeedReportReason.inappropriate;
  final detailsCtrl = TextEditingController();
  var submitting = false;
  String? errMsg;

  await showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        final s = AppStrings.of(ctx);
        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            middle: Text(s.isTr ? 'Gönderiyi Şikayet Et' : 'Report Post'),
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: Text(s.cancel),
            ),
            trailing: HigPointer(
              enabled: !submitting,
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: submitting
                    ? null
                    : () async {
                        setModalState(() {
                          submitting = true;
                          errMsg = null;
                        });
                        try {
                          final result = await feedService.reportPost(
                            postId: post.id,
                            reason: selectedReason,
                            details: detailsCtrl.text,
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!context.mounted) return;
                          showCupertinoDialog<void>(
                            context: context,
                            builder: (dCtx) => CupertinoAlertDialog(
                              title: Text(
                                s.isTr
                                    ? 'Şikayetiniz Alındı'
                                    : 'Report Submitted',
                              ),
                              content: Text(
                                result.movedToReview
                                    ? (s.isTr
                                        ? 'Bu gönderi 3 veya daha fazla şikayet aldığı için otomatik olarak akıştan çıkarıldı ve moderatör inceleme kutusuna alındı.'
                                        : 'This post received 3 or more reports, was automatically removed from the feed, and moved to the moderator review queue.')
                                    : (s.isTr
                                        ? 'Teşekkürler. Şikayetiniz moderatör inceleme kutusuna iletildi (${result.reportCount}/3).'
                                        : 'Thank you. Your report was sent to the moderator review queue (${result.reportCount}/3).'),
                              ),
                              actions: [
                                CupertinoDialogAction(
                                  isDefaultAction: true,
                                  onPressed: () => Navigator.of(dCtx).pop(),
                                  child: Text(s.ok),
                                ),
                              ],
                            ),
                          );
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setModalState(() {
                            submitting = false;
                            errMsg = FriendlyError.from(
                              e,
                              isTr: s.isTr,
                            ).message;
                          });
                        }
                      },
                child: submitting
                    ? const CupertinoActivityIndicator()
                    : Text(
                        s.isTr ? 'Gönder' : 'Submit',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: CupertinoColors.systemRed,
                        ),
                      ),
              ),
            ),
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      s.isTr
                          ? 'Şikayet sebebini seçin. Şikayet edilen gönderiler inceleme kutusuna düşer; 3 veya daha fazla şikayet alan gönderiler otomatik olarak akıştan gizlenir.'
                          : 'Choose a reason. Reported posts go to the review queue; posts with 3 or more reports are automatically hidden from the feed.',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: CupertinoColors.secondaryLabel.resolveFrom(ctx),
                      ),
                    ),
                    const SizedBox(height: 14),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      children: FeedReportReason.values.map((r) {
                        final selected = selectedReason == r;
                        return HigListTile(
                          title: Text(r.localizedLabel(s.isTr)),
                          trailing: Icon(
                            selected
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.circle,
                            color: selected
                                ? CupertinoColors.systemBlue
                                : CupertinoColors.systemGrey3,
                            size: 22,
                          ),
                          onTap: submitting
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  setModalState(() => selectedReason = r);
                                },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      s.isTr ? 'EK AÇIKLAMA (OPSİYONEL)' : 'DETAILS (OPTIONAL)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.secondaryLabel.resolveFrom(ctx),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: CupertinoColors.secondarySystemGroupedBackground
                            .resolveFrom(ctx),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: CupertinoTextField.borderless(
                        controller: detailsCtrl,
                        placeholder: s.isTr
                            ? 'Kısa bir not ekleyebilirsiniz...'
                            : 'Add a short note if helpful...',
                        minLines: 3,
                        maxLines: 5,
                        maxLength: 500,
                      ),
                    ),
                    if (errMsg != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        errMsg!,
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
          ),
        );
      },
    ),
  );
  detailsCtrl.dispose();
}

class FeedCommentsModal extends StatefulWidget {
  final FeedPost post;
  final AuthService authService;
  final FeedService feedService;
  final ValueChanged<UserProfile>? onAuthorTap;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onHashtagTap;

  const FeedCommentsModal({
    super.key,
    required this.post,
    required this.authService,
    required this.feedService,
    this.onAuthorTap,
    this.onMentionTap,
    this.onHashtagTap,
  });

  @override
  State<FeedCommentsModal> createState() => _FeedCommentsModalState();
}

class _FeedCommentsModalState extends State<FeedCommentsModal> {
  final _commentCtrl = TextEditingController();
  final _commentFocus = FocusNode();
  List<FeedComment> _comments = [];
  final Set<String> _expandedParents = {};
  FeedComment? _replyingTo;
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
    _commentFocus.dispose();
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

  void _startReply(FeedComment comment) {
    setState(() => _replyingTo = comment);
    _commentFocus.requestFocus();
  }

  Future<void> _toggleCommentLike(FeedComment comment) async {
    final idx = _comments.indexWhere((c) => c.id == comment.id);
    if (idx == -1) return;

    final nextLiked = !comment.likedByMe;
    final nextCount = nextLiked
        ? comment.likeCount + 1
        : (comment.likeCount > 0 ? comment.likeCount - 1 : 0);

    setState(() {
      final updated = List<FeedComment>.from(_comments);
      updated[idx] =
          comment.copyWith(likedByMe: nextLiked, likeCount: nextCount);
      _comments = updated;
    });

    try {
      await widget.feedService.toggleCommentLike(comment);
    } catch (e) {
      if (mounted) {
        setState(() {
          final revertIdx = _comments.indexWhere((c) => c.id == comment.id);
          if (revertIdx != -1) {
            final reverted = List<FeedComment>.from(_comments);
            reverted[revertIdx] = comment;
            _comments = reverted;
          }
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _send() async {
    final text = _commentCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    final replyTarget = _replyingTo;
    final rootParentId = replyTarget == null
        ? null
        : (replyTarget.parentCommentId ?? replyTarget.id);

    var finalBody = text;
    if (replyTarget != null) {
      final targetUsername = replyTarget.author?.username.trim() ?? '';
      if (targetUsername.isNotEmpty &&
          !finalBody
              .toLowerCase()
              .startsWith('@${targetUsername.toLowerCase()}')) {
        finalBody = '@$targetUsername $finalBody';
      }
    }

    if (finalBody.length > 600) {
      setState(
        () => _error = AppStrings.of(context).isTr
            ? 'Yorum en fazla 600 karakter olabilir.'
            : 'Comment must be 600 characters or fewer.',
      );
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final created = await widget.feedService.addComment(
        postId: widget.post.id,
        body: finalBody,
        parentCommentId: rootParentId,
      );
      _commentCtrl.clear();
      if (mounted) {
        setState(() {
          _comments = [..._comments, created];
          _replyingTo = null;
          if (rootParentId != null) {
            _expandedParents.add(rootParentId);
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteComment(FeedComment c, int replyCount) async {
    try {
      await widget.feedService.deleteComment(
        postId: widget.post.id,
        commentId: c.id,
        decrementBy: 1 + replyCount,
      );
      if (mounted) {
        setState(() {
          _comments = _comments
              .where((x) => x.id != c.id && x.parentCommentId != c.id)
              .toList();
          if (_replyingTo?.id == c.id) {
            _replyingTo = null;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    }
  }

  Widget _buildRichCommentBody(BuildContext ctx, String body) {
    final baseColor = CupertinoColors.label.resolveFrom(ctx);
    return LinkifiedText(
      text: body,
      style: TextStyle(fontSize: 14, color: baseColor),
      highlightMentions: true,
      highlightHashtags: true,
      mentionStyle: const TextStyle(
        color: CupertinoColors.systemBlue,
        fontWeight: FontWeight.w600,
      ),
      hashtagStyle: const TextStyle(
        color: CupertinoColors.systemBlue,
        fontWeight: FontWeight.w600,
      ),
      onMentionTap: widget.onMentionTap,
      onHashtagTap: widget.onHashtagTap,
    );
  }

  Widget _buildCommentTile(
    BuildContext ctx,
    FeedComment c, {
    required UserProfile? me,
    required bool isReply,
    required int childReplyCount,
  }) {
    final s = AppStrings.of(ctx);
    final author = c.author;
    final canDel = c.authorId == me?.id || me?.isModerator == true;
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);

    return Container(
      margin: EdgeInsets.only(left: isReply ? 42 : 0, bottom: 8),
      padding: EdgeInsets.symmetric(
        horizontal: isReply ? 10 : 12,
        vertical: isReply ? 9 : 11,
      ),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemGroupedBackground.resolveFrom(ctx),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HigPointer(
            enabled: author != null && widget.onAuthorTap != null,
            child: GestureDetector(
              onTap: author != null && widget.onAuthorTap != null
                  ? () => widget.onAuthorTap!(author)
                  : null,
              child: HigAvatar(
                initials: author?.initials ?? '?',
                colorHex: author?.avatarColor ?? '#007AFF',
                avatarUrl: author?.avatarUrl,
                size: isReply ? 26 : 34,
                liveUserId: author?.id,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: HigPointer(
                        enabled: author != null && widget.onAuthorTap != null,
                        child: GestureDetector(
                          onTap: author != null && widget.onAuthorTap != null
                              ? () => widget.onAuthorTap!(author)
                              : null,
                          child: Text(
                            author?.displayName ??
                                (s.isTr ? 'Kullanıcı' : 'User'),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: isReply ? 12.5 : 13.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (author?.memberTag != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 5),
                        child: MemberTagBadge(
                          tag: author!.memberTag!,
                          fontSize: 9.5,
                        ),
                      ),
                    if (author?.isModerator == true)
                      const Padding(
                        padding: EdgeInsets.only(left: 5),
                        child: ModBadge(fontSize: 9),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                _buildRichCommentBody(ctx, c.body),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      formatFeedRelativeTime(c.createdAt, isTr: s.isTr),
                      style: TextStyle(fontSize: 11.5, color: secondary),
                    ),
                    const SizedBox(width: 14),
                    HigPointer(
                      child: GestureDetector(
                        onTap: () => _startReply(c),
                        child: Text(
                          s.reply,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: secondary,
                          ),
                        ),
                      ),
                    ),
                    if (canDel) ...[
                      const SizedBox(width: 12),
                      HigPointer(
                        child: GestureDetector(
                          onTap: () => _deleteComment(c, childReplyCount),
                          child: Icon(
                            CupertinoIcons.trash,
                            size: 14.5,
                            color: secondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          HigPointer(
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                unawaited(_toggleCommentLike(c));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      c.likedByMe
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      size: 16,
                      color: c.likedByMe ? CupertinoColors.systemRed : secondary,
                    ),
                    if (c.likeCount > 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${c.likeCount}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: c.likedByMe
                              ? CupertinoColors.systemRed
                              : secondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final me = widget.authService.currentProfile;
    final parentIds = _comments
        .where((c) => c.parentCommentId == null)
        .map((c) => c.id)
        .toSet();
    final roots = _comments
        .where(
          (c) =>
              c.parentCommentId == null ||
              !parentIds.contains(c.parentCommentId),
        )
        .toList();
    final repliesByParent = <String, List<FeedComment>>{};
    for (final c in _comments) {
      final pid = c.parentCommentId;
      if (pid != null && parentIds.contains(pid)) {
        repliesByParent.putIfAbsent(pid, () => []).add(c);
      }
    }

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
                      : roots.isEmpty
                          ? Center(
                              child: Text(
                                s.isTr
                                    ? 'Henüz yorum yok. İlk yorumu sen yaz!'
                                    : 'No comments yet. Be the first!',
                                style: TextStyle(
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(14),
                              itemCount: roots.length,
                              itemBuilder: (ctx, i) {
                                final root = roots[i];
                                final replies =
                                    repliesByParent[root.id] ?? const [];
                                final isExpanded =
                                    _expandedParents.contains(root.id);
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildCommentTile(
                                      ctx,
                                      root,
                                      me: me,
                                      isReply: false,
                                      childReplyCount: replies.length,
                                    ),
                                    if (replies.isNotEmpty) ...[
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          left: 48,
                                          bottom: 8,
                                        ),
                                        child: HigPointer(
                                          child: GestureDetector(
                                            onTap: () {
                                              setState(() {
                                                if (isExpanded) {
                                                  _expandedParents
                                                      .remove(root.id);
                                                } else {
                                                  _expandedParents.add(root.id);
                                                }
                                              });
                                            },
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  width: 22,
                                                  height: 1,
                                                  color: CupertinoColors
                                                      .separator
                                                      .resolveFrom(ctx),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  isExpanded
                                                      ? (s.isTr
                                                          ? 'Yanıtları gizle'
                                                          : 'Hide replies')
                                                      : (s.isTr
                                                          ? 'Yanıtları görüntüle (${replies.length})'
                                                          : 'View replies (${replies.length})'),
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: CupertinoColors
                                                        .secondaryLabel
                                                        .resolveFrom(ctx),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (isExpanded)
                                        for (final reply in replies)
                                          _buildCommentTile(
                                            ctx,
                                            reply,
                                            me: me,
                                            isReply: true,
                                            childReplyCount: 0,
                                          ),
                                    ],
                                  ],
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
                if (_replyingTo != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: CupertinoColors.secondarySystemGroupedBackground
                          .resolveFrom(context),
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
                          child: Text(
                            s.isTr
                                ? '@${_replyingTo!.author?.username ?? 'kullanici'} adlı kişiye yanıt veriyorsun'
                                : 'Replying to @${_replyingTo!.author?.username ?? 'user'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                        ),
                        HigPointer(
                          child: GestureDetector(
                            onTap: () => setState(() => _replyingTo = null),
                            child: Icon(
                              CupertinoIcons.xmark_circle_fill,
                              size: 18,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                        ),
                      ],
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
                          focusNode: _commentFocus,
                          placeholder: _replyingTo != null
                              ? (s.isTr ? 'Yanıt yaz...' : 'Write a reply...')
                              : (s.isTr
                                  ? 'Yorum yaz...'
                                  : 'Write a comment...'),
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
                              : Text(s.isTr ? 'Gönder' : 'Send'),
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
