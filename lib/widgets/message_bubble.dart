import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/chat_service.dart';
import '../services/web_bridge.dart';
import '../theme/hig_theme.dart';
import 'hig_hover.dart';
import 'voice_note_player.dart';

/// Displays message delivery/read state using flat 2D circles:
/// - sent: hollow gray circle
/// - delivered: filled gray circle
/// - read: flat filled 2D green circle
class DeliveryStatusDot extends StatelessWidget {
  final MessageDeliveryStatus status;
  final bool onBlueBubble;
  final double size;

  const DeliveryStatusDot({
    super.key,
    required this.status,
    this.onBlueBubble = true,
    this.size = 10,
  });

  @override
  Widget build(BuildContext context) {
    switch (status) {
      case MessageDeliveryStatus.sent:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: onBlueBubble
                  ? const Color(0xFFE5E5EA)
                  : CupertinoColors.systemGrey.resolveFrom(context),
              width: 1.5,
            ),
          ),
        );
      case MessageDeliveryStatus.delivered:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: onBlueBubble
                ? const Color(0xFFD1D1D6)
                : CupertinoColors.systemGrey.resolveFrom(context),
            border: onBlueBubble
                ? Border.all(color: const Color(0x33000000), width: 0.6)
                : null,
          ),
        );
      case MessageDeliveryStatus.read:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF34C759),
            border: onBlueBubble
                ? Border.all(color: const Color(0xD9FFFFFF), width: 0.9)
                : null,
          ),
        );
    }
  }
}

class MessageBubble extends StatefulWidget {
  final ChatMessage message;
  final ChatMessage? repliedMessage;
  final String senderName;
  final bool showSenderName;
  final bool isOutgoing;
  final ChatService chatService;
  final List<MessageReaction> reactions;
  final String myUserId;
  final MessageDeliveryStatus? deliveryStatus;
  final VoidCallback onLongPress;
  final ValueChanged<Offset>? onSecondaryTapPosition;
  final VoidCallback? onSwipeReply;
  final VoidCallback? onReactionsTap;

  /// Sanitizes an untrusted attachment file name against path traversal and control chars.
  static String sanitizeFileName(String? rawName) {
    var cleaned = (rawName ?? '')
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
        .replaceAll(RegExp(r'[/\\]'), '_')
        .trim();
    cleaned = cleaned.replaceAll('..', '_');
    cleaned = cleaned.replaceFirst(RegExp(r'^[._]+$'), '');
    cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '');
    if (cleaned.isEmpty) return 'dosya';
    if (cleaned.length > 120) {
      cleaned = cleaned.substring(0, 120);
    }
    return cleaned;
  }

  const MessageBubble({
    super.key,
    required this.message,
    required this.repliedMessage,
    required this.senderName,
    required this.showSenderName,
    required this.isOutgoing,
    required this.chatService,
    this.reactions = const [],
    this.myUserId = '',
    this.deliveryStatus,
    required this.onLongPress,
    this.onSecondaryTapPosition,
    this.onSwipeReply,
    this.onReactionsTap,
  });

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble>
    with SingleTickerProviderStateMixin {
  static const double _swipeThreshold = 52.0;
  static const double _maxSwipeOffset = 76.0;

  Uint8List? _imageBytes;
  bool _loadingImage = false;
  bool _nsfwRevealed = false;
  bool _savingFile = false;
  String? _savedInfo;

  late final AnimationController _resetController;
  double _dragOffset = 0.0;
  double _resetStartOffset = 0.0;
  bool _swipeTriggered = false;

  @override
  void initState() {
    super.initState();
    _resetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )..addListener(() {
        final t = Curves.easeOut.transform(_resetController.value);
        setState(() {
          _dragOffset = _resetStartOffset * (1.0 - t);
        });
      });
    if (!widget.message.isDeleted &&
        widget.message.messageType == 'image' &&
        widget.message.payload?.storagePath != null) {
      _loadImage();
    }
  }

  @override
  void dispose() {
    _resetController.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final dx = details.delta.dx;
    final dampened = _dragOffset >= _swipeThreshold && dx > 0 ? dx * 0.35 : dx;
    final next = (_dragOffset + dampened).clamp(0.0, _maxSwipeOffset);
    if (next >= _swipeThreshold && !_swipeTriggered) {
      _swipeTriggered = true;
      HapticFeedback.mediumImpact();
    } else if (next < _swipeThreshold) {
      _swipeTriggered = false;
    }
    setState(() => _dragOffset = next);
  }

  void _finishSwipe() {
    final shouldReply = _dragOffset >= _swipeThreshold;
    _resetStartOffset = _dragOffset;
    if (_resetStartOffset > 0) {
      _resetController.forward(from: 0);
    }
    if (shouldReply) {
      widget.onSwipeReply?.call();
    }
  }

  Future<void> _loadImage() async {
    final payload = widget.message.payload;
    if (payload == null) return;
    setState(() => _loadingImage = true);
    try {
      final bytes = await widget.chatService.downloadAndDecryptMedia(payload);
      if (mounted) setState(() => _imageBytes = bytes);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingImage = false);
    }
  }

  Future<void> _downloadAndSaveFile() async {
    final payload = widget.message.payload;
    if (payload == null || _savingFile) return;
    setState(() {
      _savingFile = true;
      _savedInfo = null;
    });
    try {
      final bytes = await widget.chatService.downloadAndDecryptMedia(payload);
      final safeName = MessageBubble.sanitizeFileName(payload.fileName);
      if (kIsWeb) {
        final ok = await downloadWebBytes(
          bytes: bytes,
          fileName: safeName,
          mimeType: payload.mimeType ?? 'application/octet-stream',
        );
        if (mounted) {
          setState(() => _savedInfo = ok
              ? 'İndirme başlatıldı: $safeName'
              : 'Tarayıcı indirmesi başlatılamadı.');
        }
        return;
      }
      Directory targetDir;
      String friendlyLocation;

      if (Platform.isAndroid) {
        final publicDownloads = Directory('/storage/emulated/0/Download/EkipChat');
        try {
          await publicDownloads.create(recursive: true);
          targetDir = publicDownloads;
          friendlyLocation = 'İndirilenler / EkipChat';
        } catch (_) {
          final extDir = await getDownloadsDirectory() ??
              await getApplicationDocumentsDirectory();
          targetDir = Directory('${extDir.path}/EkipChat');
          await targetDir.create(recursive: true);
          friendlyLocation = targetDir.path;
        }
      } else {
        final docs = await getApplicationDocumentsDirectory();
        targetDir = docs;
        friendlyLocation = 'Dosyalar → iPhone\'umda → EkipChat';
      }

      var outFile = File('${targetDir.path}/$safeName');
      if (await outFile.exists()) {
        final stamp = DateTime.now().millisecondsSinceEpoch;
        outFile = File('${targetDir.path}/${stamp}_$safeName');
      }
      await outFile.writeAsBytes(bytes, flush: true);
      if (mounted) {
        setState(() => _savedInfo = 'Kaydedildi ($friendlyLocation): $safeName');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _savedInfo = 'İndirme hatası: $e');
      }
    } finally {
      if (mounted) setState(() => _savingFile = false);
    }
  }

  bool _isAudioFile(DecryptedPayload payload) {
    final mime = (payload.mimeType ?? '').toLowerCase();
    if (mime.startsWith('audio/')) return true;
    final name = (payload.fileName ?? '').toLowerCase();
    return const [
      '.mp3',
      '.wav',
      '.m4a',
      '.aac',
      '.ogg',
      '.flac',
      '.opus',
      '.caf',
    ].any(name.endsWith);
  }

  void _openFullImage() {
    final bytes = _imageBytes;
    if (bytes == null) return;
    Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => CupertinoPageScaffold(
          backgroundColor: CupertinoColors.black,
          navigationBar: CupertinoNavigationBar(
            backgroundColor: const Color(0xAA000000),
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                AppStrings.of(ctx).close,
                style: const TextStyle(color: CupertinoColors.white),
              ),
            ),
            middle: Text(
              widget.senderName,
              style: const TextStyle(color: CupertinoColors.white),
            ),
          ),
          child: SafeArea(
            child: Center(
              child: InteractiveViewer(
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final msg = widget.message;

    if (msg.messageType == 'system' || msg.messageType == 'call') {
      final isCall = msg.messageType == 'call';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isCall) ...[
                  Icon(
                    msg.payload?.callIsVideo == true
                        ? CupertinoIcons.video_camera_solid
                        : CupertinoIcons.phone_fill,
                    size: 13,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    msg.payload?.text ?? s.encryptedMessagePreview,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final bubbleColor = widget.isOutgoing
        ? HigTheme.outgoingBubbleColor(context)
        : HigTheme.incomingBubbleColor(context);
    final textColor = widget.isOutgoing
        ? CupertinoColors.white
        : CupertinoColors.label.resolveFrom(context);
    final metaColor = widget.isOutgoing
        ? CupertinoColors.white.withValues(alpha: 0.78)
        : CupertinoColors.secondaryLabel.resolveFrom(context);

    final timeStr = DateFormat.Hm().format(msg.createdAt.toLocal());
    final canSwipeReply = !msg.isDeleted && widget.onSwipeReply != null;
    final swipeProgress = (_dragOffset / _swipeThreshold).clamp(0.0, 1.0);

    final bubbleCard = Container(
      margin: EdgeInsets.only(
        left: 12,
        right: 12,
        top: 3,
        bottom: (!msg.isDeleted && widget.reactions.isNotEmpty) ? 1 : 3,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.76,
      ),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(widget.isOutgoing ? 18 : 5),
          bottomRight: Radius.circular(widget.isOutgoing ? 5 : 18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
              if (widget.showSenderName && !widget.isOutgoing) ...[
                Text(
                  widget.senderName,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.systemBlue,
                  ),
                ),
                const SizedBox(height: 3),
              ],
              if (widget.repliedMessage != null && !msg.isDeleted) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: widget.isOutgoing
                        ? CupertinoColors.white.withValues(alpha: 0.16)
                        : CupertinoColors.systemGrey5.resolveFrom(context),
                    borderRadius: BorderRadius.circular(8),
                    border: Border(
                      left: BorderSide(
                        color: widget.isOutgoing
                            ? CupertinoColors.white
                            : CupertinoColors.systemBlue,
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text(
                    widget.repliedMessage!.isDeleted
                        ? (widget.repliedMessage!.deletedByAdmin
                            ? s.deletedByAdminMessage
                            : s.deletedMessage)
                        : (widget.repliedMessage!.payload?.text.isNotEmpty ==
                                true
                            ? widget.repliedMessage!.payload!.text
                            : widget.repliedMessage!.messageType),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: textColor.withValues(alpha: 0.85),
                    ),
                  ),
                ),
              ],
              if (msg.isDeleted)
                Text(
                  msg.deletedByAdmin
                      ? s.deletedByAdminMessage
                      : s.deletedMessage,
                  style: TextStyle(
                    fontSize: 15,
                    fontStyle: FontStyle.italic,
                    color: metaColor,
                  ),
                )
              else if (msg.decryptionFailed)
                Text(
                  s.decryptionError,
                  style: TextStyle(
                    fontSize: 14,
                    fontStyle: FontStyle.italic,
                    color: metaColor,
                  ),
                )
              else ...[
                if (msg.messageType == 'image') ...[
                  if (_loadingImage)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: CupertinoActivityIndicator(),
                    )
                  else if (_imageBytes != null)
                    if (msg.payload?.isNsfw == true && !_nsfwRevealed)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 220,
                          height: 220,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ImageFiltered(
                                imageFilter: ui.ImageFilter.blur(
                                  sigmaX: 22,
                                  sigmaY: 22,
                                ),
                                child: Image.memory(
                                  _imageBytes!,
                                  width: 220,
                                  height: 220,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Container(
                                color: const Color(0x99000000),
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      CupertinoIcons.eye_slash_fill,
                                      size: 26,
                                      color: CupertinoColors.white,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      s.nsfwBlurWarning,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: CupertinoColors.white,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.25,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    HigPointer(
                                      child: CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 6,
                                        ),
                                        minimumSize: Size.zero,
                                        color: const Color(0x40FFFFFF),
                                        borderRadius:
                                            BorderRadius.circular(14),
                                        onPressed: () {
                                          setState(() => _nsfwRevealed = true);
                                        },
                                        child: Text(
                                          s.nsfwShowImage,
                                          style: const TextStyle(
                                            color: CupertinoColors.white,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Stack(
                        children: [
                          HigPointer(
                            child: GestureDetector(
                              onTap: _openFullImage,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.memory(
                                  _imageBytes!,
                                  width: 220,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                          if (msg.payload?.isNsfw == true)
                            Positioned(
                              top: 6,
                              right: 6,
                              child: HigPointer(
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() => _nsfwRevealed = false);
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xAA000000),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      s.nsfwHideImage,
                                      style: const TextStyle(
                                        color: CupertinoColors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      )
                  else
                    HigPointer(
                      child: CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: _loadImage,
                        child: Text(
                          s.downloadingDecrypting,
                          style: TextStyle(color: textColor, fontSize: 14),
                        ),
                      ),
                    ),
                  if ((msg.payload?.text ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      msg.payload!.text,
                      style: TextStyle(fontSize: 16, color: textColor),
                    ),
                  ],
                ] else if ((msg.messageType == 'audio' ||
                        (msg.messageType == 'file' &&
                            msg.payload != null &&
                            _isAudioFile(msg.payload!))) &&
                    msg.payload != null) ...[
                  VoiceNotePlayer(
                    payload: msg.payload!,
                    chatService: widget.chatService,
                    isOutgoing: widget.isOutgoing,
                    title: (msg.payload!.fileName != null &&
                            msg.payload!.fileName != 'sesli_mesaj.m4a')
                        ? msg.payload!.fileName
                        : null,
                    onSavePressed: _downloadAndSaveFile,
                  ),
                  if (_savedInfo != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _savedInfo!,
                      style: TextStyle(fontSize: 11, color: metaColor),
                    ),
                  ],
                ] else if (msg.messageType == 'file' && msg.payload != null) ...[
                  HigPointer(
                    child: GestureDetector(
                      onTap: _downloadAndSaveFile,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: textColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: _savingFile
                                ? CupertinoActivityIndicator(color: textColor)
                                : Icon(
                                    CupertinoIcons.doc_fill,
                                    color: textColor,
                                    size: 20,
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  msg.payload!.fileName ?? s.filePreview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: textColor,
                                  ),
                                ),
                                Text(
                                  _formatBytes(msg.payload!.fileSize ?? 0),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: metaColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_savedInfo != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _savedInfo!,
                      style: TextStyle(fontSize: 11, color: metaColor),
                    ),
                  ],
                ] else
                  _buildMessageText(
                    context,
                    msg.payload?.text ?? '',
                    textColor,
                  ),
              ],
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (msg.editedAt != null && !msg.isDeleted) ...[
                    Text(
                      '${s.editedTag} · ',
                      style: TextStyle(fontSize: 11, color: metaColor),
                    ),
                  ],
                  if (!msg.isDeleted && !msg.decryptionFailed) ...[
                    if (msg.signatureVerified) ...[
                      Icon(
                        CupertinoIcons.lock_fill,
                        size: 10,
                        color: metaColor,
                      ),
                      const SizedBox(width: 3),
                    ] else ...[
                      Icon(
                        CupertinoIcons.exclamationmark_triangle_fill,
                        size: 11,
                        color: widget.isOutgoing
                            ? CupertinoColors.systemYellow
                            : CupertinoColors.systemRed,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '${s.signatureUnverified} · ',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: widget.isOutgoing
                              ? CupertinoColors.systemYellow
                              : CupertinoColors.systemRed,
                        ),
                      ),
                    ],
                  ],
                  Text(
                    timeStr,
                    style: TextStyle(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: metaColor,
                    ),
                  ),
                  if (widget.isOutgoing &&
                      !msg.isDeleted &&
                      widget.deliveryStatus != null) ...[
                    const SizedBox(width: 5),
                    DeliveryStatusDot(
                      status: widget.deliveryStatus!,
                      onBlueBubble: true,
                    ),
                  ],
                ],
              ),
            ],
          ),
        );

    final columnContent = Column(
      crossAxisAlignment:
          widget.isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment:
              widget.isOutgoing ? Alignment.centerRight : Alignment.centerLeft,
          child: bubbleCard,
        ),
        if (!msg.isDeleted && widget.reactions.isNotEmpty)
          _buildReactionsRow(context),
      ],
    );

    final isDesktopWeb = kIsWeb && MediaQuery.of(context).size.width >= 820;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: isDesktopWeb ? null : widget.onLongPress,
      onSecondaryTapUp: kIsWeb
          ? (details) {
              if (widget.onSecondaryTapPosition != null) {
                widget.onSecondaryTapPosition!(details.globalPosition);
              } else {
                widget.onLongPress();
              }
            }
          : null,
      onHorizontalDragStart: canSwipeReply
          ? (_) {
              _resetController.stop();
              _swipeTriggered = false;
            }
          : null,
      onHorizontalDragUpdate: canSwipeReply ? _handleDragUpdate : null,
      onHorizontalDragEnd: canSwipeReply ? (_) => _finishSwipe() : null,
      onHorizontalDragCancel: canSwipeReply ? _finishSwipe : null,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dragOffset > 1)
            Positioned(
              left: 14,
              child: Opacity(
                opacity: swipeProgress,
                child: Transform.scale(
                  scale: 0.65 + 0.35 * swipeProgress,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: _dragOffset >= _swipeThreshold
                          ? CupertinoColors.systemBlue
                          : CupertinoColors.systemGrey4.resolveFrom(context),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      CupertinoIcons.reply,
                      size: 17,
                      color: _dragOffset >= _swipeThreshold
                          ? CupertinoColors.white
                          : CupertinoColors.label.resolveFrom(context),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: columnContent,
          ),
        ],
      ),
    );
  }

  Widget _buildReactionsRow(BuildContext context) {
    final grouped = <String, List<MessageReaction>>{};
    for (final r in widget.reactions) {
      grouped.putIfAbsent(r.emoji, () => []).add(r);
    }
    final entries = grouped.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 4),
      child: HigPointer(
        enabled: widget.onReactionsTap != null,
        child: GestureDetector(
          onTap: widget.onReactionsTap,
        child: Wrap(
          spacing: 5,
          runSpacing: 4,
          alignment:
              widget.isOutgoing ? WrapAlignment.end : WrapAlignment.start,
          children: entries.map((entry) {
            final emoji = entry.key;
            final list = entry.value;
            final isMine = list.any((r) => r.userId == widget.myUserId);
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isMine
                    ? CupertinoColors.systemBlue.withValues(alpha: 0.16)
                    : CupertinoColors.secondarySystemBackground
                        .resolveFrom(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isMine
                      ? CupertinoColors.systemBlue
                      : CupertinoColors.separator.resolveFrom(context),
                  width: 0.9,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 14)),
                  if (list.length > 1) ...[
                    const SizedBox(width: 4),
                    Text(
                      '${list.length}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: isMine
                            ? CupertinoColors.systemBlue
                            : CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }).toList(),
        ),
      ),
    ),
    );
  }

  Widget _buildMessageText(
    BuildContext context,
    String text,
    Color textColor,
  ) {
    final regex = RegExp(
      r'(?:^|(?<=[\s(,.:;!?/\[\]{"\x27]))(@[a-zA-Z0-9_.]{3,24})',
    );
    final matches = regex.allMatches(text).toList();
    if (matches.isEmpty) {
      return Text(
        text,
        style: TextStyle(
          fontSize: 16,
          height: 1.28,
          color: textColor,
        ),
      );
    }

    final mentionStyle = TextStyle(
      fontSize: 16,
      height: 1.28,
      fontWeight: FontWeight.w700,
      color: widget.isOutgoing
          ? CupertinoColors.white
          : CupertinoColors.systemBlue.resolveFrom(context),
      decoration: widget.isOutgoing ? TextDecoration.underline : null,
      decorationColor: widget.isOutgoing
          ? CupertinoColors.white.withValues(alpha: 0.72)
          : null,
    );
    final baseStyle = TextStyle(
      fontSize: 16,
      height: 1.28,
      color: textColor,
    );
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      spans.add(TextSpan(text: m.group(1), style: mentionStyle));
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
