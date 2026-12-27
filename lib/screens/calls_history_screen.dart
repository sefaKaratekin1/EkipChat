import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';

class CallsHistoryScreen extends StatefulWidget {
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;

  const CallsHistoryScreen({
    super.key,
    required this.authService,
    required this.chatService,
    required this.callService,
  });

  @override
  State<CallsHistoryScreen> createState() => _CallsHistoryScreenState();
}

class _CallsHistoryScreenState extends State<CallsHistoryScreen> {
  @override
  void initState() {
    super.initState();
    widget.callService.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.callService.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  ConversationItem? _findConv(String convId) {
    for (final c in widget.chatService.conversations) {
      if (c.id == convId) return c;
    }
    return null;
  }

  String _statusLabel(CallLogItem item, String myId, AppStrings s) {
    if (item.status == 'missed') return s.callMissed;
    if (item.status == 'declined') return s.callDeclined;
    if (item.status == 'active' || item.status == 'ringing') {
      return s.callActive;
    }
    if (item.endedAt != null) {
      final sec = item.endedAt!.difference(item.startedAt).inSeconds;
      if (sec > 0) {
        final mins = sec ~/ 60;
        final rem = sec % 60;
        return mins > 0 ? '${mins}dk ${rem}sn' : '${rem}sn';
      }
    }
    return item.initiatorId == myId ? s.callEnded : s.callEnded;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final myId = widget.authService.currentProfile?.id ?? '';
    final logs = widget.callService.callHistory;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return CupertinoPageScaffold(
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: Text(s.tabCalls),
          ),
          CupertinoSliverRefreshControl(
            onRefresh: widget.callService.refreshCallHistory,
          ),
          if (logs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(32, 0, 32, 24 + bottomPad),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      CupertinoIcons.phone_circle,
                      size: 56,
                      color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      s.noCallsTitle,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.noCallsBody,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color:
                            CupertinoColors.secondaryLabel.resolveFrom(context),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final log = logs[index];
                  final conv = _findConv(log.conversationId);
                  final title = conv?.displayTitle(myId) ??
                      (s.isTr ? 'Sohbet' : 'Chat');
                  final isMissed = log.status == 'missed' &&
                      log.initiatorId != myId;
                  final timeText = DateFormat('dd.MM HH:mm')
                      .format(log.startedAt.toLocal());

                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: CupertinoColors.systemBackground
                          .resolveFrom(context),
                      border: Border(
                        bottom: BorderSide(
                          color:
                              CupertinoColors.separator.resolveFrom(context),
                          width: 0.5,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        HigAvatar(
                          initials: conv?.displayInitials(myId) ?? 'EC',
                          colorHex: conv?.displayColor(myId) ?? '#007AFF',
                          avatarUrl: conv?.displayAvatarUrl(myId),
                          size: 44,
                          isGroup: conv?.isGroup ?? false,
                          liveUserId: conv != null && !conv.isGroup
                              ? conv.peerProfile(myId)?.id
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: isMissed
                                      ? CupertinoColors.systemRed
                                      : CupertinoColors.label
                                          .resolveFrom(context),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Icon(
                                    log.isVideo
                                        ? CupertinoIcons.video_camera_solid
                                        : CupertinoIcons.phone_fill,
                                    size: 13,
                                    color: CupertinoColors.secondaryLabel
                                        .resolveFrom(context),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '${_statusLabel(log, myId, s)} · $timeText',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: CupertinoColors.secondaryLabel
                                          .resolveFrom(context),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        HigPointer(
                          enabled:
                              !(log.isVideo && !widget.callService.hasCamera),
                          child: CupertinoButton(
                            padding: const EdgeInsets.all(8),
                            minimumSize: const Size(44, 44),
                            onPressed:
                                (log.isVideo && !widget.callService.hasCamera)
                                    ? null
                                    : () {
                                        HapticFeedback.lightImpact();
                                        widget.callService.startCall(
                                          conversationId: log.conversationId,
                                          isVideo: log.isVideo,
                                        );
                                      },
                            child: Icon(
                              log.isVideo
                                  ? CupertinoIcons.video_camera
                                  : CupertinoIcons.phone,
                              size: 24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
                childCount: logs.length,
              ),
            ),
          if (logs.isNotEmpty)
            SliverToBoxAdapter(
              child: SizedBox(height: 24 + bottomPad),
            ),
        ],
      ),
    );
  }
}
