import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/poll_service.dart';
import 'hig_avatar.dart';
import 'hig_hover.dart';

/// Displays an interactive Feed or Group Chat poll backed by [PollService].
class PollCardWidget extends StatefulWidget {
  final String pollId;
  final bool onColoredBubble;
  final ValueChanged<Object>? onError;

  const PollCardWidget({
    super.key,
    required this.pollId,
    this.onColoredBubble = false,
    this.onError,
  });

  @override
  State<PollCardWidget> createState() => _PollCardWidgetState();
}

class _PollCardWidgetState extends State<PollCardWidget> {
  String? _votingOptionId;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    PollService.instance.addListener(_onPollServiceUpdated);
    unawaited(PollService.instance.ensureLoaded(widget.pollId));
    _syncCountdownTimer();
  }

  @override
  void didUpdateWidget(covariant PollCardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pollId != widget.pollId) {
      unawaited(PollService.instance.ensureLoaded(widget.pollId));
      _syncCountdownTimer();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    PollService.instance.removeListener(_onPollServiceUpdated);
    super.dispose();
  }

  void _onPollServiceUpdated() {
    if (!mounted) return;
    _syncCountdownTimer();
    setState(() {});
  }

  void _syncCountdownTimer() {
    final poll = PollService.instance.getPoll(widget.pollId);
    final shouldTick =
        poll != null && poll.closesAt != null && !poll.isEffectivelyClosed;
    if (shouldTick && _countdownTimer == null) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (!mounted) return;
        final latest = PollService.instance.getPoll(widget.pollId);
        if (latest == null ||
            latest.closesAt == null ||
            latest.isEffectivelyClosed) {
          _countdownTimer?.cancel();
          _countdownTimer = null;
        }
        setState(() {});
      });
    } else if (!shouldTick && _countdownTimer != null) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    }
  }

  Future<void> _handleVote(PollItem poll, PollOptionItem option) async {
    if (_votingOptionId != null || poll.isEffectivelyClosed) return;
    HapticFeedback.selectionClick();
    setState(() => _votingOptionId = option.id);
    try {
      await PollService.instance.vote(pollId: poll.id, optionId: option.id);
    } catch (e) {
      if (mounted) {
        if (widget.onError != null) {
          widget.onError!(e);
        } else {
          await _showPollError(context, e);
        }
      }
    } finally {
      if (mounted) setState(() => _votingOptionId = null);
    }
  }

  Future<void> _showPollError(BuildContext context, Object error) {
    final s = AppStrings.of(context);
    final message = error
        .toString()
        .replaceFirst(RegExp(r'^Exception:\s*'), '')
        .replaceFirst(RegExp(r'^PostgrestException\(message:\s*'), '')
        .split(', code:')
        .first
        .trim();
    return showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.isTr ? 'Anket' : 'Poll'),
        content: Text(message.isNotEmpty ? message : s.errorTitle),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.ok),
          ),
        ],
      ),
    );
  }

  String _formatRemainingLabel(DateTime closesAt, bool isTr) {
    final diff = closesAt.toUtc().difference(DateTime.now().toUtc());
    if (diff <= Duration.zero) {
      return isTr ? 'Süresi doldu' : 'Ended';
    }
    if (diff.inDays >= 1) {
      final d = diff.inDays;
      return isTr ? '$d gün kaldı' : '${d}d left';
    }
    if (diff.inHours >= 1) {
      final h = diff.inHours;
      return isTr ? '$h sa kaldı' : '${h}h left';
    }
    final m = diff.inMinutes.clamp(1, 59);
    return isTr ? '$m dk kaldı' : '${m}m left';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isTr = s.isTr;
    final poll = PollService.instance.getPoll(widget.pollId);
    final onBubble = widget.onColoredBubble;

    final primaryText = onBubble
        ? CupertinoColors.white
        : CupertinoColors.label.resolveFrom(context);
    final secondaryText = onBubble
        ? CupertinoColors.white.withValues(alpha: 0.78)
        : CupertinoColors.secondaryLabel.resolveFrom(context);
    final accent = onBubble ? CupertinoColors.white : CupertinoColors.systemBlue;
    final cardBg = onBubble
        ? CupertinoColors.white.withValues(alpha: 0.14)
        : CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final cardBorder = onBubble
        ? CupertinoColors.white.withValues(alpha: 0.24)
        : CupertinoColors.separator.resolveFrom(context);

    if (poll == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cardBorder, width: 0.6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoActivityIndicator(
              radius: 8,
              color: onBubble ? CupertinoColors.white : null,
            ),
            const SizedBox(width: 8),
            Text(
              isTr ? 'Anket yükleniyor...' : 'Loading poll...',
              style: TextStyle(fontSize: 13, color: secondaryText),
            ),
          ],
        ),
      );
    }

    final isClosed = poll.isEffectivelyClosed;
    final showResults = poll.totalVotes > 0 || poll.hasVoted || isClosed;
    final denominator =
        poll.allowMultiple ? poll.totalVoters : poll.totalVotes;

    final closesAt = poll.closesAt;
    Color deadlineColor = secondaryText;
    if (closesAt != null) {
      final remaining = closesAt.toUtc().difference(DateTime.now().toUtc());
      if (isClosed) {
        deadlineColor = onBubble
            ? CupertinoColors.white.withValues(alpha: 0.85)
            : CupertinoColors.systemRed;
      } else if (remaining.inMinutes < 60) {
        deadlineColor = onBubble
            ? const Color(0xFFFFD60A)
            : CupertinoColors.systemOrange;
      }
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardBorder, width: 0.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.chart_bar_fill,
                size: 13.5,
                color: accent,
              ),
              const SizedBox(width: 5),
              Text(
                isTr ? 'ANKET' : 'POLL',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: accent,
                ),
              ),
              const Spacer(),
              if (closesAt != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.clock,
                      size: 11.5,
                      color: deadlineColor,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _formatRemainingLabel(closesAt, isTr),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: deadlineColor,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            poll.question,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.28,
              color: primaryText,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                poll.allowMultiple
                    ? (isTr ? 'Çoklu seçim' : 'Multiple choice')
                    : (isTr ? 'Tek seçim' : 'Single choice'),
                style: TextStyle(fontSize: 11.5, color: secondaryText),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    poll.showVoters
                        ? CupertinoIcons.eye
                        : CupertinoIcons.eye_slash,
                    size: 11.5,
                    color: secondaryText,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    poll.showVoters
                        ? (isTr ? 'Açık oy' : 'Public votes')
                        : (isTr ? 'Anonim oy' : 'Anonymous votes'),
                    style: TextStyle(fontSize: 11.5, color: secondaryText),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < poll.options.length; i++) ...[
            if (i > 0) const SizedBox(height: 7),
            _buildOptionRow(
              context: context,
              poll: poll,
              option: poll.options[i],
              isClosed: isClosed,
              showResults: showResults,
              denominator: denominator,
              onBubble: onBubble,
              primaryText: primaryText,
              secondaryText: secondaryText,
              accent: accent,
            ),
          ],
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: Text(
                  isTr
                      ? '${poll.totalVoters} kişi oy verdi'
                      : '${poll.totalVoters} ${poll.totalVoters == 1 ? 'voter' : 'voters'}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: secondaryText,
                  ),
                ),
              ),
              if (poll.showVoters && poll.totalVoters > 0)
                HigPointer(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_showPollVotersSheet(context, poll)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        isTr ? 'Oy Verenler' : 'View Voters',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOptionRow({
    required BuildContext context,
    required PollItem poll,
    required PollOptionItem option,
    required bool isClosed,
    required bool showResults,
    required int denominator,
    required bool onBubble,
    required Color primaryText,
    required Color secondaryText,
    required Color accent,
  }) {
    final selected = poll.myOptionIds.contains(option.id);
    final isVotingThis = _votingOptionId == option.id;
    final ratio = (showResults && denominator > 0)
        ? (option.voteCount / denominator).clamp(0.0, 1.0)
        : 0.0;
    final percent = (ratio * 100).round();

    final rowBg = onBubble
        ? CupertinoColors.white.withValues(alpha: selected ? 0.2 : 0.1)
        : CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    final fillColor = onBubble
        ? CupertinoColors.white.withValues(alpha: selected ? 0.34 : 0.18)
        : (selected
            ? CupertinoColors.systemBlue.withValues(alpha: 0.22)
            : CupertinoColors.systemGrey4
                .resolveFrom(context)
                .withValues(alpha: 0.45));
    final borderColor = selected
        ? accent
        : (onBubble
            ? CupertinoColors.white.withValues(alpha: 0.28)
            : CupertinoColors.separator.resolveFrom(context));

    final iconData = poll.allowMultiple
        ? (selected ? CupertinoIcons.checkmark_square_fill : CupertinoIcons.square)
        : (selected ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle);

    return HigPointer(
      enabled: !isClosed && _votingOptionId == null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isClosed ? null : () => unawaited(_handleVote(poll, option)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              color: rowBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: borderColor,
                width: selected ? 1.2 : 0.6,
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (showResults && ratio > 0)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        left: 0,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          width: constraints.maxWidth * ratio,
                          color: fillColor,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          if (isVotingThis)
                            CupertinoActivityIndicator(
                              radius: 7.5,
                              color: onBubble ? CupertinoColors.white : null,
                            )
                          else
                            Icon(
                              iconData,
                              size: 18,
                              color: selected ? accent : secondaryText,
                            ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              option.label,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: primaryText,
                              ),
                            ),
                          ),
                          if (showResults) ...[
                            const SizedBox(width: 8),
                            Text(
                              '$percent% (${option.voteCount})',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: selected ? accent : secondaryText,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showPollVotersSheet(BuildContext context, PollItem poll) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetCtx) {
      final s = AppStrings.of(sheetCtx);
      final isTr = s.isTr;
      final bg = CupertinoColors.systemGroupedBackground.resolveFrom(sheetCtx);
      final cardBg = CupertinoColors.secondarySystemGroupedBackground
          .resolveFrom(sheetCtx);
      final secondary = CupertinoColors.secondaryLabel.resolveFrom(sheetCtx);
      final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.72;

      return Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.paddingOf(sheetCtx).bottom,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    isTr ? 'Oy Verenler' : 'Voters',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 30),
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  child: Text(s.close),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              poll.question,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: secondary),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: FutureBuilder<List<PollOptionVoters>>(
                future: PollService.instance.fetchVoters(poll.id),
                builder: (ctx, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CupertinoActivityIndicator()),
                    );
                  }
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          snapshot.error
                              .toString()
                              .replaceFirst(RegExp(r'^Exception:\s*'), ''),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13.5, color: secondary),
                        ),
                      ),
                    );
                  }
                  final groups = snapshot.data ?? const [];
                  return ListView.separated(
                    shrinkWrap: true,
                    itemCount: groups.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) {
                      final group = groups[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    group.label,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${group.voters.length}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: secondary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (group.voters.isEmpty)
                              Text(
                                isTr ? 'Henüz oy yok' : 'No votes yet',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: secondary,
                                ),
                              )
                            else
                              for (final v in group.voters)
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      HigAvatar(
                                        initials: v.initials,
                                        colorHex: v.avatarColor,
                                        avatarUrl: v.avatarUrl,
                                        size: 30,
                                        liveUserId: v.id,
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              v.displayName.isNotEmpty
                                                  ? v.displayName
                                                  : v.username,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (v.username.isNotEmpty)
                                              Text(
                                                '@${v.username}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: secondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Opens the shared Poll Composer modal sheet for either Feed or Group Chat.
Future<PollDraft?> showPollComposerSheet({
  required BuildContext context,
  required bool isFeed,
  String? userSchoolCode,
}) {
  return showCupertinoModalPopup<PollDraft>(
    context: context,
    builder: (_) => _PollComposerSheetBody(
      isFeed: isFeed,
      userSchoolCode: userSchoolCode,
    ),
  );
}

class _PollComposerSheetBody extends StatefulWidget {
  final bool isFeed;
  final String? userSchoolCode;

  const _PollComposerSheetBody({
    required this.isFeed,
    this.userSchoolCode,
  });

  @override
  State<_PollComposerSheetBody> createState() => _PollComposerSheetBodyState();
}

class _PollComposerSheetBodyState extends State<_PollComposerSheetBody> {
  final TextEditingController _questionCtrl = TextEditingController();
  final TextEditingController _captionCtrl = TextEditingController();
  final List<TextEditingController> _optionCtrls = [
    TextEditingController(),
    TextEditingController(),
  ];

  bool _showVoters = false;
  bool _allowMultiple = false;
  String _deadlineKey = 'none'; // 'none'|'1h'|'6h'|'24h'|'3d'|'7d'|'custom'
  DateTime? _customClosesAt;
  PostVisibility _visibility = PostVisibility.public;
  String _schoolScope = 'all';
  String? _validationError;

  @override
  void dispose() {
    _questionCtrl.dispose();
    _captionCtrl.dispose();
    for (final c in _optionCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    if (_optionCtrls.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() {
      _optionCtrls.add(TextEditingController());
    });
  }

  void _removeOption(int index) {
    if (_optionCtrls.length <= 2) return;
    HapticFeedback.selectionClick();
    final ctrl = _optionCtrls.removeAt(index);
    ctrl.dispose();
    setState(() {});
  }

  DateTime? _resolveClosesAt() {
    final now = DateTime.now().toUtc();
    return switch (_deadlineKey) {
      '1h' => now.add(const Duration(hours: 1)),
      '6h' => now.add(const Duration(hours: 6)),
      '24h' => now.add(const Duration(hours: 24)),
      '3d' => now.add(const Duration(days: 3)),
      '7d' => now.add(const Duration(days: 7)),
      'custom' => _customClosesAt?.toUtc(),
      _ => null,
    };
  }

  Future<void> _pickCustomDeadline() async {
    final isTr = AppStrings.of(context).isTr;
    final minDate = DateTime.now().add(const Duration(minutes: 5));
    var picked = (_customClosesAt != null && _customClosesAt!.isAfter(minDate))
        ? _customClosesAt!
        : DateTime.now().add(const Duration(hours: 12));

    final confirmed = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (pickerCtx) {
        final bg =
            CupertinoColors.systemGroupedBackground.resolveFrom(pickerCtx);
        return Container(
          height: 300 + MediaQuery.paddingOf(pickerCtx).bottom,
          color: bg,
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(pickerCtx).bottom),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  CupertinoButton(
                    onPressed: () => Navigator.of(pickerCtx).pop(false),
                    child: Text(isTr ? 'İptal' : 'Cancel'),
                  ),
                  Text(
                    isTr ? 'Bitiş Zamanı' : 'Deadline',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  CupertinoButton(
                    onPressed: () => Navigator.of(pickerCtx).pop(true),
                    child: Text(
                      isTr ? 'Seç' : 'Done',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.dateAndTime,
                  use24hFormat: true,
                  minimumDate: minDate,
                  maximumDate: DateTime.now().add(const Duration(days: 30)),
                  initialDateTime: picked,
                  onDateTimeChanged: (dt) => picked = dt,
                ),
              ),
            ],
          ),
        );
      },
    );

    if (confirmed == true && mounted) {
      setState(() {
        _deadlineKey = 'custom';
        _customClosesAt = picked;
        _validationError = null;
      });
    }
  }

  void _submit() {
    final isTr = AppStrings.of(context).isTr;
    final question = _questionCtrl.text.trim();
    if (question.isEmpty) {
      setState(() {
        _validationError = isTr
            ? 'Lütfen bir anket sorusu yazın.'
            : 'Please enter a poll question.';
      });
      return;
    }

    final options = _optionCtrls
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (options.length < 2) {
      setState(() {
        _validationError = isTr
            ? 'En az 2 seçenek doldurmalısınız.'
            : 'Please fill in at least 2 options.';
      });
      return;
    }

    final closesAt = _resolveClosesAt();
    if (closesAt != null &&
        !closesAt.isAfter(DateTime.now().toUtc().add(const Duration(minutes: 1)))) {
      setState(() {
        _validationError = isTr
            ? 'Bitiş zamanı gelecekte olmalıdır.'
            : 'Deadline must be in the future.';
      });
      return;
    }

    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(
      PollDraft(
        question: question,
        options: options,
        showVoters: _showVoters,
        allowMultiple: _allowMultiple,
        closesAt: closesAt,
        caption: widget.isFeed ? _captionCtrl.text.trim() : '',
        visibility: _visibility,
        schoolScope: _schoolScope,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isTr = s.isTr;
    final bg = CupertinoColors.systemGroupedBackground.resolveFrom(context);
    final cardBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);
    final hasSchool = widget.userSchoolCode != null &&
        widget.userSchoolCode!.trim().isNotEmpty;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    final presets = <(String, String)>[
      ('none', isTr ? 'Süresiz' : 'No limit'),
      ('1h', isTr ? '1 Saat' : '1h'),
      ('6h', isTr ? '6 Saat' : '6h'),
      ('24h', isTr ? '24 Saat' : '24h'),
      ('3d', isTr ? '3 Gün' : '3d'),
      ('7d', isTr ? '7 Gün' : '7d'),
      ('custom', isTr ? 'Özel' : 'Custom'),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(52, 32),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(s.cancel),
                ),
                Expanded(
                  child: Text(
                    isTr ? 'Yeni Anket' : 'New Poll',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(52, 32),
                  onPressed: _submit,
                  child: Text(
                    widget.isFeed
                        ? (isTr ? 'Paylaş' : 'Post')
                        : (isTr ? 'Gönder' : 'Send'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_validationError != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemRed.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _validationError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.systemRed,
                  ),
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CupertinoTextField(
                      controller: _questionCtrl,
                      maxLength: 200,
                      maxLines: 3,
                      minLines: 1,
                      placeholder:
                          isTr ? 'Anket sorunuz...' : 'Your poll question...',
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      onChanged: (_) {
                        if (_validationError != null) {
                          setState(() => _validationError = null);
                        }
                      },
                    ),
                    if (widget.isFeed) ...[
                      const SizedBox(height: 10),
                      CupertinoTextField(
                        controller: _captionCtrl,
                        maxLength: 2000,
                        maxLines: 3,
                        minLines: 1,
                        placeholder: isTr
                            ? 'İsteğe bağlı açıklama...'
                            : 'Optional caption...',
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      isTr ? 'SEÇENEKLER' : 'OPTIONS',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: secondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (var i = 0; i < _optionCtrls.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: CupertinoTextField(
                              controller: _optionCtrls[i],
                              maxLength: 80,
                              placeholder: isTr
                                  ? 'Seçenek ${i + 1}'
                                  : 'Option ${i + 1}',
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              onChanged: (_) {
                                if (_validationError != null) {
                                  setState(() => _validationError = null);
                                }
                              },
                            ),
                          ),
                          if (_optionCtrls.length > 2) ...[
                            const SizedBox(width: 6),
                            HigPointer(
                              child: CupertinoButton(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(32, 32),
                                onPressed: () => _removeOption(i),
                                child: const Icon(
                                  CupertinoIcons.minus_circle_fill,
                                  size: 22,
                                  color: CupertinoColors.systemRed,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (_optionCtrls.length < 6) ...[
                      const SizedBox(height: 8),
                      HigHoverSurface(
                        onTap: _addOption,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        baseColor: cardBg,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              CupertinoIcons.plus_circle,
                              size: 18,
                              color: CupertinoColors.systemBlue,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              isTr ? 'Seçenek Ekle' : 'Add Option',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: CupertinoColors.systemBlue,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isTr
                                            ? 'Oy verenleri herkes görsün'
                                            : 'Show voters to everyone',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        _showVoters
                                            ? (isTr
                                                ? 'Kimin hangi seçeneğe oy verdiği görünür'
                                                : 'Everyone can see who voted for each option')
                                            : (isTr
                                                ? 'Oylar gizli ve anonim kalır'
                                                : 'Votes stay private and anonymous'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: secondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CupertinoSwitch(
                                  value: _showVoters,
                                  onChanged: (v) =>
                                      setState(() => _showVoters = v),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            height: 0.5,
                            margin: const EdgeInsets.only(left: 14),
                            color: CupertinoColors.separator.resolveFrom(context),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isTr
                                            ? 'Birden fazla oy verilebilsin'
                                            : 'Allow multiple votes',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        _allowMultiple
                                            ? (isTr
                                                ? 'Kullanıcılar birden fazla seçenek işaretleyebilir'
                                                : 'Users can select more than one option')
                                            : (isTr
                                                ? 'Her kullanıcı tek seçenek seçebilir'
                                                : 'Each user can pick only one option'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: secondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CupertinoSwitch(
                                  value: _allowMultiple,
                                  onChanged: (v) =>
                                      setState(() => _allowMultiple = v),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      isTr ? 'SON KATILIM TARİHİ' : 'DEADLINE',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: secondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in presets)
                          HigHoverSurface(
                            onTap: () {
                              if (preset.$1 == 'custom') {
                                unawaited(_pickCustomDeadline());
                              } else {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _deadlineKey = preset.$1;
                                  _validationError = null;
                                });
                              }
                            },
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            baseColor: _deadlineKey == preset.$1
                                ? CupertinoColors.systemBlue
                                : cardBg,
                            child: Text(
                              preset.$2,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _deadlineKey == preset.$1
                                    ? CupertinoColors.white
                                    : CupertinoColors.label
                                        .resolveFrom(context),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (_deadlineKey != 'none' && _resolveClosesAt() != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            CupertinoIcons.clock,
                            size: 13.5,
                            color: secondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isTr
                                ? 'Bitiş: ${DateFormat('dd.MM.yyyy HH:mm').format(_resolveClosesAt()!.toLocal())}'
                                : 'Ends: ${DateFormat('dd.MM.yyyy HH:mm').format(_resolveClosesAt()!.toLocal())}',
                            style: TextStyle(fontSize: 12, color: secondary),
                          ),
                        ],
                      ),
                    ],
                    if (widget.isFeed) ...[
                      const SizedBox(height: 16),
                      Text(
                        isTr ? 'GÖRÜNÜRLÜK' : 'VISIBILITY',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: secondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final vis in PostVisibility.values)
                            HigHoverSurface(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _visibility = vis);
                              },
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              baseColor: _visibility == vis
                                  ? CupertinoColors.systemBlue
                                  : cardBg,
                              child: Text(
                                vis.localizedLabel(isTr),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: _visibility == vis
                                      ? CupertinoColors.white
                                      : CupertinoColors.label
                                          .resolveFrom(context),
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (hasSchool) ...[
                        const SizedBox(height: 12),
                        CupertinoSlidingSegmentedControl<String>(
                          groupValue: _schoolScope,
                          children: {
                            'all': Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(isTr ? 'Tamamı' : 'Everyone'),
                            ),
                            'school': Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(isTr ? 'Okulum' : 'My School'),
                            ),
                          },
                          onValueChanged: (v) {
                            if (v != null) setState(() => _schoolScope = v);
                          },
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
