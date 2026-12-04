import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/chat_service.dart';
import '../theme/hig_theme.dart';
import 'voice_note_player.dart';

class MessageBubble extends StatefulWidget {
  final ChatMessage message;
  final ChatMessage? repliedMessage;
  final String senderName;
  final bool showSenderName;
  final bool isOutgoing;
  final ChatService chatService;
  final VoidCallback onLongPress;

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
    required this.onLongPress,
  });

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  Uint8List? _imageBytes;
  bool _loadingImage = false;
  bool _savingFile = false;
  String? _savedInfo;

  @override
  void initState() {
    super.initState();
    if (!widget.message.isDeleted &&
        widget.message.messageType == 'image' &&
        widget.message.payload?.storagePath != null) {
      _loadImage();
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

    return Align(
      alignment:
          widget.isOutgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: widget.onLongPress,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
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
                        ? s.deletedMessage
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
                  s.deletedMessage,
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
                    GestureDetector(
                      onTap: _openFullImage,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          _imageBytes!,
                          width: 220,
                          fit: BoxFit.cover,
                        ),
                      ),
                    )
                  else
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: _loadImage,
                      child: Text(
                        s.downloadingDecrypting,
                        style: TextStyle(color: textColor, fontSize: 14),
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
                  GestureDetector(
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
                  if (_savedInfo != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _savedInfo!,
                      style: TextStyle(fontSize: 11, color: metaColor),
                    ),
                  ],
                ] else
                  Text(
                    msg.payload?.text ?? '',
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.28,
                      color: textColor,
                    ),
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
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
