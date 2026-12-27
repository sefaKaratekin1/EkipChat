import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../config/app_config.dart';
import '../l10n/app_strings.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/crypto_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/notification_service.dart';
import '../services/push_service.dart';
import '../services/web_bridge.dart';
import '../theme/hig_theme.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/member_tag_badge.dart';
import 'mod_tickets_screen.dart';
import 'setup_server_screen.dart';
import 'support_tickets_screen.dart';
import 'user_profile_screen.dart';

class SettingsScreen extends StatefulWidget {
  final AppState appState;
  final AuthService authService;
  final FeedService? feedService;
  final FeedAudioController? feedAudioController;
  final ChatService? chatService;
  final CallService? callService;
  final VoidCallback onSignedOut;

  const SettingsScreen({
    super.key,
    required this.appState,
    required this.authService,
    this.feedService,
    this.feedAudioController,
    this.chatService,
    this.callService,
    required this.onSignedOut,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _notificationsEnabled = NotificationService.enabled;
  bool _privacyBusy = false;

  @override
  void initState() {
    super.initState();
    widget.authService.addListener(_onUpdate);
    widget.appState.addListener(_onUpdate);
    widget.feedService?.addListener(_onUpdate);
  }

  @override
  void dispose() {
    widget.authService.removeListener(_onUpdate);
    widget.appState.removeListener(_onUpdate);
    widget.feedService?.removeListener(_onUpdate);
    super.dispose();
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleAccountPrivacy(bool isPrivate) async {
    if (_privacyBusy) return;
    HapticFeedback.selectionClick();
    setState(() => _privacyBusy = true);
    try {
      await widget.authService.setAccountPrivacy(isPrivate);
      await widget.feedService?.refreshSocialGraph();
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _privacyBusy = false);
    }
  }

  void _openFollowRequestsSheet() {
    final feed = widget.feedService;
    if (feed == null) return;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => AnimatedBuilder(
        animation: feed,
        builder: (ctx, _) {
          final s = AppStrings.of(ctx);
          final requests = feed.incomingFollowRequests;
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final sep = CupertinoColors.separator.resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.58,
            decoration: BoxDecoration(
              color: bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sep,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Text(
                          s.isTr
                              ? 'Takip İstekleri (${requests.length})'
                              : 'Follow Requests (${requests.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        HigPointer(
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.5, color: sep),
                  Expanded(
                    child: requests.isEmpty
                        ? Center(
                            child: Text(
                              s.isTr
                                  ? 'Bekleyen takip isteği yok.'
                                  : 'No pending follow requests.',
                              style: TextStyle(fontSize: 14, color: secondary),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(14),
                            itemCount: requests.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final req = requests[idx];
                              final p = req.requester;
                              return Container(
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
                                    HigAvatar(
                                      initials: p?.initials ?? '?',
                                      colorHex: p?.avatarColor ?? '#007AFF',
                                      avatarUrl: p?.avatarUrl,
                                      size: 40,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p?.displayName ??
                                                (s.isTr
                                                    ? 'Kullanıcı'
                                                    : 'User'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (p != null)
                                            Text(
                                              '@${p.username}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: secondary,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    HigPointer(
                                      child: CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        minimumSize: const Size(30, 30),
                                        color: CupertinoColors.systemBlue,
                                        borderRadius: BorderRadius.circular(8),
                                        onPressed: () => feed
                                            .respondFollowRequest(
                                              req.requesterId,
                                              accept: true,
                                            )
                                            .catchError((e) {
                                          if (ctx.mounted) {
                                            showFriendlyErrorDialog(ctx, e);
                                          }
                                        }),
                                        child: Text(
                                          s.isTr ? 'Onayla' : 'Accept',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: CupertinoColors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    HigPointer(
                                      child: CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        minimumSize: const Size(30, 30),
                                        color: CupertinoColors
                                            .tertiarySystemFill
                                            .resolveFrom(ctx),
                                        borderRadius: BorderRadius.circular(8),
                                        onPressed: () => feed
                                            .respondFollowRequest(
                                              req.requesterId,
                                              accept: false,
                                            )
                                            .catchError((e) {
                                          if (ctx.mounted) {
                                            showFriendlyErrorDialog(ctx, e);
                                          }
                                        }),
                                        child: Icon(
                                          CupertinoIcons.xmark,
                                          size: 14,
                                          color: CupertinoColors.label
                                              .resolveFrom(ctx),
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
          );
        },
      ),
    );
  }

  void _openConnectedAppsSheet() {
    var started = false;
    var loading = true;
    String? errorText;
    String? revokingId;
    var apps = <Map<String, dynamic>>[];

    String formatDate(dynamic raw) {
      if (raw == null) return '-';
      final dt = DateTime.tryParse(raw.toString())?.toLocal();
      if (dt == null) return '-';
      final d = dt.day.toString().padLeft(2, '0');
      final m = dt.month.toString().padLeft(2, '0');
      return '$d.$m.${dt.year}';
    }

    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Future<void> loadApps() async {
            if (!ctx.mounted) return;
            setModalState(() {
              loading = true;
              errorText = null;
            });
            try {
              final list = await widget.authService.getConnectedOAuthApps();
              if (!ctx.mounted) return;
              setModalState(() {
                apps = list;
                loading = false;
              });
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() {
                errorText = e.toString();
                loading = false;
              });
            }
          }

          Future<void> confirmRevoke(Map<String, dynamic> app) async {
            final clientId = (app['client_id'] ?? '').toString();
            final appName = (app['name'] ?? clientId).toString();
            if (clientId.isEmpty || revokingId != null) return;
            final sLocal = AppStrings.of(ctx);
            final confirmed = await showCupertinoDialog<bool>(
              context: ctx,
              builder: (dCtx) => CupertinoAlertDialog(
                title: Text(
                  sLocal.isTr ? 'Bağlantıyı Kes' : 'Revoke Access',
                ),
                content: Text(
                  sLocal.isTr
                      ? '$appName uygulamasının Ekip hesabınıza erişimi ve aktif tokenları hemen iptal edilecek.'
                      : 'Access and active tokens for $appName will be revoked immediately.',
                ),
                actions: [
                  CupertinoDialogAction(
                    onPressed: () => Navigator.of(dCtx).pop(false),
                    child: Text(sLocal.cancel),
                  ),
                  CupertinoDialogAction(
                    isDestructiveAction: true,
                    onPressed: () => Navigator.of(dCtx).pop(true),
                    child: Text(
                      sLocal.isTr ? 'Bağlantıyı Kes' : 'Revoke',
                    ),
                  ),
                ],
              ),
            );
            if (confirmed != true || !ctx.mounted) return;
            setModalState(() => revokingId = clientId);
            try {
              await widget.authService.revokeConnectedOAuthApp(clientId);
              if (!ctx.mounted) return;
              setModalState(() {
                apps = apps
                    .where((item) => item['client_id']?.toString() != clientId)
                    .toList();
                revokingId = null;
              });
            } catch (e) {
              if (!ctx.mounted) return;
              setModalState(() => revokingId = null);
              showFriendlyErrorDialog(ctx, e);
            }
          }

          if (!started) {
            started = true;
            Future<void>.microtask(loadApps);
          }

          final s = AppStrings.of(ctx);
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final sep = CupertinoColors.separator.resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);

          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.6,
            decoration: BoxDecoration(
              color: bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sep,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Text(
                          s.isTr
                              ? 'Bağlı Uygulamalar (eAuth)'
                              : 'Connected Apps (eAuth)',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        HigPointer(
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.5, color: sep),
                  Expanded(
                    child: loading
                        ? const Center(child: CupertinoActivityIndicator())
                        : errorText != null
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        errorText!,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          color: secondary,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      CupertinoButton(
                                        onPressed: loadApps,
                                        child: Text(
                                          s.isTr ? 'Tekrar Dene' : 'Retry',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : apps.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Text(
                                        s.isTr
                                            ? 'Hesabınıza bağlı bir eAuth uygulaması yok.'
                                            : 'No eAuth apps are connected to your account.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: secondary,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.all(14),
                                    itemCount: apps.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 8),
                                    itemBuilder: (_, idx) {
                                      final app = apps[idx];
                                      final clientId =
                                          (app['client_id'] ?? '').toString();
                                      final name =
                                          (app['name'] ?? clientId).toString();
                                      final scope =
                                          (app['scope'] ?? 'profile')
                                              .toString();
                                      final isOfficial =
                                          app['is_first_party'] == true;
                                      final granted =
                                          formatDate(app['granted_at']);
                                      final lastUsed =
                                          formatDate(app['last_used_at']);
                                      final isRevoking = revokingId == clientId;

                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 11,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cardBg,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 40,
                                              height: 40,
                                              decoration: BoxDecoration(
                                                color: CupertinoColors
                                                    .systemIndigo
                                                    .withValues(alpha: 0.14),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: const Icon(
                                                CupertinoIcons.link,
                                                color: CupertinoColors
                                                    .systemIndigo,
                                                size: 20,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          name,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 14.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                      if (isOfficial) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: CupertinoColors
                                                                .systemBlue
                                                                .withValues(
                                                              alpha: 0.14,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              6,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            s.isTr
                                                                ? 'Resmi'
                                                                : 'Official',
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 10,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: CupertinoColors
                                                                  .systemBlue,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    s.isTr
                                                        ? 'İzin: $scope · $granted · Son: $lastUsed'
                                                        : 'Scope: $scope · $granted · Last: $lastUsed',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: secondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            HigPointer(
                                              child: CupertinoButton(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                                minimumSize:
                                                    const Size(30, 30),
                                                color: CupertinoColors.systemRed
                                                    .withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                onPressed: isRevoking
                                                    ? null
                                                    : () => confirmRevoke(app),
                                                child: isRevoking
                                                    ? const CupertinoActivityIndicator(
                                                        radius: 8,
                                                      )
                                                    : Text(
                                                        s.isTr
                                                            ? 'Bağlantıyı Kes'
                                                            : 'Revoke',
                                                        style: const TextStyle(
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: CupertinoColors
                                                              .systemRed,
                                                        ),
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
          );
        },
      ),
    );
  }

  void _openEditProfile() {
    final profile = widget.authService.currentProfile;
    if (profile == null) return;
    final nameCtrl = TextEditingController(text: profile.displayName);
    final bioCtrl = TextEditingController(text: profile.bio);
    final picker = ImagePicker();
    var colorHex = profile.avatarColor;
    String? avatarUrl = profile.avatarUrl;
    var clearAvatar = false;
    var saving = false;
    var uploadingPhoto = false;

    Future<void> pickAvatar(
      BuildContext ctx,
      ImageSource source,
      void Function(void Function()) setModalState,
    ) async {
      final picked = await picker.pickImage(
        source: source,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 84,
      );
      if (picked == null) return;
      setModalState(() => uploadingPhoto = true);
      try {
        final bytes = await picked.readAsBytes();
        final newUrl = await widget.authService.uploadAvatar(bytes);
        setModalState(() {
          avatarUrl = newUrl;
          clearAvatar = false;
        });
      } catch (e) {
        if (ctx.mounted) {
          showCupertinoDialog<void>(
            context: ctx,
            builder: (dCtx) => CupertinoAlertDialog(
              title: Text(AppStrings.of(ctx).errorTitle),
              content: Text(e.toString()),
              actions: [
                CupertinoDialogAction(
                  onPressed: () => Navigator.of(dCtx).pop(),
                  child: Text(AppStrings.of(ctx).ok),
                ),
              ],
            ),
          );
        }
      } finally {
        if (ctx.mounted) setModalState(() => uploadingPhoto = false);
      }
    }

    void showAvatarOptions(
      BuildContext ctx,
      void Function(void Function()) setModalState,
    ) {
      final s = AppStrings.of(ctx);
      showCupertinoModalPopup<void>(
        context: ctx,
        builder: (sheetCtx) => CupertinoActionSheet(
          actions: [
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                pickAvatar(ctx, ImageSource.gallery, setModalState);
              },
              child: Text(s.sendPhotoGallery),
            ),
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                pickAvatar(ctx, ImageSource.camera, setModalState);
              },
              child: Text(s.takePhotoCamera),
            ),
            if (avatarUrl != null && avatarUrl!.isNotEmpty)
              CupertinoActionSheetAction(
                isDestructiveAction: true,
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  setModalState(() {
                    avatarUrl = null;
                    clearAvatar = true;
                  });
                },
                child: Text(s.removePhoto),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(s.cancel),
          ),
        ),
      );
    }

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final s = AppStrings.of(ctx);
          return CupertinoPageScaffold(
            navigationBar: CupertinoNavigationBar(
              middle: Text(s.profileSection),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              trailing: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: saving || uploadingPhoto
                    ? null
                    : () async {
                        setModalState(() => saving = true);
                        try {
                          await widget.authService.updateProfile(
                            displayName: nameCtrl.text,
                            bio: bioCtrl.text,
                            avatarColor: colorHex,
                            clearAvatar: clearAvatar,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } finally {
                          if (ctx.mounted) setModalState(() => saving = false);
                        }
                      },
                child: saving
                    ? const CupertinoActivityIndicator()
                    : Text(
                        s.save,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
              ),
            ),
            child: SafeArea(
              child: ListView(
                children: [
                  const SizedBox(height: 20),
                  Center(
                    child: HigPointer(
                      enabled: !uploadingPhoto,
                      child: GestureDetector(
                        onTap: uploadingPhoto
                            ? null
                            : () => showAvatarOptions(ctx, setModalState),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            HigAvatar(
                              initials: profile.initials,
                              colorHex: colorHex,
                              avatarUrl: avatarUrl,
                              size: 88,
                            ),
                            if (uploadingPhoto)
                              Container(
                                width: 88,
                                height: 88,
                                decoration: const BoxDecoration(
                                  color: Color(0x66000000),
                                  shape: BoxShape.circle,
                                ),
                                child: const CupertinoActivityIndicator(
                                  color: CupertinoColors.white,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (profile.memberTag != null || profile.isModerator)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '@${profile.username}',
                            style: TextStyle(
                              fontSize: 14,
                              color: CupertinoColors.secondaryLabel
                                  .resolveFrom(ctx),
                            ),
                          ),
                          if (profile.memberTag != null) ...[
                            const SizedBox(width: 6),
                            MemberTagBadge(tag: profile.memberTag!),
                          ],
                          if (profile.isModerator) ...[
                            const SizedBox(width: 6),
                            const ModBadge(),
                          ],
                        ],
                      ),
                    ),
                  Center(
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      onPressed: uploadingPhoto
                          ? null
                          : () => showAvatarOptions(ctx, setModalState),
                      child: Text(
                        s.changePhoto,
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: HigTheme.avatarPaletteHex.map((hex) {
                        final selected = hex == colorHex;
                        return HigPointer(
                          child: GestureDetector(
                            onTap: () => setModalState(() => colorHex = hex),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: HigTheme.parseHexColor(hex),
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(
                                        color: CupertinoColors.label
                                            .resolveFrom(ctx),
                                        width: 2.5,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  CupertinoListSection.insetGrouped(
                    children: [
                      CupertinoTextFormFieldRow(
                        controller: nameCtrl,
                        prefix: Text(s.displayName),
                        textAlign: TextAlign.end,
                      ),
                      CupertinoTextFormFieldRow(
                        controller: bioCtrl,
                        prefix: Text(s.bio),
                        textAlign: TextAlign.end,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showMyFingerprint() {
    final s = AppStrings.of(context);
    final profile = widget.authService.currentProfile;
    if (profile == null) return;
    final fp = CryptoService.computePersonalFingerprint(
      dhPubB64: profile.identityDhPub,
      signPubB64: profile.identitySignPub,
    );

    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.myKeyFingerprint),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            children: [
              Text(
                fp,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'X25519 + Ed25519 · @ekipchat',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: fp));
              Navigator.of(ctx).pop();
            },
            child: Text(s.copy),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.done),
          ),
        ],
      ),
    );
  }

  void _openChangePassword() {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    FriendlyError? errorObj;
    var saving = false;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final s = AppStrings.of(ctx);
          return CupertinoPageScaffold(
            navigationBar: CupertinoNavigationBar(
              middle: Text(s.changePassword),
              leading: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(s.cancel),
              ),
              trailing: CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: saving
                    ? null
                    : () async {
                        if (newCtrl.text != confirmCtrl.text) {
                          setModalState(
                            () => errorObj = FriendlyError(
                              message: s.isTr
                                  ? 'Yeni şifreler birbiriyle eşleşmiyor.'
                                  : 'New passwords do not match.',
                            ),
                          );
                          return;
                        }
                        setModalState(() {
                          saving = true;
                          errorObj = null;
                        });
                        try {
                          await widget.authService.changePassword(
                            currentPassword: currentCtrl.text,
                            newPassword: newCtrl.text,
                          );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!mounted) return;
                          showCupertinoDialog<void>(
                            context: context,
                            builder: (dCtx) => CupertinoAlertDialog(
                              title: Text(s.done),
                              content: Text(s.passwordChangedSuccess),
                              actions: [
                                CupertinoDialogAction(
                                  onPressed: () => Navigator.of(dCtx).pop(),
                                  child: Text(s.ok),
                                ),
                              ],
                            ),
                          );
                        } catch (e) {
                          setModalState(
                            () => errorObj = FriendlyError.from(e, isTr: s.isTr),
                          );
                        } finally {
                          if (ctx.mounted) setModalState(() => saving = false);
                        }
                      },
                child: saving
                    ? const CupertinoActivityIndicator()
                    : Text(
                        s.save,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
              ),
            ),
            child: SafeArea(
              child: ListView(
                children: [
                  CupertinoListSection.insetGrouped(
                    footer: Text(
                      s.isTr
                          ? 'Şifre değiştirildiğinde sıfır-bilgili E2EE anahtar kasanız yeni şifrenizle yeniden şifrelenir.'
                          : 'When you change your password, your zero-knowledge E2EE key vault is re-encrypted with the new password.',
                    ),
                    children: [
                      CupertinoTextFormFieldRow(
                        controller: currentCtrl,
                        prefix: Text(s.currentPassword),
                        obscureText: true,
                        textAlign: TextAlign.end,
                      ),
                      CupertinoTextFormFieldRow(
                        controller: newCtrl,
                        prefix: Text(s.newPassword),
                        obscureText: true,
                        textAlign: TextAlign.end,
                      ),
                      CupertinoTextFormFieldRow(
                        controller: confirmCtrl,
                        prefix: Text(s.passwordConfirm),
                        obscureText: true,
                        textAlign: TextAlign.end,
                      ),
                    ],
                  ),
                  if (errorObj != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: FriendlyErrorText(
                        error: errorObj!,
                        style: const TextStyle(
                          color: CupertinoColors.systemRed,
                          fontSize: 14,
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

  void _confirmSignOut() {
    final s = AppStrings.of(context);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(s.signOut),
        content: Text(s.signOutConfirm),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.of(ctx).pop();
              await widget.authService.signOut();
              widget.onSignedOut();
            },
            child: Text(s.signOut),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAccount() {
    final s = AppStrings.of(context);
    final passCtrl = TextEditingController();
    var busy = false;
    String? errMsg;

    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => CupertinoAlertDialog(
          title: Text(s.deleteAccount),
          content: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              children: [
                Text(
                  s.isTr
                      ? 'Bu işlem geri alınamaz! Hesabınız, profiliniz ve bu hesaba bağlı tüm veriler kalıcı olarak silinecektir.'
                      : 'This action cannot be undone! Your account, profile, and all associated data will be permanently deleted.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                CupertinoTextField(
                  controller: passCtrl,
                  placeholder: s.currentPassword,
                  obscureText: true,
                  enabled: !busy,
                ),
                if (errMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errMsg!,
                    style: const TextStyle(
                      color: CupertinoColors.systemRed,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: Text(s.cancel),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: busy
                  ? null
                  : () async {
                      setDialogState(() {
                        busy = true;
                        errMsg = null;
                      });
                      try {
                        await widget.authService.deleteMyAccount(
                          currentPassword: passCtrl.text,
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        if (mounted) widget.onSignedOut();
                      } on AuthExceptionFriendly catch (e) {
                        if (ctx.mounted) {
                          setDialogState(() {
                            busy = false;
                            errMsg = FriendlyError.from(e, isTr: s.isTr).message;
                          });
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setDialogState(() {
                            busy = false;
                            errMsg = FriendlyError.from(e, isTr: s.isTr).message;
                          });
                        }
                      }
                    },
              child: busy
                  ? const CupertinoActivityIndicator()
                  : Text(
                      s.isTr ? 'Kalıcı Olarak Sil' : 'Delete Permanently',
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final profile = widget.authService.currentProfile;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return CupertinoPageScaffold(
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: Text(s.tabSettings),
          ),
          SliverToBoxAdapter(
            child: Column(
              children: [
                if (profile != null)
                  CupertinoListSection.insetGrouped(
                    children: [
                      HigListTile(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        leading: HigAvatar(
                          initials: profile.initials,
                          colorHex: profile.avatarColor,
                          avatarUrl: profile.avatarUrl,
                          size: 56,
                        ),
                        leadingSize: 56,
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                profile.displayName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (profile.memberTag != null) ...[
                              const SizedBox(width: 8),
                              MemberTagBadge(tag: profile.memberTag!),
                            ],
                            if (profile.isModerator) ...[
                              const SizedBox(width: 6),
                              const ModBadge(),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          profile.bio.isNotEmpty
                              ? '@${profile.username} · ${profile.bio}'
                              : '@${profile.username}',
                        ),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () {
                          final feed = widget.feedService;
                          final audio = widget.feedAudioController;
                          if (feed != null && audio != null) {
                            Navigator.of(context, rootNavigator: true).push(
                              CupertinoPageRoute<void>(
                                builder: (_) => UserProfileScreen(
                                  initialProfile: profile,
                                  authService: widget.authService,
                                  feedService: feed,
                                  feedAudioController: audio,
                                  chatService: widget.chatService,
                                  callService: widget.callService,
                                  onEditProfile: _openEditProfile,
                                ),
                              ),
                            );
                          } else {
                            _openEditProfile();
                          }
                        },
                      ),
                    ],
                  ),
                CupertinoListSection.insetGrouped(
                  header: Text(s.appearanceSection.toUpperCase()),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Text(s.themeLabel),
                          const Spacer(),
                          CupertinoSlidingSegmentedControl<AppThemePreference>(
                            groupValue: widget.appState.themePreference,
                            onValueChanged: (v) {
                              if (v != null) {
                                HapticFeedback.selectionClick();
                                widget.appState.setThemePreference(v);
                              }
                            },
                            children: {
                              AppThemePreference.system: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8),
                                child: Text(s.themeSystem,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                              AppThemePreference.light: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8),
                                child: Text(s.themeLight,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                              AppThemePreference.dark: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8),
                                child: Text(s.themeDark,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                            },
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Text(s.languageLabel),
                          const Spacer(),
                          CupertinoSlidingSegmentedControl<AppLanguage>(
                            groupValue: widget.appState.language,
                            onValueChanged: (v) {
                              if (v != null) {
                                HapticFeedback.selectionClick();
                                widget.appState.setLanguage(v);
                              }
                            },
                            children: const {
                              AppLanguage.tr: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('Türkçe',
                                    style: TextStyle(fontSize: 13)),
                              ),
                              AppLanguage.en: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('English',
                                    style: TextStyle(fontSize: 13)),
                              ),
                            },
                          ),
                        ],
                      ),
                    ),
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.bell_fill,
                        color: CupertinoColors.systemRed,
                      ),
                      title: Text(s.notificationsLabel),
                      subtitle: kIsWeb
                          ? ValueListenableBuilder<String>(
                              valueListenable: PushService.statusNotifier,
                              builder: (_, status, __) {
                                final text = status.isNotEmpty
                                    ? s.localizePushStatus(status)
                                    : switch (
                                        NotificationService.webPermissionStatus) {
                                        'granted' => s.isTr
                                            ? 'Tarayıcı izni açık — Web Push hazırlanıyor'
                                            : 'Browser permission granted — preparing Web Push',
                                        'denied' => s.isTr
                                            ? 'Tarayıcı bildirimleri engellendi'
                                            : 'Browser notifications blocked',
                                        'default' =>
                                          isWebIosSafari() &&
                                                  !isWebStandalonePwa()
                                              ? (s.isTr
                                                  ? 'iOS için Ana Ekrana Ekle gerekli'
                                                  : 'Add to Home Screen required on iOS')
                                              : (s.isTr
                                                  ? 'İzin istemek için açın'
                                                  : 'Turn on to request permission'),
                                        _ => s.isTr
                                            ? 'Bu tarayıcıda desteklenmiyor'
                                            : 'Not supported in this browser',
                                      };
                                return Text(
                                  text,
                                  style: const TextStyle(fontSize: 12),
                                );
                              },
                            )
                          : (defaultTargetPlatform == TargetPlatform.android
                              ? ValueListenableBuilder<String>(
                                  valueListenable: PushService.statusNotifier,
                                  builder: (_, status, __) => Text(
                                    status.isNotEmpty
                                        ? s.localizePushStatus(status)
                                        : (s.isTr
                                            ? 'FCM durumu kontrol ediliyor...'
                                            : 'Checking FCM status...'),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                )
                              : null),
                      trailing: CupertinoSwitch(
                        value: _notificationsEnabled,
                        onChanged: (val) async {
                          if (kIsWeb) {
                            if (val) {
                              await PushService.enableWebPushFromUserGesture();
                            } else {
                              await NotificationService.setEnabled(false);
                              await PushService.clearTokenOnSignOut();
                            }
                          } else {
                            await NotificationService.setEnabled(val);
                            if (val &&
                                defaultTargetPlatform ==
                                    TargetPlatform.android) {
                              await PushService.syncTokenForCurrentUser();
                            }
                          }
                          if (mounted) {
                            setState(() => _notificationsEnabled = val);
                          }
                        },
                      ),
                      onTap: kIsWeb
                          ? () async {
                              await PushService.enableWebPushFromUserGesture();
                              if (mounted) {
                                setState(
                                  () => _notificationsEnabled =
                                      NotificationService.enabled,
                                );
                              }
                            }
                          : (defaultTargetPlatform == TargetPlatform.android
                              ? () => PushService.syncTokenForCurrentUser()
                              : null),
                    ),
                  ],
                ),
                if (profile != null)
                  CupertinoListSection.insetGrouped(
                    header: Text(s.isTr ? 'GİZLİLİK' : 'PRIVACY'),
                    children: [
                      HigListTile(
                        leading: Icon(
                          profile.isPrivate
                              ? CupertinoIcons.lock_fill
                              : CupertinoIcons.globe,
                          color: profile.isPrivate
                              ? CupertinoColors.systemIndigo
                              : CupertinoColors.systemGreen,
                        ),
                        title: Text(
                          s.isTr ? 'Gizli Hesap' : 'Private Account',
                        ),
                        subtitle: Text(
                          profile.isPrivate
                              ? (s.isTr
                                  ? 'Gönderilerinizi, takipçilerinizi ve canlı yayınlarınızı yalnızca onaylı takipçileriniz görür.'
                                  : 'Only approved followers can see your posts, followers list, and live streams.')
                              : (s.isTr
                                  ? 'Profiliniz herkese açık. Kapatınca yeni takipçiler onayınıza düşer.'
                                  : 'Your profile is public. Turning this on requires approval for new followers.'),
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: _privacyBusy
                            ? const CupertinoActivityIndicator(radius: 10)
                            : CupertinoSwitch(
                                value: profile.isPrivate,
                                onChanged: _toggleAccountPrivacy,
                              ),
                      ),
                      if (widget.feedService != null)
                        HigListTile(
                          leading: const Icon(
                            CupertinoIcons.person_badge_plus_fill,
                            color: CupertinoColors.systemOrange,
                          ),
                          title: Text(
                            s.isTr ? 'Takip İstekleri' : 'Follow Requests',
                          ),
                          additionalInfo: widget.feedService!
                                  .incomingFollowRequests.isNotEmpty
                              ? Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: CupertinoColors.systemRed,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${widget.feedService!.incomingFollowRequests.length}',
                                    style: const TextStyle(
                                      color: CupertinoColors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                )
                              : null,
                          trailing: const CupertinoListTileChevron(),
                          onTap: _openFollowRequestsSheet,
                        ),
                    ],
                  ),
                CupertinoListSection.insetGrouped(
                  header: Text(s.supportAndModerationSection.toUpperCase()),
                  children: [
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.tickets_fill,
                        color: CupertinoColors.systemBlue,
                      ),
                      title: Text(s.supportTicketsTitle),
                      trailing: const CupertinoListTileChevron(),
                      onTap: () {
                        Navigator.of(context, rootNavigator: true).push(
                          CupertinoPageRoute(
                            builder: (_) => SupportTicketsScreen(
                              authService: widget.authService,
                            ),
                          ),
                        );
                      },
                    ),
                    if (profile?.isModerator == true)
                      HigListTile(
                        leading: const Icon(
                          CupertinoIcons.shield_fill,
                          color: CupertinoColors.systemPurple,
                        ),
                        title: Row(
                          children: [
                            Text(s.modTicketPanelTitle),
                            const SizedBox(width: 8),
                            const ModBadge(fontSize: 10),
                          ],
                        ),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () {
                          Navigator.of(context, rootNavigator: true).push(
                            CupertinoPageRoute(
                              builder: (_) => ModTicketsScreen(
                                authService: widget.authService,
                                feedService: widget.feedService,
                                feedAudioController: widget.feedAudioController,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                CupertinoListSection.insetGrouped(
                  header: Text(s.securitySection.toUpperCase()),
                  children: [
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.lock_shield_fill,
                        color: CupertinoColors.systemGreen,
                      ),
                      title: Text(s.myKeyFingerprint),
                      trailing: const CupertinoListTileChevron(),
                      onTap: _showMyFingerprint,
                    ),
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.link,
                        color: CupertinoColors.systemIndigo,
                      ),
                      title: Text(
                        s.isTr
                            ? 'Bağlı Uygulamalar (eAuth)'
                            : 'Connected Apps (eAuth)',
                      ),
                      trailing: const CupertinoListTileChevron(),
                      onTap: _openConnectedAppsSheet,
                    ),
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.lock_rotation,
                        color: CupertinoColors.systemOrange,
                      ),
                      title: Text(s.changePassword),
                      trailing: const CupertinoListTileChevron(),
                      onTap: _openChangePassword,
                    ),
                    if (!AppConfig.hasBuildTimeConfig)
                      HigListTile(
                        leading: const Icon(
                          CupertinoIcons.cloud_fill,
                          color: CupertinoColors.systemBlue,
                        ),
                        title: Text(s.serverSettings),
                        trailing: const CupertinoListTileChevron(),
                        onTap: () {
                          Navigator.of(context, rootNavigator: true).push(
                            CupertinoPageRoute(
                              builder: (_) => SetupServerScreen(
                                allowDismiss: true,
                                onConfigured: () {},
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                CupertinoListSection.insetGrouped(
                  children: [
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.square_arrow_left,
                        color: CupertinoColors.systemRed,
                      ),
                      title: Text(
                        s.signOut,
                        style: const TextStyle(
                          color: CupertinoColors.systemRed,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onTap: _confirmSignOut,
                    ),
                    HigListTile(
                      leading: const Icon(
                        CupertinoIcons.trash_fill,
                        color: CupertinoColors.systemRed,
                      ),
                      title: Text(
                        s.deleteAccount,
                        style: const TextStyle(
                          color: CupertinoColors.systemRed,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        s.deleteAccountSubtitle,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: _confirmDeleteAccount,
                    ),
                  ],
                ),
                SizedBox(height: 32 + bottomPad),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
