import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_strings.dart';
import '../services/link_history_service.dart';

/// Renders text with clickable HTTP/HTTPS hyperlinks:
/// - unvisited links are green
/// - visited links turn purple (persisted locally via [LinkHistoryService])
/// - tapping any link opens a privacy warning dialog before leaving the app.
class LinkifiedText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool onColoredBubble;
  final bool highlightMentions;
  final bool highlightLeadingMentionOnly;
  final bool highlightHashtags;
  final TextStyle? mentionStyle;
  final TextStyle? hashtagStyle;
  final ValueChanged<String>? onMentionTap;
  final ValueChanged<String>? onHashtagTap;

  const LinkifiedText({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.start,
    this.maxLines,
    this.overflow,
    this.onColoredBubble = false,
    this.highlightMentions = false,
    this.highlightLeadingMentionOnly = false,
    this.highlightHashtags = false,
    this.mentionStyle,
    this.hashtagStyle,
    this.onMentionTap,
    this.onHashtagTap,
  });

  static void openWithWarning(BuildContext context, String rawUrl) {
    final uri = LinkHistoryService.parseLaunchUri(rawUrl);
    if (uri == null) return;
    final normalized = LinkHistoryService.normalizeUrl(rawUrl) ?? uri.toString();
    final s = AppStrings.of(context);

    showCupertinoDialog<void>(
      context: context,
      builder: (dialogCtx) => CupertinoAlertDialog(
        title: Text(s.leavingAppTitle),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s.leavingAppWarning),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: CupertinoColors.tertiarySystemFill.resolveFrom(dialogCtx),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  uri.toString(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.secondaryLabel.resolveFrom(dialogCtx),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              unawaited(LinkHistoryService.instance.markVisited(normalized));
              unawaited(_launchExternal(context, uri, s));
            },
            child: Text(s.openLinkAction),
          ),
        ],
      ),
    );
  }

  static Future<void> _launchExternal(
    BuildContext context,
    Uri uri,
    AppStrings s,
  ) async {
    var opened = false;
    try {
      opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
    } catch (_) {
      opened = false;
    }

    if (!opened && context.mounted) {
      showCupertinoDialog<void>(
        context: context,
        builder: (errCtx) => CupertinoAlertDialog(
          title: Text(s.errorTitle),
          content: Text(s.linkOpenFailed),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(errCtx).pop(),
              child: Text(s.ok),
            ),
          ],
        ),
      );
    }
  }

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  late List<LinkTextSegment> _segments;
  final Map<int, TapGestureRecognizer> _recognizers = <int, TapGestureRecognizer>{};

  @override
  void initState() {
    super.initState();
    LinkHistoryService.instance.addListener(_onHistoryChanged);
    _rebuildSegments();
  }

  @override
  void didUpdateWidget(LinkifiedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.highlightMentions != widget.highlightMentions ||
        oldWidget.highlightLeadingMentionOnly !=
            widget.highlightLeadingMentionOnly ||
        oldWidget.highlightHashtags != widget.highlightHashtags ||
        (oldWidget.onMentionTap != null) != (widget.onMentionTap != null) ||
        (oldWidget.onHashtagTap != null) != (widget.onHashtagTap != null)) {
      _rebuildSegments();
    }
  }

  @override
  void dispose() {
    LinkHistoryService.instance.removeListener(_onHistoryChanged);
    _disposeRecognizers();
    super.dispose();
  }

  void _onHistoryChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _disposeRecognizers() {
    for (final r in _recognizers.values) {
      r.dispose();
    }
    _recognizers.clear();
  }

  void _rebuildSegments() {
    _disposeRecognizers();
    _segments = LinkTextParser.parse(
      widget.text,
      highlightMentions: widget.highlightMentions,
      highlightLeadingMentionOnly: widget.highlightLeadingMentionOnly,
      highlightHashtags: widget.highlightHashtags,
    );
    for (var i = 0; i < _segments.length; i++) {
      final seg = _segments[i];
      if (seg.type == LinkSegmentType.link) {
        final target = seg.url ?? seg.text;
        _recognizers[i] = TapGestureRecognizer()
          ..onTap = () => LinkifiedText.openWithWarning(context, target);
      } else if (seg.type == LinkSegmentType.mention &&
          widget.onMentionTap != null) {
        final username = seg.text.startsWith('@')
            ? seg.text.substring(1)
            : seg.text;
        _recognizers[i] = TapGestureRecognizer()
          ..onTap = () => widget.onMentionTap?.call(username);
      } else if (seg.type == LinkSegmentType.hashtag &&
          widget.onHashtagTap != null) {
        final tag = seg.text.startsWith('#')
            ? seg.text.substring(1)
            : seg.text;
        _recognizers[i] = TapGestureRecognizer()
          ..onTap = () => widget.onHashtagTap?.call(tag);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_segments.isEmpty ||
        (_segments.length == 1 &&
            _segments.first.type == LinkSegmentType.plain)) {
      return Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }

    final unvisitedColor = widget.onColoredBubble
        ? const Color(0xFF8CFF9B)
        : CupertinoColors.systemGreen.resolveFrom(context);
    final visitedColor = widget.onColoredBubble
        ? const Color(0xFFE2B8FF)
        : CupertinoColors.systemPurple.resolveFrom(context);
    final defaultBlueStyle = TextStyle(
      color: CupertinoColors.systemBlue.resolveFrom(context),
      fontWeight: FontWeight.w600,
    );

    final spans = <InlineSpan>[];
    for (var i = 0; i < _segments.length; i++) {
      final seg = _segments[i];
      switch (seg.type) {
        case LinkSegmentType.plain:
          spans.add(TextSpan(text: seg.text));
        case LinkSegmentType.mention:
          spans.add(
            TextSpan(
              text: seg.text,
              style: widget.mentionStyle ?? defaultBlueStyle,
              recognizer: _recognizers[i],
              mouseCursor:
                  widget.onMentionTap != null ? SystemMouseCursors.click : null,
            ),
          );
        case LinkSegmentType.hashtag:
          spans.add(
            TextSpan(
              text: seg.text,
              style: widget.hashtagStyle ?? defaultBlueStyle,
              recognizer: _recognizers[i],
              mouseCursor:
                  widget.onHashtagTap != null ? SystemMouseCursors.click : null,
            ),
          );
        case LinkSegmentType.link:
          final visited = LinkHistoryService.instance.isVisited(
            seg.url ?? seg.text,
          );
          final linkColor = visited ? visitedColor : unvisitedColor;
          spans.add(
            TextSpan(
              text: seg.text,
              style: TextStyle(
                color: linkColor,
                fontWeight: FontWeight.w500,
                decoration: TextDecoration.underline,
                decorationColor: linkColor,
              ),
              recognizer: _recognizers[i],
              mouseCursor: SystemMouseCursors.click,
            ),
          );
      }
    }

    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow ?? TextOverflow.clip,
    );
  }
}
