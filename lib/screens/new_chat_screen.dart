import 'package:flutter/cupertino.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/member_tag_badge.dart';
import 'chat_room_screen.dart';
import 'create_group_screen.dart';

class NewChatScreen extends StatefulWidget {
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;

  const NewChatScreen({
    super.key,
    required this.authService,
    required this.chatService,
    required this.callService,
  });

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  final _searchController = TextEditingController();
  List<UserProfile> _results = [];
  bool _loading = true;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _loadUsers('');
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers(String query) async {
    setState(() => _loading = true);
    try {
      final list = await widget.chatService.searchUsers(query);
      if (mounted) {
        setState(() => _results = list);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startDm(UserProfile user) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final conv = await widget.chatService.createOrOpenDm(user);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute(
          builder: (_) => ChatRoomScreen(
            conversationId: conv.id,
            authService: widget.authService,
            chatService: widget.chatService,
            callService: widget.callService,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: Text(AppStrings.of(context).errorTitle),
          content: Text(e.toString()),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(AppStrings.of(context).ok),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.newChat),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: CupertinoSearchTextField(
                controller: _searchController,
                placeholder: s.searchUsersHint,
                onChanged: _loadUsers,
              ),
            ),
            CupertinoListSection.insetGrouped(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              children: [
                HigListTile(
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(
                      color: CupertinoColors.systemBlue,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      CupertinoIcons.person_3_fill,
                      color: CupertinoColors.white,
                      size: 18,
                    ),
                  ),
                  title: Text(
                    s.newGroup,
                    style: const TextStyle(
                      color: CupertinoColors.systemBlue,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () {
                    Navigator.of(context).pushReplacement(
                      CupertinoPageRoute(
                        builder: (_) => CreateGroupScreen(
                          authService: widget.authService,
                          chatService: widget.chatService,
                          callService: widget.callService,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CupertinoActivityIndicator())
                  : _results.isEmpty
                      ? Center(
                          child: Text(
                            s.noUsersFound,
                            style: TextStyle(
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(context),
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _results.length,
                          itemBuilder: (context, i) {
                            final u = _results[i];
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
                                  if (u.isModerator) ...[
                                    const SizedBox(width: 6),
                                    const ModBadge(fontSize: 10),
                                  ],
                                ],
                              ),
                              subtitle: Text(u.handleWithTag),
                              trailing: _opening
                                  ? const CupertinoActivityIndicator()
                                  : const CupertinoListTileChevron(),
                              onTap: () => _startDm(u),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
