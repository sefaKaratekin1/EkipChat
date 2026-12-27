import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/image_metadata_stripper.dart';
import '../services/link_history_service.dart';
import '../services/live_stream_service.dart';
import '../services/video_helper.dart';
import '../widgets/feed_music_picker.dart';
import '../widgets/feed_post_card.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_context_menu.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/member_tag_badge.dart';
import '../widgets/poll_widgets.dart';
import '../widgets/school_selector.dart';
import 'live_stream_screen.dart';
import 'user_profile_screen.dart';

class FeedScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService feedService;
  final FeedAudioController feedAudioController;
  final ChatService? chatService;
  final CallService? callService;
  final LiveStreamService? liveStreamService;

  const FeedScreen({
    super.key,
    required this.authService,
    required this.feedService,
    required this.feedAudioController,
    this.chatService,
    this.callService,
    this.liveStreamService,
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
    widget.liveStreamService?.addListener(_onUpdate);
  }

  @override
  void dispose() {
    _visibilityTimer?.cancel();
    _scrollController.removeListener(_onFeedScroll);
    _scrollController.dispose();
    widget.feedService.removeListener(_onUpdate);
    widget.feedAudioController.removeListener(_onAudioUpdate);
    widget.liveStreamService?.removeListener(_onUpdate);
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

  void _handleHashtagTap(String tag) {
    HapticFeedback.selectionClick();
    unawaited(widget.feedService.refreshFeed(hashtag: tag));
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _openUserProfile(UserProfile profile) {
    unawaited(
      _runWithSuspendedFeedAudio(
        () => Navigator.of(context, rootNavigator: true).push<void>(
          CupertinoPageRoute(
            builder: (_) => UserProfileScreen(
              initialProfile: profile,
              authService: widget.authService,
              feedService: widget.feedService,
              feedAudioController: widget.feedAudioController,
              chatService: widget.chatService,
              callService: widget.callService,
              onCreatePost: () => _openCreatePostSheet(),
              onQuotePost: (qp) => _openCreatePostSheet(quotedPost: qp),
              onHashtagSelected: _handleHashtagTap,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openUserProfileByUsername(String username) async {
    try {
      final profile = await widget.feedService.findProfileByUsername(username);
      if (!mounted) return;
      if (profile == null) {
        final s = AppStrings.of(context);
        _showError(
          s.isTr ? '@$username bulunamadı.' : '@$username was not found.',
        );
        return;
      }
      _openUserProfile(profile);
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  void _openPostDetail(FeedPost post) {
    unawaited(
      _runWithSuspendedFeedAudio(
        () => Navigator.of(context, rootNavigator: true).push<void>(
          CupertinoPageRoute(
            builder: (_) => ProfilePostDetailScreen(
              initialPost: post,
              authService: widget.authService,
              feedService: widget.feedService,
              feedAudioController: widget.feedAudioController,
              chatService: widget.chatService,
              callService: widget.callService,
              onQuotePost: (qp) => _openCreatePostSheet(quotedPost: qp),
              onHashtagSelected: _handleHashtagTap,
            ),
          ),
        ),
      ),
    );
  }

  void _openReportPostSheet(FeedPost post) {
    unawaited(
      _runWithSuspendedFeedAudio(
        () => showReportFeedPostSheet(
          context,
          post: post,
          feedService: widget.feedService,
        ),
      ),
    );
  }

  void _openCreatePostSheet({FeedPost? quotedPost}) {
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
    List<UserProfile> mentionSuggestions = [];
    int activeMentionStart = -1;
    Timer? mentionDebounce;
    var mentionSeq = 0;

    ({int start, String query})? detectActiveMention() {
      final sel = bodyCtrl.selection;
      final cursor = sel.isValid ? sel.baseOffset : bodyCtrl.text.length;
      if (cursor <= 0 || cursor > bodyCtrl.text.length) return null;
      final before = bodyCtrl.text.substring(0, cursor);
      final match =
          RegExp(r'(?:^|[\s(,.:;!?/\[\]{"])(@[a-zA-Z0-9_.]{0,20})$')
              .firstMatch(before);
      if (match == null) return null;
      final token = match.group(1)!;
      return (start: before.length - token.length, query: token.substring(1));
    }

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
                      selectedVideo != null ||
                      quotedPost != null);
              final detectedTags =
                  LinkTextParser.extractHashtags(bodyCtrl.text);
              final detectedMentions =
                  LinkTextParser.extractMentionUsernames(bodyCtrl.text);

              void onBodyChanged() {
                setModalState(() {});
                final detected = detectActiveMention();
                mentionDebounce?.cancel();
                if (detected == null) {
                  if (mentionSuggestions.isNotEmpty ||
                      activeMentionStart != -1) {
                    setModalState(() {
                      mentionSuggestions = [];
                      activeMentionStart = -1;
                    });
                  }
                  return;
                }
                activeMentionStart = detected.start;
                final seq = ++mentionSeq;
                mentionDebounce = Timer(const Duration(milliseconds: 180), () async {
                  try {
                    final found =
                        await widget.feedService.searchPeople(detected.query);
                    if (!ctx.mounted || seq != mentionSeq) return;
                    setModalState(() {
                      mentionSuggestions = found.take(5).toList();
                    });
                  } catch (_) {}
                });
              }

              void applyMentionSuggestion(UserProfile user) {
                final sel = bodyCtrl.selection;
                final cursor =
                    sel.isValid ? sel.baseOffset : bodyCtrl.text.length;
                final start = activeMentionStart;
                if (start < 0 || start > cursor || cursor > bodyCtrl.text.length) {
                  return;
                }
                final insertText = '@${user.username} ';
                final newText = bodyCtrl.text.replaceRange(
                  start,
                  cursor,
                  insertText,
                );
                bodyCtrl.value = TextEditingValue(
                  text: newText,
                  selection: TextSelection.collapsed(
                    offset: start + insertText.length,
                  ),
                );
                setModalState(() {
                  mentionSuggestions = [];
                  activeMentionStart = -1;
                });
              }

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
                    () => errMsg = s.isTr
                        ? 'Fotoğraf eklemek için önce seçili videoyu kaldırın.'
                        : 'Remove the selected video before adding photos.',
                  );
                  return;
                }
                final remaining =
                    FeedService.maxFeedPhotosPerPost - selectedPhotos.length;
                if (remaining <= 0) {
                  setModalState(
                    () => errMsg = s.isTr
                        ? 'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf ekleyebilirsiniz.'
                        : 'You can add up to ${FeedService.maxFeedPhotosPerPost} photos.',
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
                      ? (s.isTr
                          ? 'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf eklenebilir (ilk $remaining seçildi).'
                          : 'Max ${FeedService.maxFeedPhotosPerPost} photos allowed (first $remaining selected).')
                      : null;
                  final sizeNote = skippedOversize > 0
                      ? (s.isTr
                          ? '8 MB sınırını aşan $skippedOversize fotoğraf atlandı.'
                          : 'Skipped $skippedOversize photo(s) over 8 MB.')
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
                    () => errMsg = s.isTr
                        ? 'En fazla ${FeedService.maxFeedPhotosPerPost} fotoğraf ekleyebilirsiniz.'
                        : 'You can add up to ${FeedService.maxFeedPhotosPerPost} photos.',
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
                      errMsg = s.isTr
                          ? 'Fotoğraf 8 MB sınırını aşıyor.'
                          : 'Photo exceeds the 8 MB limit.';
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
                  middle: Text(
                    quotedPost != null
                        ? (s.isTr ? 'Gönderiye Yanıtla' : 'Quote Post')
                        : s.newPost,
                  ),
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
                                  quotedPost: quotedPost,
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
                            s.isTr ? 'KAPSAM' : 'SCOPE',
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
                              placeholder: quotedPost != null
                                  ? (s.isTr
                                      ? 'Bu gönderiye yanıt olarak bir şey yaz... (@etiket #hashtag)'
                                      : 'Add your thoughts to this post... (@mention #hashtag)')
                                  : (s.isTr
                                      ? 'Aklından ne geçiyor? (@etiket #hashtag)'
                                      : 'What\'s on your mind? (@mention #hashtag)'),
                              minLines: 4,
                              maxLines: 12,
                              maxLength: 2000,
                              autofocus: true,
                              onChanged: (_) => onBodyChanged(),
                            ),
                          ),
                          if (mentionSuggestions.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              decoration: BoxDecoration(
                                color: CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(ctx),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: CupertinoColors.separator
                                      .resolveFrom(ctx),
                                  width: 0.6,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: mentionSuggestions.map((u) {
                                  return HigListTile(
                                    onTap: () => applyMentionSuggestion(u),
                                    leading: HigAvatar(
                                      initials: u.initials,
                                      colorHex: u.avatarColor,
                                      avatarUrl: u.avatarUrl,
                                      size: 30,
                                    ),
                                    title: Text(
                                      u.displayName,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '@${u.username}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                          if (detectedTags.isNotEmpty ||
                              detectedMentions.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final m in detectedMentions)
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
                                      '@$m',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: CupertinoColors.systemBlue,
                                      ),
                                    ),
                                  ),
                                for (final t in detectedTags)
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
                                      '#$t',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: CupertinoColors.systemBlue,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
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
                          if (quotedPost != null) ...[
                            const SizedBox(height: 10),
                            QuotedPostPreviewBox(
                              quotedPost: quotedPost,
                              feedService: widget.feedService,
                              compact: true,
                            ),
                          ],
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
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          const Icon(
                                            CupertinoIcons.plus_circle_fill,
                                            size: 26,
                                            color: CupertinoColors.systemBlue,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            s.isTr ? 'Ekle' : 'Add',
                                            style: const TextStyle(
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
                                          '${selectedMusic!.artist} · ${formatFeedClipSeconds(selectedMusic!.startMs)}–${formatFeedClipSeconds(selectedMusic!.endMs)}',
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
        ).whenComplete(() {
          mentionDebounce?.cancel();
          bodyCtrl.dispose();
        }),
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
              feedAudioController: widget.feedAudioController,
              chatService: widget.chatService,
              callService: widget.callService,
              onQuotePost: (qp) => _openCreatePostSheet(quotedPost: qp),
              onHashtagSelected: _handleHashtagTap,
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
          builder: (_) => FeedCommentsModal(
            post: post,
            authService: widget.authService,
            feedService: widget.feedService,
            onAuthorTap: (u) => _openUserProfile(u),
            onMentionTap: (u) => unawaited(_openUserProfileByUsername(u)),
            onHashtagTap: (tag) {
              Navigator.of(context).pop();
              _handleHashtagTap(tag);
            },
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

  Widget _buildHashtagBanner(BuildContext context, String tag) {
    final s = AppStrings.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: CupertinoColors.systemBlue.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: CupertinoColors.systemBlue.withValues(alpha: 0.35),
          width: 0.6,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.number,
            size: 16,
            color: CupertinoColors.systemBlue,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '#$tag',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: CupertinoColors.systemBlue,
              ),
            ),
          ),
          HigPointer(
            child: CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: const Size(24, 24),
              onPressed: () =>
                  unawaited(widget.feedService.refreshFeed(clearHashtag: true)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.isTr ? 'Temizle' : 'Clear',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: CupertinoColors.systemBlue,
                    ),
                  ),
                  const SizedBox(width: 3),
                  const Icon(
                    CupertinoIcons.xmark_circle_fill,
                    size: 15,
                    color: CupertinoColors.systemBlue,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openCreateActionMenu(BuildContext buttonContext) {
    final s = AppStrings.of(buttonContext);
    final renderObj = buttonContext.findRenderObject();
    final box = renderObj is RenderBox ? renderObj : null;
    final pos = box != null
        ? box.localToGlobal(Offset(box.size.width - 256, box.size.height + 6))
        : const Offset(16, 72);

    HapticFeedback.selectionClick();
    unawaited(
      showHigCursorMenu(
        context: context,
        position: pos,
        actions: [
          HigContextMenuAction(
            label: s.newPost,
            icon: CupertinoIcons.square_pencil,
            onPressed: () => _openCreatePostSheet(),
          ),
          HigContextMenuAction(
            label: s.isTr ? 'Anket' : 'Poll',
            icon: CupertinoIcons.chart_bar_fill,
            iconColor: CupertinoColors.systemBlue,
            onPressed: () => unawaited(_openCreatePollSheet()),
          ),
          HigContextMenuAction(
            label: s.isTr ? 'Canlı Yayın' : 'Go Live',
            icon: CupertinoIcons.dot_radiowaves_left_right,
            iconColor: CupertinoColors.systemRed,
            onPressed: _openStartLiveSheet,
          ),
        ],
      ),
    );
  }

  Future<void> _openCreatePollSheet() async {
    final draft = await showPollComposerSheet(
      context: context,
      isFeed: true,
      userSchoolCode: widget.authService.currentProfile?.schoolCode,
    );
    if (draft == null || !mounted) return;
    try {
      await widget.feedService.createPollPost(
        question: draft.question,
        options: draft.options,
        showVoters: draft.showVoters,
        allowMultiple: draft.allowMultiple,
        closesAt: draft.closesAt,
        caption: draft.caption,
        visibility: draft.visibility,
        schoolScope: draft.schoolScope,
      );
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  void _openStartLiveSheet() {
    final live = widget.liveStreamService;
    if (live == null) {
      _showError(
        AppStrings.of(context).isTr
            ? 'Canlı yayın servisi şu an kullanılamıyor.'
            : 'Live streaming service is currently unavailable.',
      );
      return;
    }
    final titleCtrl = TextEditingController();
    var visibility = 'followers';
    var scope = 'all';
    var source = LiveBroadcastSource.camera;
    var recordStream = false;
    var starting = false;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final s = AppStrings.of(ctx);
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              decoration: BoxDecoration(
                color: bg,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: CupertinoColors.separator.resolveFrom(ctx),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          CupertinoIcons.dot_radiowaves_left_right,
                          color: CupertinoColors.systemRed,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          s.isTr ? 'Canlı Yayın Başlat' : 'Start Live Stream',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        HigPointer(
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: starting
                                ? null
                                : () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.cancel),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CupertinoTextField(
                      controller: titleCtrl,
                      maxLength: 120,
                      placeholder: s.isTr
                          ? 'Yayın başlığı (isteğe bağlı)'
                          : 'Stream title (optional)',
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      s.isTr ? 'YAYIN KAYNAĞI' : 'STREAM SOURCE',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: secondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    CupertinoSlidingSegmentedControl<LiveBroadcastSource>(
                      groupValue: source,
                      onValueChanged: (v) {
                        if (v != null) setModalState(() => source = v);
                      },
                      children: {
                        LiveBroadcastSource.camera: HigSegmentLabel(
                          s.isTr ? 'Kamera' : 'Camera',
                        ),
                        LiveBroadcastSource.screen: HigSegmentLabel(
                          s.isTr ? 'Ekran' : 'Screen',
                        ),
                        LiveBroadcastSource.audio: HigSegmentLabel(
                          s.isTr ? 'Sadece Ses' : 'Audio Only',
                        ),
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      s.isTr ? 'KİMLER İZLEYEBİLİR' : 'AUDIENCE',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: secondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    CupertinoSlidingSegmentedControl<String>(
                      groupValue: visibility,
                      onValueChanged: (v) {
                        if (v != null) setModalState(() => visibility = v);
                      },
                      children: {
                        'followers': HigSegmentLabel(
                          s.isTr ? 'Takipçilerim' : 'Followers',
                        ),
                        'public': HigSegmentLabel(
                          s.isTr ? 'Herkese Açık' : 'Public',
                        ),
                      },
                    ),
                    const SizedBox(height: 10),
                    CupertinoSlidingSegmentedControl<String>(
                      groupValue: scope,
                      onValueChanged: (v) {
                        if (v != null) setModalState(() => scope = v);
                      },
                      children: {
                        'all': HigSegmentLabel(
                          s.isTr ? 'Tamamı' : 'All Schools',
                        ),
                        'school': HigSegmentLabel(
                          s.isTr ? 'Okulum' : 'My School',
                        ),
                      },
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            CupertinoIcons.circle_fill,
                            size: 18,
                            color: CupertinoColors.systemRed,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.isTr ? 'Yayını Kaydet' : 'Record Stream',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  s.isTr
                                      ? 'Otomatik paylaşılmaz; yayın bitince cihazına kaydedilir.'
                                      : 'Not auto-shared; saved to your device when finished.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: secondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          CupertinoSwitch(
                            value: recordStream,
                            onChanged: (v) =>
                                setModalState(() => recordStream = v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      s.isTr
                          ? 'Yayın başladığında takipçilerinize "canlı yayın başlattı" bildirimi gider ve izleyici listesini canlı görebilirsiniz.'
                          : 'When you go live, your followers receive a notification and you can view the live viewers list.',
                      style: TextStyle(fontSize: 12, color: secondary),
                    ),
                    const SizedBox(height: 16),
                    CupertinoButton(
                      color: CupertinoColors.systemRed,
                      borderRadius: BorderRadius.circular(12),
                      onPressed: starting
                          ? null
                          : () async {
                              setModalState(() => starting = true);
                              final rootNav =
                                  Navigator.of(context, rootNavigator: true);
                              try {
                                await live.startBroadcast(
                                  title: titleCtrl.text,
                                  visibility: visibility,
                                  schoolScope: scope,
                                  source: source,
                                  recordStream: recordStream,
                                );
                                if (sheetCtx.mounted) {
                                  Navigator.of(sheetCtx).pop();
                                }
                                if (!mounted) return;
                                await _runWithSuspendedFeedAudio(
                                  () => rootNav.push<void>(
                                    CupertinoPageRoute<void>(
                                      fullscreenDialog: true,
                                      builder: (_) => LiveStreamScreen(
                                        liveStreamService: live,
                                        feedService: widget.feedService,
                                      ),
                                    ),
                                  ),
                                );
                              } catch (e) {
                                if (ctx.mounted) {
                                  setModalState(() => starting = false);
                                  showFriendlyErrorDialog(ctx, e);
                                }
                              }
                            },
                      child: starting
                          ? const CupertinoActivityIndicator(
                              color: CupertinoColors.white,
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  CupertinoIcons.dot_radiowaves_left_right,
                                  color: CupertinoColors.white,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  s.isTr
                                      ? 'Canlı Yayını Başlat'
                                      : 'Start Live',
                                  style: const TextStyle(
                                    color: CupertinoColors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 8),
                    HigPointer(
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        color: CupertinoColors.tertiarySystemFill
                            .resolveFrom(ctx),
                        borderRadius: BorderRadius.circular(12),
                        onPressed: starting
                            ? null
                            : () {
                                Navigator.of(sheetCtx).pop();
                                _openObsSetupSheet(live);
                              },
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              CupertinoIcons.desktopcomputer,
                              size: 17,
                              color: CupertinoColors.systemIndigo,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              s.isTr
                                  ? 'OBS Studio ile Yayın Aç'
                                  : 'Stream with OBS Studio',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: CupertinoColors.systemIndigo,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _openObsSetupSheet(LiveStreamService live) {
    final titleCtrl = TextEditingController();
    var visibility = 'followers';
    var scope = 'all';
    var started = false;
    var loading = true;
    var busy = false;
    var hasKey = false;
    var rtmpServer = 'rtmp://dbflsmp.duckdns.org:1935/live';
    var keyPrefix = '';
    var slug = '';
    String? freshObsKey;
    String? copiedHint;
    String? errorMsg;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Future<void> loadConfig() async {
            if (!ctx.mounted) return;
            setModalState(() {
              loading = true;
              errorMsg = null;
            });
            try {
              final cfg = await live.getMyObsConfig();
              if (!ctx.mounted) return;
              hasKey = cfg['has_key'] == true;
              rtmpServer = (cfg['rtmp_server'] as String?) ?? rtmpServer;
              keyPrefix = (cfg['key_prefix'] as String?) ?? '';
              slug = (cfg['stream_slug'] as String?) ?? '';
              titleCtrl.text = (cfg['default_title'] as String?) ?? '';
              visibility =
                  (cfg['default_visibility'] as String?) ?? 'followers';
              scope = (cfg['default_school_scope'] as String?) ?? 'all';
              setModalState(() => loading = false);
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() {
                errorMsg = e.toString();
                loading = false;
              });
            }
          }

          Future<void> copyValue(String value, String tag) async {
            await Clipboard.setData(ClipboardData(text: value));
            HapticFeedback.selectionClick();
            if (!ctx.mounted) return;
            setModalState(() => copiedHint = tag);
            Future<void>.delayed(const Duration(seconds: 2), () {
              if (ctx.mounted && copiedHint == tag) {
                setModalState(() => copiedHint = null);
              }
            });
          }

          Future<void> rotateKey() async {
            if (busy) return;
            setModalState(() {
              busy = true;
              errorMsg = null;
            });
            try {
              final res = await live.rotateMyObsStreamKey(
                title: titleCtrl.text,
                visibility: visibility,
                schoolScope: scope,
              );
              if (!ctx.mounted) return;
              hasKey = true;
              slug = (res['stream_slug'] as String?) ?? slug;
              keyPrefix = (res['key_prefix'] as String?) ?? keyPrefix;
              rtmpServer = (res['rtmp_server'] as String?) ?? rtmpServer;
              freshObsKey = (res['obs_stream_key'] as String?) ?? '';
              setModalState(() => busy = false);
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() {
                errorMsg = e.toString();
                busy = false;
              });
            }
          }

          Future<void> saveSettings() async {
            if (busy || !hasKey) return;
            final sLocal = AppStrings.of(ctx);
            setModalState(() {
              busy = true;
              errorMsg = null;
            });
            try {
              await live.updateMyObsSettings(
                title: titleCtrl.text,
                visibility: visibility,
                schoolScope: scope,
              );
              if (!ctx.mounted) return;
              setModalState(() {
                busy = false;
                copiedHint = sLocal.isTr ? 'saved_tr' : 'saved_en';
              });
              Future<void>.delayed(const Duration(seconds: 2), () {
                if (ctx.mounted) setModalState(() => copiedHint = null);
              });
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() {
                errorMsg = e.toString();
                busy = false;
              });
            }
          }

          if (!started) {
            started = true;
            Future<void>.microtask(loadConfig);
          }

          final s = AppStrings.of(ctx);
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final sep = CupertinoColors.separator.resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);

          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.82,
            padding: EdgeInsets.fromLTRB(
              18,
              12,
              18,
              18 + MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: sep,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(
                        CupertinoIcons.desktopcomputer,
                        color: CupertinoColors.systemIndigo,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.isTr
                              ? 'OBS Studio ile Yayın'
                              : 'Stream via OBS Studio',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        child: Text(s.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: loading
                        ? const Center(child: CupertinoActivityIndicator())
                        : SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (errorMsg != null) ...[
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: CupertinoColors.systemRed
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      errorMsg!,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: CupertinoColors.systemRed,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                Text(
                                  s.isTr ? 'YAYIN SUNUCUSU (RTMP)' : 'RTMP SERVER',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: secondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          rtmpServer,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        minimumSize: const Size(28, 28),
                                        onPressed: () =>
                                            unawaited(copyValue(rtmpServer, 'rtmp')),
                                        child: Text(
                                          copiedHint == 'rtmp'
                                              ? (s.isTr ? 'Kopyalandı' : 'Copied')
                                              : (s.isTr ? 'Kopyala' : 'Copy'),
                                          style: const TextStyle(fontSize: 12.5),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  s.isTr ? 'YAYIN ANAHTARI (STREAM KEY)' : 'STREAM KEY',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: secondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              freshObsKey != null &&
                                                      freshObsKey!.isNotEmpty
                                                  ? freshObsKey!
                                                  : (hasKey
                                                      ? '$slug?key=$keyPrefix••••••••'
                                                      : (s.isTr
                                                          ? 'Henüz anahtar oluşturulmadı'
                                                          : 'No stream key generated yet')),
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: freshObsKey != null
                                                    ? CupertinoColors
                                                        .systemGreen
                                                    : secondary,
                                              ),
                                            ),
                                          ),
                                          if (freshObsKey != null &&
                                              freshObsKey!.isNotEmpty)
                                            CupertinoButton(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 4,
                                              ),
                                              minimumSize: const Size(28, 28),
                                              onPressed: () => unawaited(
                                                copyValue(freshObsKey!, 'key'),
                                              ),
                                              child: Text(
                                                copiedHint == 'key'
                                                    ? (s.isTr
                                                        ? 'Kopyalandı'
                                                        : 'Copied')
                                                    : (s.isTr
                                                        ? 'Kopyala'
                                                        : 'Copy'),
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        freshObsKey != null
                                            ? (s.isTr
                                                ? 'Bu anahtarı kimseyle paylaşma! Pencereyi kapatınca bir daha gösterilmez.'
                                                : 'Keep this key secret! It is only shown once.')
                                            : (s.isTr
                                                ? 'Anahtarı görmek veya yenilemek için aşağıdaki butona dokun.'
                                                : 'Tap below to generate or rotate your key.'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: freshObsKey != null
                                              ? CupertinoColors.systemOrange
                                              : secondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                CupertinoTextField(
                                  controller: titleCtrl,
                                  maxLength: 120,
                                  placeholder: s.isTr
                                      ? 'Yayın başlığı (isteğe bağlı)'
                                      : 'Stream title (optional)',
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                CupertinoSlidingSegmentedControl<String>(
                                  groupValue: visibility,
                                  onValueChanged: (v) {
                                    if (v != null) {
                                      setModalState(() => visibility = v);
                                    }
                                  },
                                  children: {
                                    'followers': HigSegmentLabel(
                                      s.isTr ? 'Takipçiler' : 'Followers',
                                    ),
                                    'public': HigSegmentLabel(
                                      s.isTr ? 'Herkese Açık' : 'Public',
                                    ),
                                  },
                                ),
                                const SizedBox(height: 8),
                                CupertinoSlidingSegmentedControl<String>(
                                  groupValue: scope,
                                  onValueChanged: (v) {
                                    if (v != null) {
                                      setModalState(() => scope = v);
                                    }
                                  },
                                  children: {
                                    'all': HigSegmentLabel(
                                      s.isTr ? 'Tamamı' : 'All Schools',
                                    ),
                                    'school': HigSegmentLabel(
                                      s.isTr ? 'Okulum' : 'My School',
                                    ),
                                  },
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    if (hasKey) ...[
                                      Expanded(
                                        child: CupertinoButton(
                                          color: CupertinoColors
                                              .tertiarySystemFill
                                              .resolveFrom(ctx),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          onPressed: busy ? null : saveSettings,
                                          child: Text(
                                            copiedHint == 'saved_tr'
                                                ? 'Kaydedildi ✓'
                                                : (copiedHint == 'saved_en'
                                                    ? 'Saved ✓'
                                                    : (s.isTr
                                                        ? 'Ayarları Kaydet'
                                                        : 'Save Settings')),
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Expanded(
                                      child: CupertinoButton(
                                        color: CupertinoColors.systemIndigo,
                                        borderRadius: BorderRadius.circular(12),
                                        onPressed: busy ? null : rotateKey,
                                        child: busy
                                            ? const CupertinoActivityIndicator(
                                                color: CupertinoColors.white,
                                              )
                                            : Text(
                                                hasKey
                                                    ? (s.isTr
                                                        ? 'Anahtarı Yenile'
                                                        : 'Rotate Key')
                                                    : (s.isTr
                                                        ? 'Anahtar Oluştur'
                                                        : 'Generate Key'),
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: CupertinoColors.white,
                                                ),
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    s.isTr
                                        ? 'OBS Studio Ayarları:\n1. Ayarlar → Yayın → Hizmet: Özel (Custom)\n2. Sunucu: rtmp://dbflsmp.duckdns.org:1935/live\n3. Yayın Anahtarı: yukarıdaki tam anahtarı yapıştır ve "Yayını Başlat" de.'
                                        : 'OBS Studio Setup:\n1. Settings → Stream → Service: Custom\n2. Server: rtmp://dbflsmp.duckdns.org:1935/live\n3. Stream Key: paste the full key above and click Start Streaming.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.45,
                                      color: secondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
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

  Future<void> _joinLiveStream(LiveStreamItem stream) async {
    final globalTap = LiveStreamService.onTapLiveStream;
    if (globalTap != null) {
      await globalTap(stream);
      return;
    }
    final live = widget.liveStreamService;
    if (live == null) return;
    final rootNav = Navigator.of(context, rootNavigator: true);
    try {
      await live.joinStream(stream);
      if (!mounted) return;
      await _runWithSuspendedFeedAudio(
        () => rootNav.push<void>(
          CupertinoPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => LiveStreamScreen(
              liveStreamService: live,
              feedService: widget.feedService,
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  Widget _buildLiveStreamsBar(BuildContext context) {
    final streams = widget.liveStreamService?.activeStreams ?? const [];
    if (streams.isEmpty) return const SizedBox.shrink();
    final s = AppStrings.of(context);
    final cardBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);

    return SizedBox(
      height: 108,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: streams.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, idx) {
          final stream = streams[idx];
          final host = stream.host;
          return HigHoverSurface(
            onTap: () => unawaited(_joinLiveStream(stream)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            width: 176,
            borderRadius: BorderRadius.circular(14),
            baseColor: cardBg,
            border: Border.all(
              color: CupertinoColors.systemRed.withValues(alpha: 0.45),
              width: 1.0,
            ),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: CupertinoColors.systemRed,
                          width: 2.2,
                        ),
                      ),
                      child: HigAvatar(
                        initials: host?.initials ?? '?',
                        colorHex: host?.avatarColor ?? '#FF3B30',
                        avatarUrl: host?.avatarUrl,
                        size: 46,
                      ),
                    ),
                    Positioned(
                      bottom: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.systemRed,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          s.isTr ? 'CANLI' : 'LIVE',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        host?.displayName ?? 'EkipChat',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (stream.isObs) ...[
                        const SizedBox(height: 2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemIndigo,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'OBS',
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                      if (stream.title.trim().isNotEmpty)
                        Text(
                          stream.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(
                            CupertinoIcons.eye_fill,
                            size: 11.5,
                            color: CupertinoColors.systemRed,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${stream.viewerCount}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemRed,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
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
        Builder(
          builder: (btnCtx) => HigPointer(
            child: CupertinoButton(
              padding: const EdgeInsets.only(left: 4),
              minimumSize: const Size(34, 34),
              onPressed: () => _openCreateActionMenu(btnCtx),
              child: const Icon(
                CupertinoIcons.add,
                size: 28,
              ),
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
                  : (s.isTr
                      ? 'İncelemek için okul seç'
                      : 'Select school to inspect'),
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
    final activeHashtag = widget.feedService.activeHashtag;
    final effectiveSchool = widget.feedService.effectiveSchoolCode;
    final isMod = me?.isModerator == true;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    List<Widget> buildFeedContentSlivers({
      double contentLeft = 0,
      double contentRight = 0,
    }) {
      return [
        if ((widget.liveStreamService?.activeStreams ?? const []).isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                contentLeft + 16,
                4,
                contentRight + 16,
                6,
              ),
              child: _buildLiveStreamsBar(context),
            ),
          ),
        if (activeHashtag != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                contentLeft + 16,
                4,
                contentRight + 16,
                0,
              ),
              child: _buildHashtagBanner(context, activeHashtag),
            ),
          ),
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
                    color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    activeHashtag != null
                        ? (s.isTr
                            ? '#$activeHashtag için gönderi bulunamadı'
                            : 'No posts found for #$activeHashtag')
                        : (s.isTr ? 'Akış Henüz Boş' : 'No Posts Yet'),
                    textAlign: TextAlign.center,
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
                    child: FeedPostCard(
                      post: post,
                      feedService: widget.feedService,
                      audioController: widget.feedAudioController,
                      isOwn: isOwn,
                      canDelete: canDelete,
                      isFollowingAuthor: isFollowingAuthor,
                      isReported: widget.feedService.hasReportedPost(post.id),
                      relativeTime:
                          formatFeedRelativeTime(post.createdAt, isTr: s.isTr),
                      onAuthorTap: post.author != null
                          ? () => _openUserProfile(post.author!)
                          : null,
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
                      onQuotePost: () => _openCreatePostSheet(quotedPost: post),
                      onOpenQuotedPost: post.quotedPost != null
                          ? () => _openPostDetail(post.quotedPost!)
                          : null,
                      onQuotedAuthorTap: _openUserProfile,
                      onReportPost: isOwn
                          ? null
                          : () => _openReportPostSheet(post),
                      onDelete: canDelete
                          ? () => _confirmDeletePost(post)
                          : null,
                      onMentionTap: (u) =>
                          unawaited(_openUserProfileByUsername(u)),
                      onHashtagTap: _handleHashtagTap,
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

class _PeopleAndCloseFriendsScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService feedService;
  final FeedAudioController feedAudioController;
  final ChatService? chatService;
  final CallService? callService;
  final ValueChanged<FeedPost>? onQuotePost;
  final ValueChanged<String>? onHashtagSelected;

  const _PeopleAndCloseFriendsScreen({
    required this.authService,
    required this.feedService,
    required this.feedAudioController,
    this.chatService,
    this.callService,
    this.onQuotePost,
    this.onHashtagSelected,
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
                                  onTap: () {
                                    Navigator.of(ctx).push(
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
