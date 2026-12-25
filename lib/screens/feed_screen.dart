import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/image_metadata_stripper.dart';
import '../services/video_helper.dart';
import '../widgets/feed_music_picker.dart';
import '../widgets/feed_video_player.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/linkified_text.dart';
import '../widgets/member_tag_badge.dart';
import '../widgets/school_selector.dart';

String _formatFeedRelativeTime(DateTime dt, {bool isTr = true}) {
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

String _formatClipSeconds(int ms) {
  final secs = (ms / 1000).round().clamp(0, 59);
  return '0:${secs.toString().padLeft(2, '0')}';
}

class FeedScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService feedService;
  final FeedAudioController feedAudioController;

  const FeedScreen({
    super.key,
    required this.authService,
    required this.feedService,
    required this.feedAudioController,
  });

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final ImagePicker _imagePicker = ImagePicker();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _feedViewportKey = GlobalKey();
  final Map<String, GlobalKey> _musicPostKeys = {};
  Timer? _visibilityTimer;
  int _lastScrollCheckMs = 0;
  bool _wasEligibleToAutoPlay = false;
  bool _isAtTop = true;

  bool get _isAudioEligible {
    final a = widget.feedAudioController;
    return !a.isMuted && a.isFeedActive && !a.suspended;
  }

  @override
  void initState() {
    super.initState();
    _wasEligibleToAutoPlay = _isAudioEligible;
    _scrollController.addListener(_onFeedScroll);
    widget.feedService.addListener(_onUpdate);
    widget.feedAudioController.addListener(_onAudioUpdate);
  }

  @override
  void dispose() {
    _visibilityTimer?.cancel();
    _scrollController.removeListener(_onFeedScroll);
    _scrollController.dispose();
    widget.feedService.removeListener(_onUpdate);
    widget.feedAudioController.removeListener(_onAudioUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _evaluateMusicVisibility(allowStartNew: true);
      }
    });
  }

  void _onAudioUpdate() {
    if (!mounted) return;
    final eligible = _isAudioEligible;
    if (eligible &&
        !_wasEligibleToAutoPlay &&
        widget.feedAudioController.activePostId == null) {
      _scheduleVisibilityAudioCheck();
    }
    _wasEligibleToAutoPlay = eligible;
    setState(() {});
  }

  GlobalKey _musicKeyFor(String postId) =>
      _musicPostKeys.putIfAbsent(postId, () => GlobalKey());

  void _onFeedScroll() {
    if (!mounted) return;
    if (_scrollController.hasClients) {
      final atTop = _scrollController.offset <= 24.0;
      if (atTop != _isAtTop) {
        setState(() => _isAtTop = atTop);
      }
    }
    if (!_isAudioEligible) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastScrollCheckMs >= 50) {
      _lastScrollCheckMs = nowMs;
      _evaluateMusicVisibility(allowStartNew: false);
    }
    _scheduleVisibilityAudioCheck();
  }

  void _scheduleVisibilityAudioCheck() {
    _visibilityTimer?.cancel();
    _visibilityTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        _evaluateMusicVisibility(allowStartNew: true);
      }
    });
  }

  void _evaluateMusicVisibility({required bool allowStartNew}) {
    if (!mounted || !_isAudioEligible) return;
    final audio = widget.feedAudioController;

    final screenSize = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final vpObj = _feedViewportKey.currentContext?.findRenderObject();
    final vpBox =
        vpObj is RenderBox && vpObj.attached && vpObj.hasSize ? vpObj : null;
    final vpTop =
        (vpBox != null ? vpBox.localToGlobal(Offset.zero).dy : 0.0) +
            topInset +
            44.0;
    final vpBottom = vpBox != null
        ? vpBox.localToGlobal(Offset.zero).dy + vpBox.size.height
        : screenSize.height;

    final candidates = <({String id, double top, double height})>[];
    final postById = <String, FeedPost>{};
    var activePostStillVisible = false;
    var pinnedStillVisible = false;

    for (final post in widget.feedService.posts) {
      if (!post.hasMusic) continue;
      final ctx = _musicPostKeys[post.id]?.currentContext;
      if (ctx == null) continue;
      final renderObj = ctx.findRenderObject();
      if (renderObj is! RenderBox ||
          !renderObj.attached ||
          !renderObj.hasSize) {
        continue;
      }

      final top = renderObj.localToGlobal(Offset.zero).dy;
      final height = renderObj.size.height;
      candidates.add((id: post.id, top: top, height: height));
      postById[post.id] = post;

      if (FeedAudioController.isCardSufficientlyVisible(
        cardTop: top,
        cardHeight: height,
        viewportTop: vpTop,
        viewportBottom: vpBottom,
      )) {
        if (post.id == audio.activePostId) {
          activePostStillVisible = true;
        }
        if (post.id == audio.pinnedPostId) {
          pinnedStillVisible = true;
        }
      }
    }

    if (audio.pinnedPostId != null && !pinnedStillVisible) {
      audio.clearPin();
    }

    final scrollPixels =
        _scrollController.hasClients ? _scrollController.position.pixels : 0.0;
    final maxScrollExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    final bestId = FeedAudioController.pickBestVisiblePostId(
      candidates: candidates,
      viewportTop: vpTop,
      viewportBottom: vpBottom,
      scrollPixels: scrollPixels,
      maxScrollExtent: maxScrollExtent,
      pinnedPostId: audio.pinnedPostId,
    );
    final bestPost = bestId != null ? postById[bestId] : null;

    if ((audio.activePostId != null && !activePostStillVisible) ||
        (bestPost == null &&
            (audio.activePostId != null ||
                audio.isPlaying ||
                audio.isBuffering))) {
      unawaited(audio.pauseCurrent(clearPost: true));
    }

    if (allowStartNew && bestPost != null && bestPost.id != audio.activePostId) {
      unawaited(audio.playPost(bestPost));
    }
  }

  void _showError(Object error) {
    showFriendlyErrorDialog(context, error);
  }

  Future<void> _runWithSuspendedFeedAudio(Future<void> Function() action) async {
    unawaited(widget.feedAudioController.setSuspended(true));
    try {
      await action();
    } finally {
      if (mounted) {
        unawaited(widget.feedAudioController.setSuspended(false));
        _scheduleVisibilityAudioCheck();
      }
    }
  }

  void _openCreatePostSheet() {
    final s = AppStrings.of(context);
    final bodyCtrl = TextEditingController();
    final mySchoolCode = widget.authService.currentProfile?.schoolCode;
    var visibility = PostVisibility.public;
    var schoolScope = widget.feedService.activeScope == 'school' &&
            mySchoolCode != null
        ? 'school'
        : 'all';
    var posting = false;
    var pickingPhoto = false;
    var processingVideo = false;
    final selectedPhotos = <Uint8List>[];
    PreparedFeedVideo? selectedVideo;
    PostMusic? selectedMusic;
    String? errMsg;

    unawaited(
      _runWithSuspendedFeedAudio(
        () => showCupertinoModalPopup<void>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setModalState) {
              final count = bodyCtrl.text.trim().length;
              final canShare = !posting &&
                  !pickingPhoto &&
                  !processingVideo &&
                  (count > 0 ||
                      selectedPhotos.isNotEmpty ||
                      selectedVideo != null);

              Future<void> pickVideo() async {
                if (posting || pickingPhoto || processingVideo) return;
                setModalState(() {
                  processingVideo = true;
                  errMsg = null;
                });
                try {
                  final picked = await _imagePicker.pickVideo(
                    source: ImageSource.gallery,
                    maxDuration: const Duration(seconds: 30),
                  );
                  if (picked == null) {
                    if (ctx.mounted) {
                      setModalState(() => processingVideo = false);
                    }
                    return;
                  }
                  final rawBytes = await picked.readAsBytes();
                  final prepared = await prepareFeedVideo(
                    rawBytes: rawBytes,
                    filePath: kIsWeb ? null : picked.path,
                    mimeType: 'video/mp4',
                  );
                  if (!ctx.mounted) return;
                  setModalState(() {
                    selectedPhotos.clear();
                    selectedVideo = prepared;
                    processingVideo = false;
                  });
                } catch (e) {
                  if (ctx.mounted) {
                    setModalState(() {
                      processingVideo = false;
                      errMsg = e.toString();
                    });
                  }
                }
              }

              Future<void> pickFromGallery() async {
                if (posting || pickingPhoto || processingVideo) return;
                if (selectedVideo != null) {
                  setModalState(
                    () => errMsg =
                        'Fotoğraf eklemek için önce seçili videoyu kaldırın.',
                  );
                  return;
                }
                final remaining =
                    FeedService.maxFeedPhotosPerPost - selectedPhotos.length;
                if (remaining <= 0) {
                  setModalState(
                    () => errMsg =
                        'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf ekleyebilirsiniz.',
                  );
                  return;
                }
                setModalState(() {
                  pickingPhoto = true;
                  errMsg = null;
                });
                try {
                  List<XFile> pickedFiles;
                  try {
                    pickedFiles = await _imagePicker.pickMultiImage(
                      maxWidth: 1600,
                      maxHeight: 1600,
                      imageQuality: 84,
                    );
                  } catch (_) {
                    final single = await _imagePicker.pickImage(
                      source: ImageSource.gallery,
                      maxWidth: 1600,
                      maxHeight: 1600,
                      imageQuality: 84,
                    );
                    pickedFiles = single != null ? [single] : const [];
                  }

                  if (pickedFiles.isEmpty) {
                    if (ctx.mounted) setModalState(() => pickingPhoto = false);
                    return;
                  }

                  var skippedOversize = 0;
                  final added = <Uint8List>[];
                  for (final file in pickedFiles) {
                    if (added.length >= remaining) break;
                    final raw = await file.readAsBytes();
                    final clean = ImageMetadataStripper.strip(raw);
                    if (clean.isEmpty ||
                        clean.length > FeedService.maxFeedPhotoBytes) {
                      skippedOversize++;
                      continue;
                    }
                    added.add(clean);
                  }

                  if (!ctx.mounted) return;
                  final limitNote = pickedFiles.length > remaining
                      ? 'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf eklenebilir (ilk $remaining seçildi).'
                      : null;
                  final sizeNote = skippedOversize > 0
                      ? '8 MB sınırını aşan $skippedOversize fotoğraf atlandı.'
                      : null;

                  setModalState(() {
                    selectedPhotos.addAll(added);
                    pickingPhoto = false;
                    errMsg = limitNote ?? sizeNote;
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

              Future<void> pickFromCamera() async {
                if (posting || pickingPhoto) return;
                if (selectedPhotos.length >= FeedService.maxFeedPhotosPerPost) {
                  setModalState(
                    () => errMsg =
                        'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf ekleyebilirsiniz.',
                  );
                  return;
                }
                setModalState(() {
                  pickingPhoto = true;
                  errMsg = null;
                });
                try {
                  final picked = await _imagePicker.pickImage(
                    source: ImageSource.camera,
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
                    selectedPhotos.add(clean);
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

              Future<void> pickMusic() async {
                if (posting || pickingPhoto) return;
                final picked = await showFeedMusicPicker(
                  ctx,
                  initialMusic: selectedMusic,
                );
                if (picked != null && ctx.mounted) {
                  setModalState(() => selectedMusic = picked);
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
                                  schoolScope: schoolScope,
                                  images: List<Uint8List>.from(selectedPhotos),
                                  video: selectedVideo,
                                  music: selectedMusic,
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
                            'KAPSAM',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(ctx),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: CupertinoSlidingSegmentedControl<String>(
                              groupValue: schoolScope,
                              onValueChanged: (v) {
                                if (v == null) return;
                                if (v == 'school' && mySchoolCode == null) {
                                  setModalState(
                                    () => errMsg = s.isTr
                                        ? 'Okulum kapsamında paylaşım için önce okul seçmelisiniz.'
                                        : 'Select your school first to post in My School.',
                                  );
                                  return;
                                }
                                HapticFeedback.selectionClick();
                                setModalState(() => schoolScope = v);
                              },
                              children: {
                                'all': HigSegmentLabel(
                                  s.isTr ? 'Tamamı' : 'All',
                                ),
                                'school': HigSegmentLabel(
                                  mySchoolCode != null
                                      ? '${s.isTr ? 'Okulum' : 'My School'} (${SchoolsData.shortLabel(mySchoolCode)})'
                                      : (s.isTr ? 'Okulum' : 'My School'),
                                ),
                              },
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            s.isTr ? 'KİM GÖREBİLİR?' : 'WHO CAN SEE THIS?',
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
                                PostVisibility.public =>
                                  CupertinoColors.systemBlue,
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
                                      : CupertinoColors.separator
                                          .resolveFrom(ctx),
                                  width: 0.8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      icon,
                                      size: 14,
                                      color: selected
                                          ? CupertinoColors.white
                                          : accent,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      v.localizedLabel(s.isTr),
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: selected
                                            ? CupertinoColors.white
                                            : CupertinoColors.label
                                                .resolveFrom(ctx),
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
                              PostVisibility.public => s.isTr
                                  ? 'Engellemediğin tüm EkipChat kullanıcıları bu gönderiyi görebilir.'
                                  : 'All EkipChat users you have not blocked can see this post.',
                              PostVisibility.followers => s.isTr
                                  ? 'Seni takip edenler ve Yakın Arkadaş listen bu gönderiyi görebilir.'
                                  : 'Your followers and Close Friends list can see this post.',
                              PostVisibility.closeFriends => s.isTr
                                  ? 'Yalnızca Yakın Arkadaşlarım listene eklediğin kişiler görebilir.'
                                  : 'Only people on your Close Friends list can see this post.',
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
                              placeholder: s.isTr
                                  ? 'Aklından ne geçiyor?'
                                  : 'What\'s on your mind?',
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
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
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
                                onTap: pickFromGallery,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                baseColor: CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(ctx),
                                border: Border.all(
                                  color: CupertinoColors.separator
                                      .resolveFrom(ctx),
                                  width: 0.6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (pickingPhoto)
                                      const CupertinoActivityIndicator(
                                        radius: 8,
                                      )
                                    else
                                      const Icon(
                                        CupertinoIcons
                                            .photo_fill_on_rectangle_fill,
                                        size: 16,
                                        color: CupertinoColors.systemBlue,
                                      ),
                                    const SizedBox(width: 7),
                                    Text(
                                      selectedPhotos.isEmpty
                                          ? (s.isTr
                                              ? 'Fotoğraf Seç (en fazla ${FeedService.maxFeedPhotosPerPost})'
                                              : 'Select Photos (max ${FeedService.maxFeedPhotosPerPost})')
                                          : (s.isTr
                                              ? 'Fotoğraf (${selectedPhotos.length}/${FeedService.maxFeedPhotosPerPost})'
                                              : 'Photos (${selectedPhotos.length}/${FeedService.maxFeedPhotosPerPost})'),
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
                                  onTap: pickFromCamera,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                  baseColor: CupertinoColors
                                      .secondarySystemGroupedBackground
                                      .resolveFrom(ctx),
                                  border: Border.all(
                                    color: CupertinoColors.separator
                                        .resolveFrom(ctx),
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
                              HigHoverSurface(
                                onTap: pickVideo,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                selected: selectedVideo != null,
                                selectedColor: CupertinoColors.systemIndigo
                                    .withValues(alpha: 0.14),
                                baseColor: CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(ctx),
                                border: Border.all(
                                  color: selectedVideo != null
                                      ? CupertinoColors.systemIndigo
                                      : CupertinoColors.separator
                                          .resolveFrom(ctx),
                                  width: 0.6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (processingVideo)
                                      const CupertinoActivityIndicator(
                                        radius: 8,
                                      )
                                    else
                                      const Icon(
                                        CupertinoIcons.videocam_fill,
                                        size: 16,
                                        color: CupertinoColors.systemIndigo,
                                      ),
                                    const SizedBox(width: 7),
                                    Text(
                                      processingVideo
                                          ? (s.isTr
                                              ? 'Sıkıştırılıyor...'
                                              : 'Compressing...')
                                          : (selectedVideo == null
                                              ? (s.isTr
                                                  ? 'Video Seç (max 30 sn)'
                                                  : 'Select Video (max 30s)')
                                              : (s.isTr
                                                  ? 'Videoyu Değiştir'
                                                  : 'Change Video')),
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              HigHoverSurface(
                                onTap: pickMusic,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                selected: selectedMusic != null,
                                selectedColor: CupertinoColors.systemPink
                                    .withValues(alpha: 0.14),
                                baseColor: CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(ctx),
                                border: Border.all(
                                  color: selectedMusic != null
                                      ? CupertinoColors.systemPink
                                      : CupertinoColors.separator
                                          .resolveFrom(ctx),
                                  width: 0.6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      CupertinoIcons.music_note_2,
                                      size: 16,
                                      color: CupertinoColors.systemPink,
                                    ),
                                    const SizedBox(width: 7),
                                    Text(
                                      selectedMusic == null
                                          ? (s.isTr ? 'Müzik Ekle' : 'Add Music')
                                          : (s.isTr
                                              ? 'Müziği Değiştir'
                                              : 'Change Music'),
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
                          if (selectedVideo != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(ctx),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: CupertinoColors.systemIndigo
                                      .withValues(alpha: 0.45),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: selectedVideo!.thumbnailBytes != null
                                        ? Image.memory(
                                            selectedVideo!.thumbnailBytes!,
                                            width: 64,
                                            height: 64,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(
                                            width: 64,
                                            height: 64,
                                            color: const Color(0xFF1C1C1E),
                                            child: const Icon(
                                              CupertinoIcons.videocam_fill,
                                              color: CupertinoColors.white,
                                            ),
                                          ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.isTr
                                              ? 'Şifreli Video (MP4 · .enc)'
                                              : 'Encrypted Video (MP4 · .enc)',
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${(selectedVideo!.durationMs / 1000).round()} sn · ${(selectedVideo!.videoBytes.length / (1024 * 1024)).toStringAsFixed(1)} MB',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: CupertinoColors
                                                .secondaryLabel
                                                .resolveFrom(ctx),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  CupertinoButton(
                                    padding: EdgeInsets.zero,
                                    onPressed: posting
                                        ? null
                                        : () => setModalState(
                                              () => selectedVideo = null,
                                            ),
                                    child: const Icon(
                                      CupertinoIcons.xmark_circle_fill,
                                      color: CupertinoColors.secondaryLabel,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (selectedPhotos.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 124,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: selectedPhotos.length +
                                    (selectedPhotos.length <
                                            FeedService.maxFeedPhotosPerPost
                                        ? 1
                                        : 0),
                                separatorBuilder: (_, __) =>
                                    const SizedBox(width: 10),
                                itemBuilder: (_, idx) {
                                  if (idx == selectedPhotos.length) {
                                    return HigHoverSurface(
                                      onTap: pickFromGallery,
                                      width: 96,
                                      height: 124,
                                      borderRadius: BorderRadius.circular(14),
                                      baseColor: CupertinoColors
                                          .secondarySystemGroupedBackground
                                          .resolveFrom(ctx),
                                      border: Border.all(
                                        color: CupertinoColors.separator
                                            .resolveFrom(ctx),
                                        width: 0.8,
                                      ),
                                      child: const Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            CupertinoIcons.plus_circle_fill,
                                            size: 26,
                                            color: CupertinoColors.systemBlue,
                                          ),
                                          SizedBox(height: 4),
                                          Text(
                                            'Ekle',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }

                                  return Stack(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(14),
                                        child: Image.memory(
                                          selectedPhotos[idx],
                                          width: 124,
                                          height: 124,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                      Positioned(
                                        top: 6,
                                        left: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xAA000000),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${idx + 1}/${selectedPhotos.length}',
                                            style: const TextStyle(
                                              color: CupertinoColors.white,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 6,
                                        right: 6,
                                        child: HigPointer(
                                          child: GestureDetector(
                                            onTap: posting
                                                ? null
                                                : () => setModalState(
                                                      () => selectedPhotos
                                                          .removeAt(idx),
                                                    ),
                                            child: Container(
                                              width: 24,
                                              height: 24,
                                              decoration: const BoxDecoration(
                                                color: Color(0xB3000000),
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                CupertinoIcons.xmark,
                                                color: CupertinoColors.white,
                                                size: 14,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const Icon(
                                  CupertinoIcons.lock_shield_fill,
                                  size: 13,
                                  color: CupertinoColors.systemGreen,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    s.isTr
                                        ? 'EXIF ve konum verileri temizlendi · Şifreli 1 TB Drive depolama'
                                        : 'EXIF & location metadata stripped · Encrypted Drive storage',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: CupertinoColors.systemGreen,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (selectedMusic != null) ...[
                            const SizedBox(height: 12),
                            HigHoverSurface(
                              onTap: pickMusic,
                              padding: const EdgeInsets.all(10),
                              borderRadius: BorderRadius.circular(14),
                              baseColor: CupertinoColors
                                  .secondarySystemGroupedBackground
                                  .resolveFrom(ctx),
                              border: Border.all(
                                color: CupertinoColors.systemPink
                                    .withValues(alpha: 0.45),
                                width: 0.8,
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      width: 42,
                                      height: 42,
                                      color: CupertinoColors.systemPink
                                          .withValues(alpha: 0.16),
                                      child: selectedMusic!.artworkUrl.isNotEmpty
                                          ? Image.network(
                                              selectedMusic!.artworkUrl,
                                              width: 42,
                                              height: 42,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) =>
                                                  const Icon(
                                                CupertinoIcons.music_note_2,
                                                color:
                                                    CupertinoColors.systemPink,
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          selectedMusic!.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          '${selectedMusic!.artist} · ${_formatClipSeconds(selectedMusic!.startMs)}–${_formatClipSeconds(selectedMusic!.endMs)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: CupertinoColors
                                                .secondaryLabel
                                                .resolveFrom(ctx),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  HigPointer(
                                    child: CupertinoButton(
                                      padding: const EdgeInsets.all(4),
                                      minimumSize: const Size(28, 28),
                                      onPressed: posting
                                          ? null
                                          : () => setModalState(
                                                () => selectedMusic = null,
                                              ),
                                      child: Icon(
                                        CupertinoIcons.xmark_circle_fill,
                                        size: 20,
                                        color: CupertinoColors.secondaryLabel
                                            .resolveFrom(ctx),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (count == 0 && selectedPhotos.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  s.isTr
                                      ? 'Müzikli paylaşım için kısa bir yazı veya fotoğraf da ekleyin.'
                                      : 'Add a short note or photo to share with music.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: CupertinoColors.secondaryLabel
                                        .resolveFrom(ctx),
                                  ),
                                ),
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
        ),
      ),
    );
  }

  void _openPeopleAndCloseFriendsSheet() {
    unawaited(
      _runWithSuspendedFeedAudio(
        () => Navigator.of(context, rootNavigator: true).push<void>(
          CupertinoPageRoute(
            builder: (_) => _PeopleAndCloseFriendsScreen(
              authService: widget.authService,
              feedService: widget.feedService,
            ),
          ),
        ),
      ),
    );
  }

  void _openCommentsSheet(FeedPost post) {
    unawaited(
      _runWithSuspendedFeedAudio(
        () => showCupertinoModalPopup<void>(
          context: context,
          builder: (_) => _PostCommentsModal(
            post: post,
            authService: widget.authService,
            feedService: widget.feedService,
          ),
        ),
      ),
    );
  }

  void _confirmDeletePost(FeedPost post) {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.isTr ? 'Gönderiyi Sil' : 'Delete Post'),
        content: Text(
          s.isTr
              ? 'Bu gönderi ve üzerindeki tüm beğeniler/yorumlar kalıcı olarak silinecek.'
              : 'This post and all its likes/comments will be permanently deleted.',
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

  Widget _buildActionButtons() {
    return Row(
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
              size: 26,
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
              size: 28,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildScopeSwitch(BuildContext context, String activeScope) {
    final s = AppStrings.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ScopeTabButton(
              label: s.isTr ? 'Okulum' : 'My School',
              selected: activeScope == 'school',
              onTap: () {
                if (activeScope == 'school') return;
                HapticFeedback.selectionClick();
                unawaited(widget.feedService.refreshFeed(scope: 'school'));
              },
            ),
          ),
          Expanded(
            child: _ScopeTabButton(
              label: s.isTr ? 'Tamamı' : 'All',
              selected: activeScope == 'all',
              onTap: () {
                if (activeScope == 'all') return;
                HapticFeedback.selectionClick();
                unawaited(widget.feedService.refreshFeed(scope: 'all'));
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModSchoolPicker(BuildContext context, String? effectiveSchool) {
    final s = AppStrings.of(context);
    return HigHoverSurface(
      onTap: () async {
        final picked = await showSchoolPickerSheet(
          context,
          selectedCode: effectiveSchool,
          title: s.isTr ? 'Okul Keşfeti (MOD)' : 'School Discovery (MOD)',
        );
        if (picked != null && mounted) {
          unawaited(
            widget.feedService.refreshFeed(
              scope: 'school',
              schoolCode: picked.code,
            ),
          );
        }
      },
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      borderRadius: BorderRadius.circular(12),
      baseColor: CupertinoColors.systemIndigo.withValues(alpha: 0.12),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.building_2_fill,
            size: 16,
            color: CupertinoColors.systemIndigo,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              effectiveSchool != null
                  ? '${SchoolsData.fullLabel(effectiveSchool)} ${s.isTr ? '(MOD görünümü)' : '(MOD view)'}'
                  : (s.isTr ? 'İncelemek için okul seç' : 'Select school to inspect'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: CupertinoColors.systemIndigo,
              ),
            ),
          ),
          const Icon(
            CupertinoIcons.chevron_down,
            size: 14,
            color: CupertinoColors.systemIndigo,
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopDiscoverPanel(
    BuildContext context, {
    required String activeScope,
    required String activeFilter,
    required bool isMod,
    required String? effectiveSchool,
  }) {
    final s = AppStrings.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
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
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              s.isTr ? 'Keşfet' : 'Discover',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
          _buildScopeSwitch(context, activeScope),
          if (activeScope == 'school' && isMod) ...[
            const SizedBox(height: 8),
            _buildModSchoolPicker(context, effectiveSchool),
          ],
          const SizedBox(height: 10),
          _DesktopFilterTile(
            icon: CupertinoIcons.sparkles,
            label: s.isTr ? 'Tümü' : 'All',
            selected: activeFilter == 'all',
            onTap: () {
              if (activeFilter == 'all') return;
              HapticFeedback.selectionClick();
              unawaited(widget.feedService.refreshFeed(filter: 'all'));
            },
          ),
          const SizedBox(height: 4),
          _DesktopFilterTile(
            icon: CupertinoIcons.person_2_fill,
            label: s.isTr ? 'Takip Edilenler' : 'Following',
            selected: activeFilter == 'following',
            onTap: () {
              if (activeFilter == 'following') return;
              HapticFeedback.selectionClick();
              unawaited(widget.feedService.refreshFeed(filter: 'following'));
            },
          ),
          const SizedBox(height: 4),
          _DesktopFilterTile(
            icon: CupertinoIcons.star_fill,
            label: s.isTr ? 'Yakın Arkadaşlar' : 'Close Friends',
            selected: activeFilter == 'close_friends',
            accentColor: CupertinoColors.systemGreen,
            onTap: () {
              if (activeFilter == 'close_friends') return;
              HapticFeedback.selectionClick();
              unawaited(
                widget.feedService.refreshFeed(filter: 'close_friends'),
              );
            },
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
    final activeScope = widget.feedService.activeScope;
    final effectiveSchool = widget.feedService.effectiveSchoolCode;
    final isMod = me?.isModerator == true;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    List<Widget> buildFeedContentSlivers({
      double contentLeft = 0,
      double contentRight = 0,
    }) {
      return [
        if (widget.feedService.error != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                contentLeft + 16,
                6,
                contentRight + 16,
                6,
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
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              contentLeft + 16,
              4,
              contentRight + 16,
              28 + bottomPad,
            ),
            sliver: const HigFeedSkeletonSliver(),
          )
        else if (posts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                contentLeft + 28,
                0,
                contentRight + 28,
                24 + bottomPad,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    CupertinoIcons.sparkles,
                    size: 52,
                    color:
                        CupertinoColors.tertiaryLabel.resolveFrom(context),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    s.isTr ? 'Akış Henüz Boş' : 'No Posts Yet',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    activeFilter == 'close_friends'
                        ? (s.isTr
                            ? 'Yakın arkadaşlara özel henüz gönderi yok. Sağ üstteki yıldız simgesinden Yakın Arkadaşlarını düzenleyebilirsin.'
                            : 'No close friends posts yet. Use the star icon at the top right to manage your Close Friends list.')
                        : (s.isTr
                            ? 'Sağ üstteki + butonundan ilk gönderini paylaşabilir veya yıldız simgesinden arkadaşlarını takip edebilirsin.'
                            : 'Tap the + button at the top right to share your first post or the star icon to follow friends.'),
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
            padding: EdgeInsets.fromLTRB(
              contentLeft + 16,
              4,
              contentRight + 16,
              28 + bottomPad,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final post = posts[index];
                  final isOwn = post.authorId == me?.id;
                  final canDelete = isOwn || (me?.isModerator == true);
                  final isFollowingAuthor =
                      widget.feedService.isFollowing(post.authorId);

                  return Container(
                    key: post.hasMusic ? _musicKeyFor(post.id) : null,
                    child: _FeedPostCard(
                      post: post,
                      feedService: widget.feedService,
                      audioController: widget.feedAudioController,
                      isOwn: isOwn,
                      canDelete: canDelete,
                      isFollowingAuthor: isFollowingAuthor,
                      relativeTime:
                          _formatFeedRelativeTime(post.createdAt, isTr: s.isTr),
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
                    ),
                  );
                },
                childCount: posts.length,
              ),
            ),
          ),
      ];
    }

    Widget wrapScrollListener(Widget child) {
      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis != Axis.vertical) {
            return false;
          }
          if (notification is ScrollEndNotification) {
            _visibilityTimer?.cancel();
            _evaluateMusicVisibility(allowStartNew: true);
          } else if (notification is ScrollUpdateNotification) {
            _onFeedScroll();
          }
          return false;
        },
        child: child,
      );
    }

    return CupertinoPageScaffold(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWideDesktop = constraints.maxWidth >= 900;
          if (!isWideDesktop) {
            final sidePad =
                ((constraints.maxWidth - 680) / 2).clamp(0.0, double.infinity);
            return wrapScrollListener(
              CustomScrollView(
                key: _feedViewportKey,
                controller: _scrollController,
                slivers: [
                  CupertinoSliverNavigationBar(
                    largeTitle: const Text('EkipChat'),
                    trailing: _buildActionButtons(),
                  ),
                  CupertinoSliverRefreshControl(
                    onRefresh: () async {
                      await widget.feedService.refreshSocialGraph();
                      await widget.feedService.refreshFeed();
                    },
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        sidePad + 16,
                        10,
                        sidePad + 16,
                        10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildScopeSwitch(context, activeScope),
                          if (activeScope == 'school' && isMod) ...[
                            const SizedBox(height: 8),
                            _buildModSchoolPicker(context, effectiveSchool),
                          ],
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: CupertinoSlidingSegmentedControl<String>(
                              groupValue: activeFilter,
                              onValueChanged: (v) {
                                if (v == null || v == activeFilter) return;
                                HapticFeedback.selectionClick();
                                unawaited(
                                  widget.feedService.refreshFeed(filter: v),
                                );
                              },
                              children: {
                                'all': HigSegmentLabel(
                                  s.isTr ? 'Tümü' : 'All',
                                ),
                                'following': HigSegmentLabel(
                                  s.isTr ? 'Takip Edilenler' : 'Following',
                                ),
                                'close_friends': HigSegmentLabel(
                                  s.isTr
                                      ? 'Yakın Arkadaşlar'
                                      : 'Close Friends',
                                ),
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ...buildFeedContentSlivers(
                    contentLeft: sidePad,
                    contentRight: sidePad,
                  ),
                ],
              ),
            );
          }

          final double contentLeft;
          final double contentRight;
          final double panelWidth;
          if (constraints.maxWidth >= 1120) {
            final sidePad =
                ((constraints.maxWidth - 620) / 2).clamp(0.0, double.infinity);
            contentLeft = sidePad;
            contentRight = sidePad;
            panelWidth = (sidePad - 28).clamp(212.0, 256.0);
          } else {
            final avail =
                (constraints.maxWidth - 20 - 244).clamp(0.0, double.infinity);
            final extra = ((avail - 620) / 2).clamp(0.0, double.infinity);
            contentLeft = 20 + extra;
            contentRight = 244 + extra;
            panelWidth = 220.0;
          }
          final desktopScroll = wrapScrollListener(
            CustomScrollView(
              key: _feedViewportKey,
              controller: _scrollController,
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 68)),
                CupertinoSliverRefreshControl(
                  onRefresh: () async {
                    await widget.feedService.refreshSocialGraph();
                    await widget.feedService.refreshFeed();
                  },
                ),
                ...buildFeedContentSlivers(
                  contentLeft: contentLeft,
                  contentRight: contentRight,
                ),
              ],
            ),
          );

          return SafeArea(
            child: Stack(
              children: [
                Positioned.fill(child: desktopScroll),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.fromLTRB(24, 12, 20, 10),
                    decoration: BoxDecoration(
                      color: _isAtTop
                          ? CupertinoColors.transparent
                          : CupertinoTheme.of(context).barBackgroundColor,
                      border: Border(
                        bottom: BorderSide(
                          color: _isAtTop
                              ? CupertinoColors.transparent
                              : CupertinoColors.separator.resolveFrom(context),
                          width: 0.5,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        HigPointer(
                          child: GestureDetector(
                            onTap: () {
                              if (_scrollController.hasClients) {
                                _scrollController.animateTo(
                                  0,
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            child: const Text(
                              'EkipChat',
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        _buildActionButtons(),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 72,
                  right: 18,
                  width: panelWidth,
                  child: IgnorePointer(
                    ignoring: !_isAtTop,
                    child: AnimatedSlide(
                      offset:
                          _isAtTop ? Offset.zero : const Offset(0.14, -0.04),
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: _isAtTop ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        child: _buildDesktopDiscoverPanel(
                          context,
                          activeScope: activeScope,
                          activeFilter: activeFilter,
                          isMod: isMod,
                          effectiveSchool: effectiveSchool,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _EncryptedFeedMediaTile extends StatefulWidget {
  final FeedPost post;
  final FeedMediaItem item;
  final FeedService feedService;
  final VoidCallback? onTap;

  const _EncryptedFeedMediaTile({
    super.key,
    required this.post,
    required this.item,
    required this.feedService,
    this.onTap,
  });

  @override
  State<_EncryptedFeedMediaTile> createState() =>
      _EncryptedFeedMediaTileState();
}

class _EncryptedFeedMediaTileState extends State<_EncryptedFeedMediaTile> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _EncryptedFeedMediaTile oldWidget) {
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
      return const HigSkeletonBox(
        width: double.infinity,
        height: 320,
        borderRadius: 12,
      );
    }

    if (_failed || _bytes == null) {
      return Container(
        width: double.infinity,
        height: 320,
        decoration: BoxDecoration(
          color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
          borderRadius: BorderRadius.circular(12),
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

    return HigPointer(
      child: GestureDetector(
        onTap: widget.onTap,
        child: Image.memory(
          _bytes!,
          width: double.infinity,
          height: 340,
          fit: BoxFit.cover,
        ),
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

class _FeedMediaCarousel extends StatefulWidget {
  final FeedPost post;
  final FeedService feedService;
  final FeedAudioController audioController;

  const _FeedMediaCarousel({
    required this.post,
    required this.feedService,
    required this.audioController,
  });

  @override
  State<_FeedMediaCarousel> createState() => _FeedMediaCarouselState();
}

class _FeedMediaCarouselState extends State<_FeedMediaCarousel> {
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
                    return _EncryptedFeedMediaTile(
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

class _FeedPostCard extends StatelessWidget {
  final FeedPost post;
  final FeedService feedService;
  final FeedAudioController audioController;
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
    required this.audioController,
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
    final music = post.music;
    final isPlaying = audioController.isPostPlaying(post.id);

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
                                post.visibility
                                    .localizedLabel(AppStrings.of(context).isTr),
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
                    isFollowingAuthor
                        ? AppStrings.of(context).following
                        : AppStrings.of(context).follow,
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
            EncryptedFeedVideoCard(
              post: post,
              feedService: feedService,
              audioController: audioController,
            ),
          ] else if (post.hasImage) ...[
            const SizedBox(height: 10),
            _FeedMediaCarousel(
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
                          '${music.artist} · ${_formatClipSeconds(music.startMs)}–${_formatClipSeconds(music.endMs)}',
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
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          s.isTr ? 'Kişiler ve Yakın Arkadaşlar' : 'People & Close Friends',
        ),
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
                        0: HigSegmentLabel(
                          s.isTr ? 'Kişi Bul' : 'Find People',
                        ),
                        1: HigSegmentLabel(
                          '${s.isTr ? 'Yakın' : 'Close'} (${widget.feedService.closeFriendIds.length})',
                        ),
                        2: HigSegmentLabel(
                          '${s.isTr ? 'Takipçi' : 'Followers'} (${widget.feedService.followerIds.length})',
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
                      placeholder: s.isTr
                          ? 'Kullanıcı adı veya #001 ile ara...'
                          : 'Search username or #001...',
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
                                      ? (s.isTr
                                          ? 'Yakın Arkadaşlarım listen henüz boş. Yıldız butonuna basarak kişi ekleyebilirsin.'
                                          : 'Your Close Friends list is empty. Tap the star icon to add people.')
                                      : (_tab == 2
                                          ? (s.isTr
                                              ? 'Henüz seni takip eden kimse yok.'
                                              : 'No followers yet.')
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
      setState(() => _error = 'Yorum en fazla 600 karakter olabilir.');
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
      highlightLeadingMentionOnly: true,
      mentionStyle: const TextStyle(
        color: CupertinoColors.systemBlue,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildCommentTile(
    BuildContext ctx,
    FeedComment c, {
    required UserProfile? me,
    required bool isReply,
    required int childReplyCount,
  }) {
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
          HigAvatar(
            initials: author?.initials ?? '?',
            colorHex: author?.avatarColor ?? '#007AFF',
            avatarUrl: author?.avatarUrl,
            size: isReply ? 26 : 34,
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
                        author?.displayName ?? 'Kullanıcı',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: isReply ? 12.5 : 13.5,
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
                      _formatFeedRelativeTime(
                        c.createdAt,
                        isTr: AppStrings.of(ctx).isTr,
                      ),
                      style: TextStyle(fontSize: 11.5, color: secondary),
                    ),
                    const SizedBox(width: 14),
                    HigPointer(
                      child: GestureDetector(
                        onTap: () => _startReply(c),
                        child: Text(
                          AppStrings.of(ctx).reply,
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
                                AppStrings.of(context).isTr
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
                                                      ? (AppStrings.of(ctx).isTr
                                                          ? 'Yanıtları gizle'
                                                          : 'Hide replies')
                                                      : (AppStrings.of(ctx).isTr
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
                            AppStrings.of(context).isTr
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
                              ? (AppStrings.of(context).isTr
                                  ? 'Yanıt yaz...'
                                  : 'Write a reply...')
                              : (AppStrings.of(context).isTr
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
                              : Text(AppStrings.of(context).isTr ? 'Gönder' : 'Send'),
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

class _DesktopFilterTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  const _DesktopFilterTile({
    required this.icon,
    required this.label,
    required this.selected,
    this.accentColor = CupertinoColors.systemBlue,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = selected
        ? accentColor
        : CupertinoColors.label.resolveFrom(context);
    return HigHoverSurface(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      borderRadius: BorderRadius.circular(10),
      baseColor: selected
          ? accentColor.withValues(alpha: 0.14)
          : CupertinoColors.transparent,
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: selected
                ? accentColor
                : CupertinoColors.secondaryLabel.resolveFrom(context),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fgColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeTabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ScopeTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return HigPointer(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? activeBg : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? CupertinoColors.label.resolveFrom(context)
                  : CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ),
      ),
    );
  }
}
