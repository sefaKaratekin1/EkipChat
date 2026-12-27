import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/poll_service.dart';
import '../services/web_bridge.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_context_menu.dart';
import '../widgets/hig_hover.dart';
import '../widgets/member_tag_badge.dart';
import '../widgets/message_bubble.dart';
import '../widgets/poll_widgets.dart';
import '../widgets/typing_indicator_bubble.dart';
import 'chat_info_screen.dart';

class ChatRoomScreen extends StatefulWidget {
  final String conversationId;
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;
  final bool embedded;

  const ChatRoomScreen({
    super.key,
    required this.conversationId,
    required this.authService,
    required this.chatService,
    required this.callService,
    this.embedded = false,
  });

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen>
    with WidgetsBindingObserver {
  static const List<String> _quickReactionEmojis = [
    '👍',
    '❤️',
    '😂',
    '😮',
    '😢',
    '🙏',
  ];

  static const List<String> _extendedReactionEmojis = [
    '👍', '❤️', '😂', '😮', '😢', '🙏',
    '🔥', '👏', '🎉', '🥳', '😍', '🤔',
    '😅', '😭', '🤯', '💯', '✅', '❌',
    '👀', '🫶', '🫡', '🤝', '💪', '⚡',
    '🌟', '🚀', '😎', '😡', '😴', '💔',
  ];

  final TextEditingController _inputController = TextEditingController();
  late final FocusNode _inputFocusNode =
      FocusNode(onKeyEvent: _handleComposerKeyEvent);
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _imagePicker = ImagePicker();
  final AudioRecorder _audioRecorder = AudioRecorder();

  bool _loadingMessages = true;
  bool _sending = false;
  bool _uploadingMedia = false;
  bool _isRecording = false;
  DateTime? _recordingStartedAt;
  Timer? _recordingTimer;
  Duration _recordingDuration = Duration.zero;
  Timer? _typingDebounce;
  Timer? _restrictionTickTimer;
  Timer? _receiptSyncTimer;
  bool _sentTypingTrue = false;
  DateTime? _lastTypingSentAt;

  ChatMessage? _replyingTo;
  ChatMessage? _editingMessage;
  ChatMessage? _recentlyHiddenMessage;
  Timer? _undoHideTimer;
  String? _mentionQuery;
  int _mentionTriggerIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.chatService.addListener(_onChatUpdated);
    widget.callService.addListener(_onChatUpdated);
    widget.chatService.setActiveConversation(widget.conversationId);
    _loadInitialMessages();
    _restrictionTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final mod = widget.chatService.moderationFor(widget.conversationId);
      if (mounted && mod != null && (mod.mutedUntil != null || mod.bannedUntil != null)) {
        setState(() {});
      }
    });
    _receiptSyncTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted) {
        unawaited(
          widget.chatService.refreshConversationMembers(widget.conversationId),
        );
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(widget.chatService.markConversationRead(widget.conversationId));
      unawaited(widget.chatService.loadMessages(widget.conversationId));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_sentTypingTrue) {
      unawaited(widget.chatService.sendTypingIndicator(
        widget.conversationId,
        isTyping: false,
      ));
    }
    _typingDebounce?.cancel();
    _recordingTimer?.cancel();
    _restrictionTickTimer?.cancel();
    _receiptSyncTimer?.cancel();
    _undoHideTimer?.cancel();
    _audioRecorder.dispose();
    widget.chatService.setActiveConversation(null);
    widget.chatService.removeListener(_onChatUpdated);
    widget.callService.removeListener(_onChatUpdated);
    _inputController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onChatUpdated() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadInitialMessages() async {
    try {
      await widget.chatService.loadMessages(widget.conversationId);
      final pollIds = widget.chatService
          .messagesFor(widget.conversationId)
          .where((m) => m.messageType == 'poll' && m.payload?.pollId != null)
          .map((m) => m.payload!.pollId!)
          .toSet();
      if (pollIds.isNotEmpty) {
        unawaited(PollService.instance.fetchPolls(pollIds));
      }
      _scrollToBottom();
    } finally {
      if (mounted) setState(() => _loadingMessages = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  ConversationItem? get _conv {
    for (final c in widget.chatService.conversations) {
      if (c.id == widget.conversationId) return c;
    }
    return null;
  }

  void _updateMentionAutocomplete(String text) {
    final conv = _conv;
    if (conv == null || !conv.isGroup) {
      if (_mentionQuery != null) {
        _mentionQuery = null;
        _mentionTriggerIndex = -1;
      }
      return;
    }
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    if (cursor <= 0 || cursor > text.length) {
      _mentionQuery = null;
      _mentionTriggerIndex = -1;
      return;
    }
    final before = text.substring(0, cursor);
    final match = RegExp(
      r'(?:^|[\s(,.:;!?/\[\]{"\x27])@([a-zA-Z0-9_.]{0,24})$',
    ).firstMatch(before);
    if (match != null) {
      _mentionQuery = (match.group(1) ?? '').toLowerCase();
      _mentionTriggerIndex = before.lastIndexOf('@');
    } else {
      _mentionQuery = null;
      _mentionTriggerIndex = -1;
    }
  }

  void _insertMention(String handle) {
    final text = _inputController.text;
    final sel = _inputController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final start = _mentionTriggerIndex;
    if (start < 0 || start > cursor || cursor > text.length) return;

    final inserted = '@$handle ';
    final nextText =
        text.substring(0, start) + inserted + text.substring(cursor);
    final nextCursor = start + inserted.length;
    _inputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    setState(() {
      _mentionQuery = null;
      _mentionTriggerIndex = -1;
    });
    _inputFocusNode.requestFocus();
  }

  List<ConversationMember> _matchingMentionMembers(
    ConversationItem conv,
    String myId,
    String query,
  ) {
    final matches = conv.members.where((m) {
      final p = m.profile;
      if (p == null || m.userId == myId) return false;
      if (query.isEmpty) return true;
      return p.username.toLowerCase().contains(query) ||
          p.displayName.toLowerCase().contains(query);
    }).toList()
      ..sort((a, b) => (a.profile?.username ?? '')
          .compareTo(b.profile?.username ?? ''));
    return matches;
  }

  void _onTextChanged(String text) {
    _updateMentionAutocomplete(text);
    setState(() {});
    final hasText = text.trim().isNotEmpty;
    final now = DateTime.now();
    if (hasText) {
      final shouldSend = !_sentTypingTrue ||
          _lastTypingSentAt == null ||
          now.difference(_lastTypingSentAt!) > const Duration(milliseconds: 1500);
      if (shouldSend) {
        _sentTypingTrue = true;
        _lastTypingSentAt = now;
        unawaited(widget.chatService.sendTypingIndicator(
          widget.conversationId,
          isTyping: true,
        ));
      }
      _typingDebounce?.cancel();
      _typingDebounce = Timer(const Duration(milliseconds: 2500), () {
        if (_sentTypingTrue) {
          _sentTypingTrue = false;
          _lastTypingSentAt = null;
          unawaited(widget.chatService.sendTypingIndicator(
            widget.conversationId,
            isTyping: false,
          ));
        }
      });
    } else {
      _typingDebounce?.cancel();
      if (_sentTypingTrue) {
        _sentTypingTrue = false;
        _lastTypingSentAt = null;
        unawaited(widget.chatService.sendTypingIndicator(
          widget.conversationId,
          isTyping: false,
        ));
      }
    }
  }

  KeyEventResult _handleComposerKeyEvent(FocusNode node, KeyEvent event) {
    if (!kIsWeb) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (_inputController.value.composing.isValid ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      if (!_sending && _inputController.text.trim().isNotEmpty) {
        unawaited(_sendText());
      }
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _sendText() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending) return;

    _inputController.clear();
    _mentionQuery = null;
    _mentionTriggerIndex = -1;
    _typingDebounce?.cancel();
    if (_sentTypingTrue) {
      _sentTypingTrue = false;
      _lastTypingSentAt = null;
      unawaited(widget.chatService.sendTypingIndicator(
        widget.conversationId,
        isTyping: false,
      ));
    }

    setState(() => _sending = true);
    await HapticFeedback.lightImpact();

    try {
      ModerationPenaltyResult? penalty;
      if (_editingMessage != null) {
        final target = _editingMessage!;
        _editingMessage = null;
        penalty =
            await widget.chatService.editMessage(original: target, newText: text);
      } else {
        final replyId = _replyingTo?.id;
        _replyingTo = null;
        penalty = await widget.chatService.sendMessage(
          conversationId: widget.conversationId,
          text: text,
          replyToId: replyId,
        );
        _scrollToBottom();
      }
      if (mounted && penalty != null && penalty.action != 'none') {
        _showPenaltyDialog(penalty);
      }
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        if (kIsWeb) _inputFocusNode.requestFocus();
      }
    }
  }

  void _openAttachmentSheet() {
    final s = AppStrings.of(context);
    HapticFeedback.lightImpact();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              _pickImage(ImageSource.gallery);
            },
            child: Text(s.sendPhotoGallery),
          ),
          if (!kIsWeb)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                _pickImage(ImageSource.camera);
              },
              child: Text(s.takePhotoCamera),
            ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(ctx).pop();
              _pickFile();
            },
            child: Text(s.sendFile),
          ),
          if (_conv?.isGroup == true)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(_openCreateGroupPollSheet());
              },
              child: Text(s.isTr ? 'Anket Oluştur' : 'Create Poll'),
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

  Future<void> _openCreateGroupPollSheet() async {
    final draft = await showPollComposerSheet(
      context: context,
      isFeed: false,
    );
    if (draft == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final poll = await PollService.instance.createPoll(
        contextType: 'group',
        conversationId: widget.conversationId,
        question: draft.question,
        options: draft.options,
        showVoters: draft.showVoters,
        allowMultiple: draft.allowMultiple,
        closesAt: draft.closesAt,
      );
      final penalty = await widget.chatService.sendPollMessage(
        conversationId: widget.conversationId,
        pollId: poll.id,
        question: poll.question,
        replyToId: _replyingTo?.id,
      );
      if (mounted) {
        setState(() => _replyingTo = null);
        _scrollToBottom();
        if (penalty != null && penalty.action != 'none') {
          _showPenaltyDialog(penalty);
        }
      }
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 84,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      setState(() => _uploadingMedia = true);
      await widget.chatService.sendEncryptedMedia(
        conversationId: widget.conversationId,
        plainBytes: bytes,
        messageType: 'image',
        fileName: picked.name,
        mimeType: 'image/jpeg',
        replyToId: _replyingTo?.id,
      );
      setState(() => _replyingTo = null);
      _scrollToBottom();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  Future<void> _pickFile() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final lowerName = file.name.toLowerCase();

      String messageType = 'file';
      String mimeType = 'application/octet-stream';
      if (lowerName.endsWith('.mp3')) {
        messageType = 'audio';
        mimeType = 'audio/mpeg';
      } else if (lowerName.endsWith('.wav')) {
        messageType = 'audio';
        mimeType = 'audio/wav';
      } else if (lowerName.endsWith('.m4a') || lowerName.endsWith('.aac')) {
        messageType = 'audio';
        mimeType = 'audio/mp4';
      } else if (lowerName.endsWith('.ogg') || lowerName.endsWith('.opus')) {
        messageType = 'audio';
        mimeType = 'audio/ogg';
      } else if (lowerName.endsWith('.flac')) {
        messageType = 'audio';
        mimeType = 'audio/flac';
      } else if (lowerName.endsWith('.jpg') ||
          lowerName.endsWith('.jpeg') ||
          lowerName.endsWith('.png') ||
          lowerName.endsWith('.webp')) {
        messageType = 'image';
        mimeType = lowerName.endsWith('.png') ? 'image/png' : 'image/jpeg';
      }

      setState(() => _uploadingMedia = true);
      await widget.chatService.sendEncryptedMedia(
        conversationId: widget.conversationId,
        plainBytes: bytes,
        messageType: messageType,
        fileName: file.name,
        mimeType: mimeType,
        replyToId: _replyingTo?.id,
      );
      setState(() => _replyingTo = null);
      _scrollToBottom();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  Future<void> _startVoiceRecording() async {
    try {
      if (!await _audioRecorder.hasPermission()) {
        if (mounted) _showError('Mikrofon izni gereklidir.');
        return;
      }
      if (kIsWeb) {
        await _audioRecorder.start(
          const RecordConfig(encoder: AudioEncoder.opus),
          path: '',
        );
      } else {
        final tempDir = await getTemporaryDirectory();
        final outPath =
            '${tempDir.path}/ekip_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await _audioRecorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 64000,
            sampleRate: 44100,
          ),
          path: outPath,
        );
      }
      await HapticFeedback.mediumImpact();
      _recordingStartedAt = DateTime.now();
      _recordingDuration = Duration.zero;
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _recordingStartedAt != null) {
          setState(() {
            _recordingDuration =
                DateTime.now().difference(_recordingStartedAt!);
          });
        }
      });
      setState(() => _isRecording = true);
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _recordingTimer?.cancel();
    await _audioRecorder.cancel();
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingDuration = Duration.zero;
      });
    }
  }

  Future<void> _stopAndSendVoiceRecording() async {
    _recordingTimer?.cancel();
    final path = await _audioRecorder.stop();
    final durationMs = _recordingStartedAt != null
        ? DateTime.now().difference(_recordingStartedAt!).inMilliseconds
        : _recordingDuration.inMilliseconds;

    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingDuration = Duration.zero;
      });
    }

    if (path == null) return;
    try {
      final bytes = kIsWeb
          ? await fetchWebBlobBytes(path)
          : await File(path).readAsBytes();
      if (bytes == null || bytes.isEmpty) {
        if (mounted) _showError('Ses kaydı okunamadı.');
        return;
      }
      setState(() => _uploadingMedia = true);
      await widget.chatService.sendEncryptedMedia(
        conversationId: widget.conversationId,
        plainBytes: bytes,
        messageType: 'audio',
        fileName: kIsWeb ? 'sesli_mesaj.webm' : 'sesli_mesaj.m4a',
        mimeType: kIsWeb ? 'audio/webm' : 'audio/mp4',
        durationMs: durationMs,
        replyToId: _replyingTo?.id,
      );
      setState(() => _replyingTo = null);
      _scrollToBottom();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _uploadingMedia = false);
    }
  }

  void _activateReply(ChatMessage msg) {
    if (msg.isDeleted ||
        msg.messageType == 'system' ||
        msg.messageType == 'call') {
      return;
    }
    setState(() {
      _editingMessage = null;
      _replyingTo = msg;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocusNode.requestFocus();
    });
  }

  Future<void> _toggleReaction(ChatMessage msg, String emoji) async {
    HapticFeedback.selectionClick();
    try {
      await widget.chatService.toggleReaction(message: msg, emoji: emoji);
    } catch (e) {
      if (mounted) {
        _showError(e);
      }
    }
  }

  void _openExtendedEmojiPicker(ChatMessage msg) {
    final s = AppStrings.of(context);
    final current = widget.chatService.myReactionFor(msg.id);

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          16 + MediaQuery.of(ctx).padding.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  s.chooseReaction,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Icon(
                    CupertinoIcons.xmark_circle_fill,
                    color: CupertinoColors.systemGrey,
                    size: 24,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _extendedReactionEmojis.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemBuilder: (gCtx, index) {
                final emoji = _extendedReactionEmojis[index];
                final isSelected = current == emoji;
                return GestureDetector(
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(_toggleReaction(msg, emoji));
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: isSelected
                          ? CupertinoColors.systemBlue.withValues(alpha: 0.2)
                          : CupertinoColors.secondarySystemGroupedBackground
                              .resolveFrom(ctx),
                      shape: BoxShape.circle,
                      border: isSelected
                          ? Border.all(
                              color: CupertinoColors.systemBlue,
                              width: 1.5,
                            )
                          : null,
                    ),
                    alignment: Alignment.center,
                    child: Text(emoji, style: const TextStyle(fontSize: 24)),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showReactionsSheet(ChatMessage msg) {
    final reactions = widget.chatService.reactionsFor(msg.id);
    if (reactions.isEmpty) return;

    final s = AppStrings.of(context);
    final conv = _conv;
    final myId = widget.authService.currentProfile?.id ?? '';

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.55,
        ),
        decoration: BoxDecoration(
          color: CupertinoColors.systemGroupedBackground.resolveFrom(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 8),
              child: Row(
                children: [
                  Text(
                    '${s.reactionsTitle} (${reactions.length})',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  HigPointer(
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(32, 32),
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: CupertinoColors.systemGrey,
                        size: 24,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: reactions.length,
                itemBuilder: (lCtx, i) {
                  final r = reactions[i];
                  final isMe = r.userId == myId;
                  UserProfile? profile;
                  if (conv != null) {
                    for (final m in conv.members) {
                      if (m.userId == r.userId) {
                        profile = m.profile;
                        break;
                      }
                    }
                  }
                  final name = isMe
                      ? (widget.authService.currentProfile?.displayName ?? 'Sen')
                      : (profile?.displayName ?? 'Kullanıcı');
                  return HigListTile(
                    leading: HigAvatar(
                      initials: profile?.initials ??
                          (name.isNotEmpty ? name[0].toUpperCase() : '?'),
                      colorHex: profile?.avatarColor ?? '#007AFF',
                      avatarUrl: profile?.avatarUrl,
                      size: 36,
                      liveUserId: r.userId,
                    ),
                    title: Text(isMe ? '$name (Sen)' : name),
                    subtitle: isMe ? Text(s.tapToRemove) : null,
                    trailing: Text(
                      r.emoji,
                      style: const TextStyle(fontSize: 22),
                    ),
                    onTap: isMe
                        ? () {
                            Navigator.of(ctx).pop();
                            unawaited(_toggleReaction(msg, r.emoji));
                          }
                        : null,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onMessageLongPress(ChatMessage msg) {
    if (msg.messageType == 'system' || msg.messageType == 'call') {
      return;
    }
    final s = AppStrings.of(context);
    final conv = _conv;
    final myId = widget.authService.currentProfile?.id ?? '';
    final peer = conv != null && !conv.isGroup ? conv.peerProfile(myId) : null;
    final isDmBlocked = peer != null && widget.chatService.isDmBlocked(peer.id);
    final isOwn = msg.senderId == myId;
    final amIAdmin = conv?.isGroup == true &&
        conv!.members.any((m) => m.userId == myId && m.role == 'admin');
    final myReaction = widget.chatService.myReactionFor(msg.id);
    final myMod = widget.chatService.moderationFor(widget.conversationId);
    final canReact =
        !msg.isDeleted && !(myMod?.isRestricted ?? false) && !isDmBlocked;
    HapticFeedback.mediumImpact();

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canReact)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemBackground
                            .resolveFrom(ctx)
                            .withValues(alpha: 0.96),
                        borderRadius: BorderRadius.circular(28),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x28000000),
                            blurRadius: 16,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ..._quickReactionEmojis.map((emoji) {
                            final selected = myReaction == emoji;
                            return HigHoverSurface(
                              onTap: () {
                                Navigator.of(ctx).pop();
                                unawaited(_toggleReaction(msg, emoji));
                              },
                              width: 40,
                              height: 40,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              shape: BoxShape.circle,
                              selected: selected,
                              selectedColor: CupertinoColors.systemBlue
                                  .withValues(alpha: 0.2),
                              alignment: Alignment.center,
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 25),
                              ),
                            );
                          }),
                          HigHoverSurface(
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _openExtendedEmojiPicker(msg);
                            },
                            width: 36,
                            height: 36,
                            margin: const EdgeInsets.only(left: 4),
                            shape: BoxShape.circle,
                            baseColor: CupertinoColors.tertiarySystemFill
                                .resolveFrom(ctx),
                            child: Icon(
                              CupertinoIcons.plus,
                              size: 20,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(ctx),
                            ),
                          ),
                        ],
                      ),
                    ),
                  CupertinoActionSheet(
                    actions: [
                      if (!msg.isDeleted &&
                          !(myMod?.isRestricted ?? false) &&
                          !isDmBlocked)
                        CupertinoActionSheetAction(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _activateReply(msg);
                          },
                          child: Text(s.reply),
                        ),
                      if (!msg.isDeleted &&
                          (msg.payload?.text ?? '').isNotEmpty)
                        CupertinoActionSheetAction(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: msg.payload!.text),
                            );
                            Navigator.of(ctx).pop();
                          },
                          child: Text(s.copy),
                        ),
                      if (!msg.isDeleted &&
                          isOwn &&
                          msg.messageType == 'text' &&
                          !isDmBlocked)
                        CupertinoActionSheetAction(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            setState(() {
                              _replyingTo = null;
                              _editingMessage = msg;
                              _inputController.text = msg.payload?.text ?? '';
                            });
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _inputFocusNode.requestFocus();
                            });
                          },
                          child: Text(s.edit),
                        ),
                      if (!msg.isDeleted && isOwn && !isDmBlocked)
                        CupertinoActionSheetAction(
                          isDestructiveAction: true,
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            try {
                              await widget.chatService.deleteMessage(msg);
                            } catch (e) {
                              if (mounted) _showError(e);
                            }
                          },
                          child: Text(s.deleteForEveryone),
                        ),
                      if (!msg.isDeleted && !isOwn && amIAdmin)
                        CupertinoActionSheetAction(
                          isDestructiveAction: true,
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            try {
                              await widget.chatService.adminDeleteMessage(msg);
                            } catch (e) {
                              if (mounted) _showError(e);
                            }
                          },
                          child: Text('${s.deleteForEveryone} (${s.adminBadge})'),
                        ),
                      CupertinoActionSheetAction(
                        isDestructiveAction: true,
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          unawaited(_deleteMessageForMeWithUndo(msg));
                        },
                        child: Text(s.deleteForMe),
                      ),
                    ],
                    cancelButton: CupertinoActionSheetAction(
                      isDefaultAction: true,
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(s.cancel),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _deleteMessageForMeWithUndo(ChatMessage msg) async {
    try {
      await widget.chatService.deleteMessageForMe(msg);
      if (!mounted) return;
      _undoHideTimer?.cancel();
      setState(() => _recentlyHiddenMessage = msg);
      _undoHideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _recentlyHiddenMessage = null);
      });
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  Future<void> _undoDeleteForMe() async {
    final msg = _recentlyHiddenMessage;
    if (msg == null) return;
    _undoHideTimer?.cancel();
    setState(() => _recentlyHiddenMessage = null);
    try {
      await widget.chatService.restoreMessageForMe(msg);
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  void _showDesktopMessageMenu(ChatMessage msg, Offset globalPosition) {
    if (msg.messageType == 'system' || msg.messageType == 'call') {
      return;
    }
    final s = AppStrings.of(context);
    final conv = _conv;
    final myId = widget.authService.currentProfile?.id ?? '';
    final peer = conv != null && !conv.isGroup ? conv.peerProfile(myId) : null;
    final isDmBlocked = peer != null && widget.chatService.isDmBlocked(peer.id);
    final isOwn = msg.senderId == myId;
    final amIAdmin = conv?.isGroup == true &&
        conv!.members.any((m) => m.userId == myId && m.role == 'admin');
    final myReaction = widget.chatService.myReactionFor(msg.id);
    final myMod = widget.chatService.moderationFor(widget.conversationId);
    final canReact =
        !msg.isDeleted && !(myMod?.isRestricted ?? false) && !isDmBlocked;

    final actions = <HigContextMenuAction>[
      if (!msg.isDeleted && !(myMod?.isRestricted ?? false) && !isDmBlocked)
        HigContextMenuAction(
          label: s.reply,
          icon: CupertinoIcons.reply,
          onPressed: () => _activateReply(msg),
        ),
      if (!msg.isDeleted && (msg.payload?.text ?? '').isNotEmpty)
        HigContextMenuAction(
          label: s.copy,
          icon: CupertinoIcons.doc_on_doc,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: msg.payload!.text));
          },
        ),
      if (!msg.isDeleted && isOwn && msg.messageType == 'text' && !isDmBlocked)
        HigContextMenuAction(
          label: s.edit,
          icon: CupertinoIcons.pencil,
          onPressed: () {
            setState(() {
              _replyingTo = null;
              _editingMessage = msg;
              _inputController.text = msg.payload?.text ?? '';
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _inputFocusNode.requestFocus();
            });
          },
        ),
      if (!msg.isDeleted && isOwn && !isDmBlocked)
        HigContextMenuAction(
          label: s.deleteForEveryone,
          icon: CupertinoIcons.trash,
          isDestructive: true,
          onPressed: () async {
            try {
              await widget.chatService.deleteMessage(msg);
            } catch (e) {
              if (mounted) _showError(e);
            }
          },
        ),
      if (!msg.isDeleted && !isOwn && amIAdmin)
        HigContextMenuAction(
          label: '${s.deleteForEveryone} (${s.adminBadge})',
          icon: CupertinoIcons.trash_fill,
          isDestructive: true,
          onPressed: () async {
            try {
              await widget.chatService.adminDeleteMessage(msg);
            } catch (e) {
              if (mounted) _showError(e);
            }
          },
        ),
      HigContextMenuAction(
        label: s.deleteForMe,
        icon: CupertinoIcons.eye_slash,
        isDestructive: true,
        onPressed: () => unawaited(_deleteMessageForMeWithUndo(msg)),
      ),
    ];

    showHigCursorMenu(
      context: context,
      position: globalPosition,
      actions: actions,
      headerBuilder: !canReact
          ? null
          : (menuCtx) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: CupertinoColors.secondarySystemGroupedBackground
                      .resolveFrom(menuCtx)
                      .withValues(alpha: 0.97),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: CupertinoColors.separator.resolveFrom(menuCtx),
                    width: 0.5,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x28000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ..._quickReactionEmojis.take(5).map((emoji) {
                      final selected = myReaction == emoji;
                      return HigHoverSurface(
                        onTap: () {
                          Navigator.of(menuCtx).pop();
                          unawaited(_toggleReaction(msg, emoji));
                        },
                        width: 34,
                        height: 34,
                        shape: BoxShape.circle,
                        selected: selected,
                        selectedColor:
                            CupertinoColors.systemBlue.withValues(alpha: 0.2),
                        alignment: Alignment.center,
                        child: Text(
                          emoji,
                          style: const TextStyle(
                            fontSize: 19,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      );
                    }),
                    HigHoverSurface(
                      onTap: () {
                        Navigator.of(menuCtx).pop();
                        _openExtendedEmojiPicker(msg);
                      },
                      width: 32,
                      height: 32,
                      shape: BoxShape.circle,
                      baseColor:
                          CupertinoColors.tertiarySystemFill.resolveFrom(menuCtx),
                      child: Icon(
                        CupertinoIcons.plus,
                        size: 16,
                        color:
                            CupertinoColors.secondaryLabel.resolveFrom(menuCtx),
                      ),
                    ),
                  ],
                ),
              ),
    );
  }

  String _formatRemaining(Duration d) {
    if (d <= Duration.zero) return '0sn';
    final hours = d.inHours;
    final mins = d.inMinutes % 60;
    final secs = d.inSeconds % 60;
    if (hours > 0) return '${hours}sa ${mins}dk ${secs}sn';
    if (mins > 0) return '${mins}dk ${secs}sn';
    return '${secs}sn';
  }

  void _showPenaltyDialog(ModerationPenaltyResult res) {
    String title;
    String body;
    final durationStr = res.durationMinutes >= 60
        ? '${res.durationMinutes ~/ 60} saat'
        : '${res.durationMinutes} dakika';

    switch (res.action) {
      case 'mute':
        title = 'Susturuldunuz';
        body =
            'Mesajınızdaki küfür ### ile sansürlendi. Tekrarlanan ihlal (#${res.violationCount}) nedeniyle $durationStr susturma uygulandı.';
        break;
      case 'ban':
        title = 'Geçici Ban Aldınız';
        body =
            'Mesajınızdaki küfür ### ile sansürlendi. Tekrarlanan ihlaller (#${res.violationCount}) nedeniyle gruptan $durationStr geçici ban aldınız.';
        break;
      case 'admin_filtered':
        title = 'Küfür Sansürlendi';
        body = 'Grup küfür filtresi aktif olduğu için mesajınız ### ile gizlendi.';
        break;
      default:
        title = 'Küfür Uyarısı (1. İhlal)';
        body =
            'Mesajınızdaki küfür ### ile sansürlendi. Tekrar etmeniz halinde 1 saatten başlayarak artan susturma ve ban uygulanacaktır.';
    }

    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(body),
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppStrings.of(ctx).ok),
          ),
        ],
      ),
    );
  }

  void _showError(Object error) {
    showFriendlyErrorDialog(context, error);
  }

  String _senderName(ConversationItem? conv, String senderId) {
    if (conv == null) return '';
    for (final m in conv.members) {
      if (m.userId == senderId && m.profile != null) {
        return m.profile!.displayName;
      }
    }
    return '';
  }

  String? _typingLabel(ConversationItem? conv, Set<String> typingIds) {
    if (conv == null || !conv.isGroup || typingIds.isEmpty) return null;
    final names = typingIds
        .map((uid) => _senderName(conv, uid))
        .where((n) => n.isNotEmpty)
        .toList();
    if (names.isEmpty) return null;
    if (names.length == 1) return names.first;
    if (names.length == 2) return '${names[0]}, ${names[1]}';
    return '${names[0]} +${names.length - 1}';
  }

  Future<void> _unblockPeer(UserProfile peer) async {
    try {
      await widget.chatService.unblockUser(peer.id);
    } catch (e) {
      if (!mounted) return;
      showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Hata'),
          content: Text(
            ChatService.formatBlockError(e, fallback: 'Engel kaldırılamadı.'),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Tamam'),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildDmBlockedBanner(
    BuildContext context, {
    required UserProfile peer,
    required bool blockedMe,
    required bool iBlocked,
  }) {
    final text = blockedMe
        ? 'Bu kişi sizi engelledi, boşuna yazıp da zamanınızı harcamayın diye bunu size söylüyoruz.'
        : 'Bu kişiyi engellediniz.';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                CupertinoIcons.nosign,
                color: CupertinoColors.systemRed,
                size: 18,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
              ),
            ],
          ),
          if (iBlocked) ...[
            const SizedBox(height: 6),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: const Size(0, 30),
              color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
              borderRadius: BorderRadius.circular(16),
              onPressed: () => _unblockPeer(peer),
              child: const Text(
                'Engeli Kaldır',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.systemBlue,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final conv = _conv;
    final myId = widget.authService.currentProfile?.id ?? '';
    final messages = widget.chatService.messagesFor(widget.conversationId);
    final typingIds = widget.chatService.typingUsersFor(widget.conversationId);

    final title = conv?.displayTitle(myId) ?? s.tabChats;
    final subtitle = typingIds.isNotEmpty
        ? s.typingText
        : (conv?.isGroup == true
            ? '${conv!.members.length} ${s.membersCount}'
            : (conv?.peerProfile(myId)?.handleWithTag ?? ''));

    final msgById = {for (final m in messages) m.id: m};
    final hasText = _inputController.text.trim().isNotEmpty;
    final myMod = widget.chatService.moderationFor(widget.conversationId);
    final isBanned = myMod?.isBanned ?? false;
    final isMuted = myMod?.isMuted ?? false;
    final peer = conv != null && !conv.isGroup ? conv.peerProfile(myId) : null;
    final iBlocked = peer != null && widget.chatService.isBlockedByMe(peer.id);
    final blockedMe = peer != null && widget.chatService.hasBlockedMe(peer.id);
    final isDmBlocked = iBlocked || blockedMe;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        automaticallyImplyLeading: !widget.embedded,
        middle: HigHoverSurface(
          onTap: () {
            Navigator.of(context).push(
              CupertinoPageRoute(
                builder: (_) => ChatInfoScreen(
                  conversationId: widget.conversationId,
                  authService: widget.authService,
                  chatService: widget.chatService,
                  callService: widget.callService,
                ),
              ),
            );
          },
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          borderRadius: BorderRadius.circular(12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (conv != null) ...[
                HigAvatar(
                  initials: conv.displayInitials(myId),
                  colorHex: conv.displayColor(myId),
                  avatarUrl: conv.displayAvatarUrl(myId),
                  size: 30,
                  isGroup: conv.isGroup,
                  liveUserId: conv.isGroup ? null : conv.peerProfile(myId)?.id,
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (peer?.isModerator == true) ...[
                          const SizedBox(width: 6),
                          const ModBadge(fontSize: 10),
                        ],
                      ],
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                        color: typingIds.isNotEmpty
                            ? CupertinoColors.systemBlue
                            : CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HigPointer(
              enabled: !isBanned && !isDmBlocked,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(36, 36),
                onPressed: (isBanned || isDmBlocked)
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        widget.callService.startCall(
                          conversationId: widget.conversationId,
                          isVideo: false,
                        );
                      },
                child: const Icon(CupertinoIcons.phone, size: 22),
              ),
            ),
            HigPointer(
              enabled:
                  !isBanned && !isDmBlocked && widget.callService.hasCamera,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(36, 36),
                onPressed:
                    (isBanned || isDmBlocked || !widget.callService.hasCamera)
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            widget.callService.startCall(
                              conversationId: widget.conversationId,
                              isVideo: true,
                            );
                          },
                child: const Icon(CupertinoIcons.video_camera, size: 26),
              ),
            ),
          ],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            if (widget.callService.activeCallForConversation(
                  widget.conversationId,
                ) !=
                null)
              Builder(
                builder: (context) {
                  final ongoing = widget.callService.activeCallForConversation(
                    widget.conversationId,
                  )!;
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    color: CupertinoColors.systemGreen.withValues(alpha: 0.16),
                    child: Row(
                      children: [
                        Icon(
                          ongoing.isVideo
                              ? CupertinoIcons.video_camera_solid
                              : CupertinoIcons.phone_fill,
                          color: CupertinoColors.systemGreen,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.isTr
                                ? 'Devam eden arama (${ongoing.participantIds.length} kişi)'
                                : 'Ongoing call (${ongoing.participantIds.length} people)',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemGreen,
                            ),
                          ),
                        ),
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          minimumSize: const Size(44, 30),
                          color: CupertinoColors.systemGreen,
                          borderRadius: BorderRadius.circular(14),
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            widget.callService.joinExistingCall(ongoing);
                          },
                          child: Text(
                            s.isTr ? 'Katıl' : 'Join',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            if (_uploadingMedia)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
                color: CupertinoColors.systemBlue.withValues(alpha: 0.12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CupertinoActivityIndicator(radius: 8),
                    const SizedBox(width: 8),
                    Text(
                      s.uploadingEncrypting,
                      style: const TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.systemBlue,
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: isBanned
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              CupertinoIcons.hand_raised_fill,
                              size: 56,
                              color: CupertinoColors.systemRed,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              s.isTr
                                  ? 'Geçici Olarak Banlandınız'
                                  : 'Temporarily Banned',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              s.isTr
                                  ? 'Grup küfür filtresini ${myMod?.violationCount ?? 0} kez ihlal ettiğiniz için bu gruba erişiminiz geçici olarak kısıtlandı.'
                                  : 'Access to this group is temporarily restricted after ${myMod?.violationCount ?? 0} profanity filter violations.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: CupertinoColors.systemRed
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                s.isTr
                                    ? 'Kalan süre: ${_formatRemaining(myMod?.remainingBan ?? Duration.zero)}'
                                    : 'Time left: ${_formatRemaining(myMod?.remainingBan ?? Duration.zero)}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: CupertinoColors.systemRed,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : (_loadingMessages
                      ? const Center(child: CupertinoActivityIndicator())
                      : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      itemCount: messages.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(24, 6, 24, 14),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: CupertinoColors.systemYellow
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    CupertinoIcons.lock_fill,
                                    size: 14,
                                    color: CupertinoColors.systemOrange,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      s.e2eeBanner,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: CupertinoColors.secondaryLabel
                                            .resolveFrom(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        final msg = messages[index - 1];
                        final isOutgoing = msg.senderId == myId;
                        final deliveryStatus = (isOutgoing &&
                                conv != null &&
                                !msg.isDeleted &&
                                msg.messageType != 'system' &&
                                msg.messageType != 'call')
                            ? conv.deliveryStatusFor(msg, myId)
                            : null;
                        return MessageBubble(
                          key: ValueKey(msg.id),
                          message: msg,
                          repliedMessage: msg.replyToId != null
                              ? msgById[msg.replyToId]
                              : null,
                          senderName: _senderName(conv, msg.senderId),
                          showSenderName: conv?.isGroup == true,
                          isOutgoing: isOutgoing,
                          chatService: widget.chatService,
                          reactions: widget.chatService.reactionsFor(msg.id),
                          myUserId: myId,
                          deliveryStatus: deliveryStatus,
                          onLongPress: () => _onMessageLongPress(msg),
                          onSecondaryTapPosition: (pos) =>
                              _showDesktopMessageMenu(msg, pos),
                          onSwipeReply: (isMuted || isBanned || isDmBlocked)
                              ? null
                              : () => _activateReply(msg),
                          onReactionsTap: () => _showReactionsSheet(msg),
                          onDoubleTapHeart: (isMuted ||
                                  isBanned ||
                                  isDmBlocked ||
                                  msg.isDeleted ||
                                  msg.messageType == 'system' ||
                                  msg.messageType == 'call')
                              ? null
                              : () => unawaited(_toggleReaction(msg, '❤️')),
                        );
                      },
                    )),
            ),
            if (!isBanned && !isDmBlocked && typingIds.isNotEmpty)
              TypingIndicatorBubble(
                typingLabel: _typingLabel(conv, typingIds),
              ),
            if (_recentlyHiddenMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const CupertinoDynamicColor.withBrightness(
                          color: Color(0xFFF2F2F7),
                          darkColor: Color(0xFF2C2C2E),
                        ).resolveFrom(context),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: CupertinoColors.separator.resolveFrom(context),
                          width: 0.6,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1A000000),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              s.deletedForMeToast,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: CupertinoColors.systemBlue
                                    .resolveFrom(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            width: 0.6,
                            height: 16,
                            color:
                                CupertinoColors.separator.resolveFrom(context),
                          ),
                          const SizedBox(width: 6),
                          HigHoverSurface(
                            onTap: _undoDeleteForMe,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            child: Text(
                              s.undo,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: CupertinoColors.systemBlue
                                    .resolveFrom(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_mentionQuery != null && conv != null && conv.isGroup) ...[
              Builder(
                builder: (context) {
                  final q = _mentionQuery!;
                  final matches = _matchingMentionMembers(conv, myId, q);
                  final showEveryone = q.isEmpty ||
                      'herkes'.startsWith(q) ||
                      'everyone'.startsWith(q);
                  if (!showEveryone && matches.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Container(
                    constraints: const BoxConstraints(maxHeight: 196),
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
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        if (showEveryone)
                          HigListTile(
                            leading: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: CupertinoColors.systemBlue
                                    .withValues(alpha: 0.16),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                '@',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: CupertinoColors.systemBlue,
                                ),
                              ),
                            ),
                            title: const Text(
                              '@herkes',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: const Text(
                              'Tüm grup üyelerini etiketle (sessizde bile uyarır)',
                              style: TextStyle(fontSize: 12),
                            ),
                            onTap: () => _insertMention('herkes'),
                          ),
                        ...matches.map((m) {
                          final p = m.profile!;
                          return HigListTile(
                            leading: HigAvatar(
                              initials: p.initials,
                              colorHex: p.avatarColor,
                              avatarUrl: p.avatarUrl,
                              size: 32,
                              liveUserId: p.id,
                            ),
                            title: Text(
                              p.displayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              '@${p.username}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onTap: () => _insertMention(p.username),
                          );
                        }),
                      ],
                    ),
                  );
                },
              ),
            ],
            if (!isDmBlocked && (_replyingTo != null || _editingMessage != null))
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: CupertinoColors.secondarySystemBackground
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
                    Icon(
                      _editingMessage != null
                          ? CupertinoIcons.pencil
                          : CupertinoIcons.reply,
                      size: 18,
                      color: CupertinoColors.systemBlue,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _editingMessage != null
                                ? s.editingMessage
                                : s.replyingTo,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemBlue,
                            ),
                          ),
                          Text(
                            (_editingMessage ?? _replyingTo)?.payload?.text ??
                                (_editingMessage ?? _replyingTo)?.messageType ??
                                '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(32, 32),
                      onPressed: () {
                        setState(() {
                          _replyingTo = null;
                          _editingMessage = null;
                        });
                      },
                      child: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 20,
                        color: CupertinoColors.systemGrey,
                      ),
                    ),
                  ],
                ),
              ),
            if (!isBanned)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemBackground.resolveFrom(context),
                  border: Border(
                    top: BorderSide(
                      color: CupertinoColors.separator.resolveFrom(context),
                      width: 0.5,
                    ),
                  ),
                ),
                child: isDmBlocked
                    ? _buildDmBlockedBanner(
                        context,
                        peer: peer,
                        blockedMe: blockedMe,
                        iBlocked: iBlocked,
                      )
                    : (isMuted
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              CupertinoIcons.speaker_slash_fill,
                              color: CupertinoColors.systemOrange,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                s.isTr
                                    ? 'Susturuldunuz · Kalan süre: ${_formatRemaining(myMod?.remainingMute ?? Duration.zero)}'
                                    : 'Muted · Time left: ${_formatRemaining(myMod?.remainingMute ?? Duration.zero)}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: CupertinoColors.systemOrange,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : (_isRecording
                  ? Row(
                      children: [
                        CupertinoButton(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          onPressed: _cancelVoiceRecording,
                          child: Text(
                            s.cancel,
                            style: const TextStyle(
                              color: CupertinoColors.systemRed,
                            ),
                          ),
                        ),
                        const Icon(
                          CupertinoIcons.mic_fill,
                          color: CupertinoColors.systemRed,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${s.recordingAudio} ${_recordingDuration.inMinutes.toString().padLeft(2, '0')}:${(_recordingDuration.inSeconds % 60).toString().padLeft(2, '0')}',
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(38, 38),
                          onPressed: _stopAndSendVoiceRecording,
                          child: const Icon(
                            CupertinoIcons.arrow_up_circle_fill,
                            size: 34,
                            color: CupertinoColors.systemBlue,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        HigPointer(
                          child: CupertinoButton(
                            padding: const EdgeInsets.all(6),
                            minimumSize: const Size(38, 38),
                            onPressed: _openAttachmentSheet,
                            child: const Icon(
                              CupertinoIcons.plus_circle_fill,
                              size: 28,
                              color: CupertinoColors.systemBlue,
                            ),
                          ),
                        ),
                        Expanded(
                          child: CupertinoTextField(
                            controller: _inputController,
                            focusNode: _inputFocusNode,
                            placeholder: s.messagePlaceholder,
                            minLines: 1,
                            maxLines: 5,
                            onChanged: _onTextChanged,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: CupertinoColors.secondarySystemBackground
                                  .resolveFrom(context),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: CupertinoColors.separator
                                    .resolveFrom(context),
                                width: 0.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (hasText)
                          HigPointer(
                            enabled: !_sending,
                            child: CupertinoButton(
                              padding: const EdgeInsets.all(4),
                              minimumSize: const Size(38, 38),
                              onPressed: _sending ? null : _sendText,
                              child: _sending
                                  ? const CupertinoActivityIndicator()
                                  : const Icon(
                                      CupertinoIcons.arrow_up_circle_fill,
                                      size: 34,
                                      color: CupertinoColors.systemBlue,
                                    ),
                            ),
                          )
                        else
                          HigPointer(
                            child: CupertinoButton(
                              padding: const EdgeInsets.all(6),
                              minimumSize: const Size(38, 38),
                              onPressed: _startVoiceRecording,
                              child: const Icon(
                                CupertinoIcons.mic_circle_fill,
                                size: 32,
                                color: CupertinoColors.systemBlue,
                              ),
                            ),
                          ),
                      ],
                    ))),
              ),
          ],
        ),
      ),
    );
  }
}
