import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../theme/hig_theme.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/member_tag_badge.dart';
import 'chat_room_screen.dart';

class CreateGroupScreen extends StatefulWidget {
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;

  const CreateGroupScreen({
    super.key,
    required this.authService,
    required this.chatService,
    required this.callService,
  });

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _searchController = TextEditingController();
  final _picker = ImagePicker();

  String _selectedColor = HigTheme.avatarPaletteHex.first;
  Uint8List? _avatarBytes;
  List<UserProfile> _allUsers = [];
  final Map<String, UserProfile> _selectedUsers = {};
  bool _loading = true;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _loadUsers('');
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers(String q) async {
    setState(() => _loading = true);
    try {
      final res = await widget.chatService.searchUsers(q);
      if (mounted) setState(() => _allUsers = res);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createGroup() async {
    final s = AppStrings.of(context);
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: Text(s.errorTitle),
          content: Text(
            s.isTr
                ? 'Lütfen bir grup adı girin.'
                : 'Please enter a group name.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(s.ok),
            ),
          ],
        ),
      );
      return;
    }

    setState(() => _creating = true);
    try {
      await HapticFeedback.mediumImpact();
      final conv = await widget.chatService.createGroup(
        title: title,
        description: _descController.text,
        avatarColor: _selectedColor,
        members: _selectedUsers.values.toList(),
      );
      if (_avatarBytes != null) {
        try {
          await widget.chatService.uploadGroupAvatar(conv.id, _avatarBytes!);
        } catch (_) {}
      }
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
      showFriendlyErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.newGroup),
        trailing: HigPointer(
          enabled: !_creating,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: _creating ? null : _createGroup,
            child: _creating
                ? const CupertinoActivityIndicator()
                : Text(
                    s.create,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
          ),
        ),
      ),
      child: SafeArea(
        child: ListView(
          children: [
            const SizedBox(height: 16),
            Center(
              child: HigPointer(
                child: GestureDetector(
                  onTap: () async {
                    final picked = await _picker.pickImage(
                      source: ImageSource.gallery,
                      maxWidth: 512,
                      maxHeight: 512,
                      imageQuality: 84,
                    );
                    if (picked != null) {
                      final bytes = await picked.readAsBytes();
                      if (mounted) setState(() => _avatarBytes = bytes);
                    }
                  },
                  child: Column(
                    children: [
                      Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: HigTheme.parseHexColor(_selectedColor),
                          shape: BoxShape.circle,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _avatarBytes != null
                            ? Image.memory(_avatarBytes!, fit: BoxFit.cover)
                            : const Icon(
                                CupertinoIcons.camera_fill,
                                color: CupertinoColors.white,
                                size: 30,
                              ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _avatarBytes != null
                            ? (AppStrings.of(context).isTr
                                ? 'Grup Fotoğrafını Değiştir'
                                : 'Change Group Photo')
                            : (AppStrings.of(context).isTr
                                ? 'Grup Fotoğrafı Ekle (İsteğe Bağlı)'
                                : 'Add Group Photo (Optional)'),
                        style: const TextStyle(
                          fontSize: 13,
                          color: CupertinoColors.systemBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            CupertinoListSection.insetGrouped(
              children: [
                CupertinoTextFormFieldRow(
                  controller: _titleController,
                  prefix: const Icon(CupertinoIcons.person_3_fill, size: 20),
                  placeholder: s.groupName,
                ),
                CupertinoTextFormFieldRow(
                  controller: _descController,
                  prefix: const Icon(CupertinoIcons.text_alignleft, size: 20),
                  placeholder: s.groupDescription,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: HigTheme.avatarPaletteHex.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, idx) {
                    final hex = HigTheme.avatarPaletteHex[idx];
                    final selected = hex == _selectedColor;
                    return HigPointer(
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedColor = hex);
                        },
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: HigTheme.parseHexColor(hex),
                            shape: BoxShape.circle,
                            border: selected
                                ? Border.all(
                                    color: CupertinoColors.label
                                        .resolveFrom(context),
                                    width: 2.5,
                                  )
                                : null,
                          ),
                          child: selected
                              ? const Icon(
                                  CupertinoIcons.check_mark,
                                  color: CupertinoColors.white,
                                  size: 18,
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '${s.selectMembers} (${_selectedUsers.length})',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: CupertinoSearchTextField(
                controller: _searchController,
                placeholder: s.searchUsersHint,
                onChanged: _loadUsers,
              ),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CupertinoActivityIndicator()),
              )
            else
              ..._allUsers.map((u) {
                final isSelected = _selectedUsers.containsKey(u.id);
                return HigListTile(
                  leading: HigAvatar(
                    initials: u.initials,
                    colorHex: u.avatarColor,
                    avatarUrl: u.avatarUrl,
                    size: 40,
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
                  trailing: Icon(
                    isSelected
                        ? CupertinoIcons.check_mark_circled_solid
                        : CupertinoIcons.circle,
                    color: isSelected
                        ? CupertinoColors.systemBlue
                        : CupertinoColors.tertiaryLabel.resolveFrom(context),
                  ),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      if (isSelected) {
                        _selectedUsers.remove(u.id);
                      } else {
                        _selectedUsers[u.id] = u;
                      }
                    });
                  },
                );
              }),
          ],
        ),
      ),
    );
  }
}
