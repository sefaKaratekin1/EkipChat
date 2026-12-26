import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/support_service.dart';
import '../widgets/feed_post_card.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_hover.dart';
import '../widgets/linkified_text.dart';
import '../widgets/member_tag_badge.dart';
import '../widgets/school_selector.dart';

class ModTicketsScreen extends StatefulWidget {
  final AuthService authService;
  final FeedService? feedService;
  final FeedAudioController? feedAudioController;
  final bool embedded;
  final VoidCallback? onTicketsChanged;

  const ModTicketsScreen({
    super.key,
    required this.authService,
    this.feedService,
    this.feedAudioController,
    this.embedded = false,
    this.onTicketsChanged,
  });

  @override
  State<ModTicketsScreen> createState() => _ModTicketsScreenState();
}

class _ModTicketsScreenState extends State<ModTicketsScreen> {
  int _section = 0; // 0 = Ticketler, 1 = İnceleme Kutusu
  String? _statusFilter; // null = Tümü, 'open', 'answered', 'closed'
  TicketCategory? _categoryFilter;
  bool _loading = false;
  bool _reviewLoading = false;
  String? _error;
  String? _reviewError;
  int _loadSeq = 0;
  List<SupportTicket> _tickets = [];
  List<ModReviewPostItem> _reviewPosts = [];
  FeedAudioController? _fallbackAudioController;

  bool get _isMod => widget.authService.currentProfile?.isModerator == true;
  bool get _hasReviewQueue => widget.feedService != null;

  @override
  void initState() {
    super.initState();
    if (_isMod) {
      _loadTickets();
      if (_hasReviewQueue) {
        _loadReviewPosts();
      }
    }
  }

  @override
  void dispose() {
    _fallbackAudioController?.dispose();
    super.dispose();
  }

  Future<void> _loadReviewPosts() async {
    final feed = widget.feedService;
    if (feed == null || !_isMod) return;
    if (mounted) {
      setState(() {
        _reviewLoading = true;
        _reviewError = null;
      });
    }
    try {
      final items = await feed.loadReviewQueuePosts();
      if (mounted) {
        setState(() => _reviewPosts = items);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _reviewError = _formatTicketLoadError(e));
      }
    } finally {
      if (mounted) {
        setState(() => _reviewLoading = false);
      }
    }
  }

  Future<void> _approveReviewPost(ModReviewPostItem item) async {
    final feed = widget.feedService;
    if (feed == null) return;
    try {
      await feed.modApprovePost(item.post.id);
      if (mounted) {
        setState(() {
          _reviewPosts =
              _reviewPosts.where((x) => x.post.id != item.post.id).toList();
        });
        widget.onTicketsChanged?.call();
      }
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  void _confirmDeleteReviewPost(ModReviewPostItem item) {
    final feed = widget.feedService;
    if (feed == null) return;
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.isTr ? 'Gönderiyi Sil' : 'Delete Post'),
        content: Text(
          s.isTr
              ? 'Bu şikayet edilen gönderi kalıcı olarak silinecek.'
              : 'This reported post will be permanently deleted.',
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
                await feed.modDeleteReportedPost(item.post);
                if (mounted) {
                  setState(() {
                    _reviewPosts = _reviewPosts
                        .where((x) => x.post.id != item.post.id)
                        .toList();
                  });
                  widget.onTicketsChanged?.call();
                }
              } catch (e) {
                if (mounted) showFriendlyErrorDialog(context, e);
              }
            },
            child: Text(s.delete),
          ),
        ],
      ),
    );
  }

  String _formatTicketLoadError(Object e) {
    final raw = e.toString();
    if (raw.contains('Failed to fetch') ||
        raw.contains('ClientException') ||
        raw.contains('SocketException')) {
      return 'Sunucuya bağlanılamadı. İnternet bağlantınızı kontrol edip tekrar deneyin.';
    }
    return raw;
  }

  Future<void> _loadTickets() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await SupportService.modListTickets(
        status: _statusFilter,
        category: _categoryFilter,
      );
      if (mounted && seq == _loadSeq) {
        setState(() => _tickets = rows);
      }
    } catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() => _error = _formatTicketLoadError(e));
      }
    } finally {
      if (mounted && seq == _loadSeq) {
        setState(() => _loading = false);
      }
    }
  }

  void _openDetail(SupportTicket ticket) {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _ModTicketDetailScreen(
          initialTicket: ticket,
          onUpdated: () {
            _loadTickets();
            widget.onTicketsChanged?.call();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    if (!_isMod) {
      return CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(
          automaticallyImplyLeading: !widget.embedded,
          middle: Text(s.modTicketPanelTitle),
        ),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                s.isTr
                    ? 'Bu panel yalnızca yetkili moderatörler (osman, afsin, sefa) içindir.'
                    : 'This panel is restricted to authorized moderators (osman, afsin, sefa).',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        automaticallyImplyLeading: !widget.embedded,
        middle: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(s.modTicketPanelTitle),
            const SizedBox(width: 8),
            const ModBadge(fontSize: 10),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HigPointer(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(32, 32),
                onPressed: () {
                  showCupertinoModalPopup<void>(
                    context: context,
                    builder: (_) => _ModUserSchoolSheet(
                      authService: widget.authService,
                    ),
                  );
                },
                child: const Icon(CupertinoIcons.building_2_fill, size: 20),
              ),
            ),
            HigPointer(
              enabled: !(_loading || _reviewLoading),
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: (_loading || _reviewLoading)
                    ? null
                    : () {
                        _loadTickets();
                        if (_hasReviewQueue) {
                          _loadReviewPosts();
                        }
                        widget.onTicketsChanged?.call();
                      },
                child: const Icon(CupertinoIcons.refresh),
              ),
            ),
          ],
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              children: [
                if (_hasReviewQueue)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<int>(
                        groupValue: _section,
                        onValueChanged: (v) {
                          if (v == null || v == _section) return;
                          HapticFeedback.selectionClick();
                          setState(() => _section = v);
                          if (v == 1) _loadReviewPosts();
                        },
                        children: {
                          0: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              s.isTr
                                  ? 'Ticketler (${_tickets.length})'
                                  : 'Tickets (${_tickets.length})',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          1: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              s.isTr
                                  ? 'İnceleme Kutusu (${_reviewPosts.length})'
                                  : 'Review Queue (${_reviewPosts.length})',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        },
                      ),
                    ),
                  ),
                if (_hasReviewQueue && _section == 1)
                  Expanded(child: _buildReviewQueueBody(context, s))
                else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<String>(
                      groupValue: _statusFilter ?? 'all',
                      onValueChanged: (v) {
                        if (v == null) return;
                        setState(() => _statusFilter = v == 'all' ? null : v);
                        _loadTickets();
                      },
                      children: {
                        'all': Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            s.isTr ? 'Tümü' : 'All',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        'open': Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            s.isTr ? 'Açık' : 'Open',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        'answered': Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            s.isTr ? 'Yanıtlandı' : 'Answered',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        'closed': Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            s.isTr ? 'Kapalı' : 'Closed',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      },
                    ),
                  ),
                ),
                SizedBox(
                  height: 42,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      _filterChip(
                        label: s.isTr ? 'Tüm Konular' : 'All Topics',
                        selected: _categoryFilter == null,
                        onTap: () {
                          setState(() => _categoryFilter = null);
                          _loadTickets();
                        },
                      ),
                      ...TicketCategory.values.map(
                        (cat) => _filterChip(
                          label: cat.localizedLabel(s.isTr),
                          selected: _categoryFilter == cat,
                          onTap: () {
                            setState(() => _categoryFilter = cat);
                            _loadTickets();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                if (_error != null && _tickets.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontSize: 13,
                      ),
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(child: CupertinoActivityIndicator())
                      : (_error != null && _tickets.isEmpty)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      CupertinoIcons.wifi_exclamationmark,
                                      size: 40,
                                      color: CupertinoColors.systemRed,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: CupertinoColors.systemRed,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    HigPointer(
                                      child: CupertinoButton.filled(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 10,
                                        ),
                                        onPressed: _loadTickets,
                                        child: Text(s.retry),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : _tickets.isEmpty
                              ? Center(
                                  child: Text(
                                    s.isTr
                                        ? 'Seçili filtrede ticket bulunamadı.'
                                        : 'No tickets match the selected filter.',
                                    style: TextStyle(
                                      color: CupertinoColors.secondaryLabel
                                          .resolveFrom(context),
                                    ),
                                  ),
                                )
                              : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              itemCount: _tickets.length,
                              itemBuilder: (ctx, i) {
                                final t = _tickets[i];
                                return _ModTicketRow(
                                  ticket: t,
                                  onTap: () => _openDetail(t),
                                );
                              },
                            ),
                ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReviewQueueBody(BuildContext context, AppStrings s) {
    if (_reviewLoading && _reviewPosts.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_reviewError != null && _reviewPosts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                CupertinoIcons.wifi_exclamationmark,
                size: 40,
                color: CupertinoColors.systemRed,
              ),
              const SizedBox(height: 12),
              Text(
                _reviewError!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: CupertinoColors.systemRed,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 14),
              HigPointer(
                child: CupertinoButton.filled(
                  onPressed: _loadReviewPosts,
                  child: Text(s.retry),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_reviewPosts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                CupertinoIcons.checkmark_shield_fill,
                size: 48,
                color: CupertinoColors.systemGreen,
              ),
              const SizedBox(height: 10),
              Text(
                s.isTr
                    ? 'İnceleme kutusu temiz!'
                    : 'Review queue is clear!',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                s.isTr
                    ? 'Şikayet edilen tüm gönderiler burada listelenir. 3+ şikayet alanlar otomatik akıştan gizlenir.'
                    : 'All reported posts appear here. Posts with 3+ reports are automatically hidden from the feed.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final feed = widget.feedService!;
    final audio = widget.feedAudioController ??
        (_fallbackAudioController ??= FeedAudioController());
    final baseBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    final secondary = CupertinoColors.secondaryLabel.resolveFrom(context);

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      itemCount: _reviewPosts.length,
      itemBuilder: (ctx, i) {
        final item = _reviewPosts[i];
        final post = item.post;
        final repCount =
            item.reports.isNotEmpty ? item.reports.length : post.reportCount;
        final isHidden = post.isUnderReview;
        final statusColor =
            isHidden ? CupertinoColors.systemRed : CupertinoColors.systemOrange;
        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: baseBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: statusColor.withValues(alpha: 0.45),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      isHidden
                          ? (s.isTr
                              ? '$repCount Şikayet · Akıştan Gizlendi'
                              : '$repCount Reports · Hidden from Feed')
                          : (s.isTr
                              ? '$repCount Şikayet · Akışta'
                              : '$repCount Report(s) · Live in Feed'),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    DateFormat('dd.MM HH:mm').format(post.updatedAt.toLocal()),
                    style: TextStyle(fontSize: 12, color: secondary),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FeedPostCard(
                post: post,
                feedService: feed,
                audioController: audio,
                isOwn: false,
                canDelete: false,
                isFollowingAuthor: false,
                showReviewBadge: false,
                showActions: false,
                relativeTime:
                    formatFeedRelativeTime(post.createdAt, isTr: s.isTr),
                onToggleLike: () {},
                onOpenComments: () {},
              ),
              if (item.reports.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  s.isTr ? 'ŞİKAYET DETAYLARI' : 'REPORT DETAILS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: secondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: CupertinoColors.tertiarySystemFill.resolveFrom(ctx),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: item.reports.map((rep) {
                      final reporterTag = rep.reporter != null
                          ? '@${rep.reporter!.username}'
                          : (s.isTr ? 'Kullanıcı' : 'User');
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$reporterTag · ${rep.reason.localizedLabel(s.isTr)}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (rep.details.isNotEmpty)
                              Text(
                                rep.details,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: secondary,
                                ),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: HigHoverSurface(
                      onTap: () => _approveReviewPost(item),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      borderRadius: BorderRadius.circular(10),
                      baseColor: CupertinoColors.systemGreen,
                      child: Center(
                        child: Text(
                          isHidden
                              ? (s.isTr
                                  ? 'Onayla ve Akışa Geri Al'
                                  : 'Approve & Restore to Feed')
                              : (s.isTr
                                  ? 'Onayla (Şikayetleri Kapat)'
                                  : 'Approve (Dismiss Reports)'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: CupertinoColors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: HigHoverSurface(
                      onTap: () => _confirmDeleteReviewPost(item),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      borderRadius: BorderRadius.circular(10),
                      baseColor: CupertinoColors.systemRed,
                      child: Center(
                        child: Text(
                          s.isTr ? 'Gönderiyi Sil' : 'Delete Post',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: CupertinoColors.white,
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
      },
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final baseBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
      child: HigHoverSurface(
        onTap: onTap,
        selected: selected,
        selectedColor: CupertinoColors.systemPurple,
        baseColor: baseBg,
        hoverColor: Color.alphaBlend(
          CupertinoColors.systemPurple.withValues(alpha: 0.16),
          baseBg,
        ),
        pressedColor: Color.alphaBlend(
          CupertinoColors.systemPurple.withValues(alpha: 0.24),
          baseBg,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        borderRadius: BorderRadius.circular(16),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected
                ? CupertinoColors.white
                : CupertinoColors.label.resolveFrom(context),
          ),
        ),
      ),
    );
  }
}

class _ModTicketRow extends StatelessWidget {
  final SupportTicket ticket;
  final VoidCallback onTap;

  const _ModTicketRow({required this.ticket, required this.onTap});

  Color _statusColor() {
    switch (ticket.status) {
      case 'answered':
        return CupertinoColors.systemGreen;
      case 'closed':
        return CupertinoColors.systemGrey;
      default:
        return CupertinoColors.systemOrange;
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor();
    final baseBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return HigHoverSurface(
      onTap: onTap,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      baseColor: baseBg,
      hoverColor: Color.alphaBlend(
        CupertinoColors.systemPurple.withValues(alpha: 0.12),
        baseBg,
      ),
      pressedColor: Color.alphaBlend(
        CupertinoColors.systemPurple.withValues(alpha: 0.20),
        baseBg,
      ),
      borderRadius: BorderRadius.circular(14),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemBlue.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    ticket.category.prefixBadge,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: CupertinoColors.systemBlue,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${ticket.ticketCode} · ${ticket.contactName}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: CupertinoColors.secondaryLabel.resolveFrom(context),
                  ),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    ticket.statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              ticket.subject,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            if (ticket.requestedUsername != null) ...[
              const SizedBox(height: 4),
              Text(
                'İstenen Kullanıcı Adı: @${ticket.requestedUsername}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.systemPurple,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              ticket.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ],
        ),
      );
  }
}

class _ModTicketDetailScreen extends StatefulWidget {
  final SupportTicket initialTicket;
  final VoidCallback onUpdated;

  const _ModTicketDetailScreen({
    required this.initialTicket,
    required this.onUpdated,
  });

  @override
  State<_ModTicketDetailScreen> createState() => _ModTicketDetailScreenState();
}

class _ModTicketDetailScreenState extends State<_ModTicketDetailScreen> {
  late SupportTicket _ticket;
  final _replyCtrl = TextEditingController();
  late final TextEditingController _inviteUserCtrl;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ticket = widget.initialTicket;
    _inviteUserCtrl =
        TextEditingController(text: _ticket.requestedUsername ?? '');
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    _inviteUserCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendModReply() async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await SupportService.modReplyTicket(
        ticketId: _ticket.id,
        body: text,
      );
      _replyCtrl.clear();
      if (mounted) {
        setState(() => _ticket = updated);
        widget.onUpdated();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setStatus(String status) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await SupportService.modUpdateTicketStatus(
        ticketId: _ticket.id,
        status: status,
      );
      if (mounted) {
        setState(() => _ticket = updated);
        widget.onUpdated();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _issueWebInvite() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await SupportService.modIssueWebInvite(
        ticketId: _ticket.id,
        allowedUsername: _inviteUserCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() => _ticket = res.ticket);
      widget.onUpdated();

      await Clipboard.setData(ClipboardData(text: res.inviteCode));
      if (!mounted) return;
      await showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Web Hesap Davet Kodu Üretildi'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              children: [
                Text(
                  res.inviteCode,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: CupertinoColors.systemBlue,
                  ),
                ),
                if (res.allowedUsername != null) ...[
                  const SizedBox(height: 6),
                  Text('Kullanıcı Adı: @${res.allowedUsername}'),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Kod panoya kopyalandı ve ticket yanıtı olarak kullanıcıya otomatik iletildi.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Tamam'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _issuePasswordResetCode() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await SupportService.modIssuePasswordResetCode(
        ticketId: _ticket.id,
        targetUsername: _inviteUserCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() => _ticket = res.ticket);
      widget.onUpdated();

      await Clipboard.setData(ClipboardData(text: res.resetCode));
      if (!mounted) return;
      await showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Şifre Sıfırlama Kodu Üretildi'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              children: [
                Text(
                  res.resetCode,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: CupertinoColors.systemOrange,
                  ),
                ),
                const SizedBox(height: 6),
                Text('Hedef Hesap: @${res.targetUsername}'),
                const SizedBox(height: 8),
                const Text(
                  'Bu kod yalnızca @hedef hesaba bağlıdır, tek kullanımlıktır ve ticket yanıtı olarak kullanıcıya iletildi.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Tamam'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text('${_ticket.ticketCode} · ${_ticket.statusLabel}'),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: CupertinoColors
                              .secondarySystemGroupedBackground
                              .resolveFrom(context),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_ticket.category.prefixBadge} ${_ticket.subject}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Gönderen: ${_ticket.contactName}',
                              style: TextStyle(
                                fontSize: 13,
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                            const SizedBox(height: 8),
                            LinkifiedText(text: _ticket.description),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                HigPointer(
                                  enabled: !_busy,
                                  child: CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    minimumSize: const Size(0, 28),
                                    color: CupertinoColors.systemOrange
                                        .withValues(alpha: 0.16),
                                    onPressed:
                                        _busy ? null : () => _setStatus('open'),
                                    child: Text(
                                      AppStrings.of(context).isTr
                                          ? 'Açık Yap'
                                          : 'Reopen',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CupertinoColors.systemOrange,
                                      ),
                                    ),
                                  ),
                                ),
                                HigPointer(
                                  enabled: !_busy,
                                  child: CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    minimumSize: const Size(0, 28),
                                    color: CupertinoColors.systemGreen
                                        .withValues(alpha: 0.16),
                                    onPressed: _busy
                                        ? null
                                        : () => _setStatus('answered'),
                                    child: Text(
                                      AppStrings.of(context).isTr
                                          ? 'Yanıtlandı'
                                          : 'Answered',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CupertinoColors.systemGreen,
                                      ),
                                    ),
                                  ),
                                ),
                                HigPointer(
                                  enabled: !_busy,
                                  child: CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    minimumSize: const Size(0, 28),
                                    color: CupertinoColors.systemGrey
                                        .withValues(alpha: 0.2),
                                    onPressed: _busy
                                        ? null
                                        : () => _setStatus('closed'),
                                    child: Text(
                                      AppStrings.of(context).close,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CupertinoColors.systemGrey,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (_ticket.category == TicketCategory.webAccount &&
                          _ticket.status != 'closed') ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemPurple
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.of(context).isTr
                                    ? 'Web Hesap Oluşturma Onayı'
                                    : 'Web Account Approval',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: CupertinoColors.systemPurple,
                                ),
                              ),
                              const SizedBox(height: 8),
                              CupertinoTextField(
                                controller: _inviteUserCtrl,
                                placeholder: AppStrings.of(context).isTr
                                    ? 'Kullanıcı adı (boşsa kullanıcı seçer)'
                                    : 'Username (optional)',
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: HigPointer(
                                  enabled: !_busy,
                                  child: CupertinoButton.filled(
                                    onPressed: _busy ? null : _issueWebInvite,
                                    child: Text(
                                      AppStrings.of(context).isTr
                                          ? 'Tek Kullanımlık Davet Kodu Üret'
                                          : 'Generate Single-Use Invite Code',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if ((_ticket.category == TicketCategory.passwordReset ||
                              _ticket.category ==
                                  TicketCategory.accountAccess) &&
                          _ticket.status != 'closed') ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemOrange
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.of(context).isTr
                                    ? 'Tek Kullanımlık Şifre Sıfırlama Kodu'
                                    : 'Single-Use Password Reset Code',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: CupertinoColors.systemOrange,
                                ),
                              ),
                              const SizedBox(height: 8),
                              CupertinoTextField(
                                controller: _inviteUserCtrl,
                                placeholder: AppStrings.of(context).isTr
                                    ? 'Hedef @kullanici_adi (zorunlu)'
                                    : 'Target @username (required)',
                                autocorrect: false,
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: HigPointer(
                                  enabled: !_busy,
                                  child: CupertinoButton(
                                    color: CupertinoColors.systemOrange,
                                    onPressed: _busy
                                        ? null
                                        : _issuePasswordResetCode,
                                    child: Text(
                                      AppStrings.of(context).isTr
                                          ? 'Hesaba Özel Şifre Sıfırlama Kodu Üret'
                                          : 'Generate Account Reset Code',
                                      style: const TextStyle(
                                        color: CupertinoColors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      ..._ticket.messages.map(
                        (m) => Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: m.isModReply
                                ? CupertinoColors.systemPurple
                                    .withValues(alpha: 0.1)
                                : CupertinoColors
                                    .secondarySystemGroupedBackground
                                    .resolveFrom(context),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    m.senderName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  if (m.isModReply) ...[
                                    const SizedBox(width: 6),
                                    const ModBadge(fontSize: 10),
                                  ],
                                  const Spacer(),
                                  Text(
                                    DateFormat('dd.MM HH:mm')
                                        .format(m.createdAt.toLocal()),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: CupertinoColors.tertiaryLabel
                                          .resolveFrom(context),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              LinkifiedText(
                                text: m.body,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontSize: 13,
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
                          controller: _replyCtrl,
                          placeholder: AppStrings.of(context).isTr
                              ? 'MOD olarak yanıt yazın...'
                              : 'Reply as MOD...',
                          minLines: 1,
                          maxLines: 4,
                        ),
                      ),
                      const SizedBox(width: 8),
                      HigPointer(
                        enabled: !_busy,
                        child: CupertinoButton.filled(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          onPressed: _busy ? null : _sendModReply,
                          child: _busy
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white,
                                )
                              : Text(AppStrings.of(context).reply),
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

class _ModUserSchoolSheet extends StatefulWidget {
  final AuthService authService;

  const _ModUserSchoolSheet({required this.authService});

  @override
  State<_ModUserSchoolSheet> createState() => _ModUserSchoolSheetState();
}

class _ModUserSchoolSheetState extends State<_ModUserSchoolSheet> {
  final _searchCtrl = TextEditingController();
  List<UserProfile> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await Supabase.instance.client
          .from('profiles')
          .select(AuthService.publicProfileColumns)
          .order('member_number', ascending: true)
          .limit(150);
      if (mounted) {
        setState(() {
          _users = rows
              .map((r) => UserProfile.fromMap(Map<String, dynamic>.from(r as Map)))
              .toList();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editUserSchool(UserProfile user) async {
    final picked = await showSchoolPickerSheet(
      context,
      selectedCode: user.schoolCode,
      title: '@${user.username} Okulu',
    );
    if (picked == null || !mounted) return;
    try {
      await widget.authService.modSetUserSchool(
        userId: user.id,
        schoolCode: picked.code,
      );
      if (!mounted) return;
      setState(() {
        _users = _users
            .map((u) => u.id == user.id ? u.copyWith(schoolCode: picked.code) : u)
            .toList();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _users
        : _users
            .where(
              (u) =>
                  u.username.toLowerCase().contains(q) ||
                  u.displayName.toLowerCase().contains(q) ||
                  SchoolsData.fullLabel(u.schoolCode).toLowerCase().contains(q),
            )
            .toList();

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          AppStrings.of(context).isTr ? 'Kullanıcı Okulları' : 'User Schools',
        ),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.of(context).close),
        ),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _loading ? null : _loadUsers,
          child: const Icon(CupertinoIcons.refresh),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: CupertinoSearchTextField(
                    controller: _searchCtrl,
                    placeholder: AppStrings.of(context).isTr
                        ? 'Kullanıcı veya okul ara...'
                        : 'Search user or school...',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: CupertinoColors.systemRed,
                        fontSize: 13,
                      ),
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(child: CupertinoActivityIndicator())
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => Container(
                            height: 0.5,
                            color: CupertinoColors.separator.resolveFrom(context),
                          ),
                          itemBuilder: (ctx, i) {
                            final u = filtered[i];
                            final schoolName = u.schoolCode != null
                                ? SchoolsData.fullLabel(u.schoolCode)
                                : 'Seçilmedi';
                            return HigHoverSurface(
                              onTap: () => _editUserSchool(u),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${u.displayName} (@${u.username})',
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          schoolName,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: u.schoolCode != null
                                                ? CupertinoColors.systemBlue
                                                : CupertinoColors.systemOrange,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    CupertinoIcons.pencil,
                                    size: 16,
                                    color: CupertinoColors.systemBlue,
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
