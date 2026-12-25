import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/schools_data.dart';
import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/web_bridge.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_hover.dart';
import '../widgets/school_selector.dart';
import 'setup_server_screen.dart';
import 'support_tickets_screen.dart';

class AuthScreen extends StatefulWidget {
  final AuthService authService;
  final VoidCallback onAuthenticated;

  const AuthScreen({
    super.key,
    required this.authService,
    required this.onAuthenticated,
  });

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  int _mode = 0; // 0 = Sign In, 1 = Sign Up
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  String _selectedSchoolCode = SchoolsData.dbflCode;
  FriendlyError? _errorObj;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = AppStrings.of(context);
    FocusScope.of(context).unfocus();
    setState(() => _errorObj = null);

    final username = _usernameController.text;
    final password = _passwordController.text;

    if (!kIsWeb && _mode == 1 && password != _confirmController.text) {
      setState(
        () => _errorObj = FriendlyError(
          message: s.isTr
              ? 'Şifreler birbiriyle eşleşmiyor.'
              : 'Passwords do not match.',
        ),
      );
      return;
    }

    try {
      await HapticFeedback.lightImpact();
      if (kIsWeb || _mode == 0) {
        await widget.authService.signInWithUsername(
          username: username,
          password: password,
          unlockingLabel: s.unlockingVault,
        );
      } else {
        await widget.authService.signUpWithUsername(
          username: username,
          password: password,
          schoolCode: _selectedSchoolCode,
          creatingKeysLabel: s.creatingKeys,
        );
      }
      if (!mounted) return;
      await HapticFeedback.mediumImpact();
      widget.onAuthenticated();
    } on AuthExceptionFriendly catch (e) {
      setState(() => _errorObj = FriendlyError.from(e, isTr: s.isTr));
    } catch (e) {
      setState(() => _errorObj = FriendlyError.from(e, isTr: s.isTr));
    }
  }

  void _openSupportTickets({
    TicketCategory initial = TicketCategory.connection,
    bool showPasswordResetShortcut = false,
  }) {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => SupportTicketsScreen(
          authService: widget.authService,
          initialCategory: initial,
          showPasswordResetCodeShortcut: showPasswordResetShortcut,
          onPasswordResetSuccess: widget.onAuthenticated,
        ),
      ),
    );
  }

  void _openInviteSignUpSheet() {
    final s = AppStrings.of(context);
    final codeCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? modalError;
    String inviteSchoolCode = SchoolsData.dbflCode;
    bool busy = false;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            middle: Text(
              s.isTr ? 'Web Davet Kodu ile Kayıt' : 'Sign Up with Invite Code',
            ),
            leading: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: Text(s.cancel),
            ),
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      footer: Text(
                        s.isTr
                            ? 'Moderatörden (osman, afsin, sefa) aldığınız tek kullanımlık davet kodunu girin ve kendi E2EE şifrenizi belirleyin.'
                            : 'Enter the single-use invite code from a moderator (osman, afsin, sefa) and set your E2EE password.',
                      ),
                      children: [
                        CupertinoTextFormFieldRow(
                          controller: codeCtrl,
                          prefix: Text(s.isTr ? 'Davet Kodu' : 'Invite Code'),
                          placeholder: 'EKIP-XXXXXXXX',
                          autocorrect: false,
                          textAlign: TextAlign.end,
                        ),
                        CupertinoTextFormFieldRow(
                          controller: userCtrl,
                          prefix: Text(s.isTr ? 'Kullanıcı Adı' : 'Username'),
                          placeholder: s.isTr ? 'ornek_kullanici' : 'example_user',
                          autocorrect: false,
                          textAlign: TextAlign.end,
                        ),
                        CupertinoTextFormFieldRow(
                          controller: passCtrl,
                          prefix: Text(s.password),
                          placeholder: s.isTr
                              ? 'En az 6 karakter'
                              : 'At least 6 characters',
                          obscureText: true,
                          textAlign: TextAlign.end,
                        ),
                        CupertinoTextFormFieldRow(
                          controller: confirmCtrl,
                          prefix: Text(s.passwordConfirm),
                          placeholder: s.isTr ? 'Tekrar şifre' : 'Confirm password',
                          obscureText: true,
                          textAlign: TextAlign.end,
                        ),
                      ],
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        modalError!,
                        style: const TextStyle(
                          color: CupertinoColors.systemRed,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      s.isTr ? 'OKUL SEÇİMİ' : 'SCHOOL',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.secondaryLabel.resolveFrom(ctx),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SchoolQuickSelector(
                      selectedCode: inviteSchoolCode,
                      enabled: !busy,
                      onChanged: (code) =>
                          setModalState(() => inviteSchoolCode = code),
                    ),
                    const SizedBox(height: 18),
                    CupertinoButton.filled(
                      onPressed: busy
                          ? null
                          : () async {
                              if (passCtrl.text != confirmCtrl.text) {
                                setModalState(
                                  () => modalError = s.isTr
                                      ? 'Şifreler birbiriyle eşleşmiyor.'
                                      : 'Passwords do not match.',
                                );
                                return;
                              }
                              setModalState(() {
                                busy = true;
                                modalError = null;
                              });
                              try {
                                await widget.authService.signUpWithWebInvite(
                                  inviteCode: codeCtrl.text,
                                  username: userCtrl.text,
                                  password: passCtrl.text,
                                  schoolCode: inviteSchoolCode,
                                  creatingKeysLabel: s.creatingKeys,
                                );
                                if (!ctx.mounted) return;
                                Navigator.of(ctx).pop();
                                if (mounted) widget.onAuthenticated();
                              } on AuthExceptionFriendly catch (e) {
                                if (ctx.mounted) {
                                  setModalState(
                                    () => modalError =
                                        FriendlyError.from(e, isTr: s.isTr)
                                            .message,
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setModalState(
                                    () => modalError =
                                        FriendlyError.from(e, isTr: s.isTr)
                                            .message,
                                  );
                                }
                              } finally {
                                if (ctx.mounted) {
                                  setModalState(() => busy = false);
                                }
                              }
                            },
                      child: busy
                          ? const CupertinoActivityIndicator(
                              color: CupertinoColors.white,
                            )
                          : Text(
                              s.isTr
                                  ? 'Hesabı Oluştur ve Giriş Yap'
                                  : 'Create Account & Sign In',
                            ),
                    ),
                  ],
                ),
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
    final isBusy = widget.authService.isBusy;
    const showSignUpTab = !kIsWeb;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.appName),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () {
            Navigator.of(context).push(
              CupertinoPageRoute(
                builder: (_) => SetupServerScreen(
                  allowDismiss: true,
                  onConfigured: () {},
                ),
              ),
            );
          },
          child: const Icon(CupertinoIcons.gear_alt),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: CupertinoColors.systemBlue,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: CupertinoColors.systemBlue.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Icon(
                  CupertinoIcons.lock_shield_fill,
                  color: CupertinoColors.white,
                  size: 40,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              s.appName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.35,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              s.welcomeSubtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
            const SizedBox(height: 24),
            if (showSignUpTab) ...[
              CupertinoSlidingSegmentedControl<int>(
                groupValue: _mode,
                onValueChanged: isBusy
                    ? (_) {}
                    : (v) {
                        if (v != null) {
                          setState(() {
                            _mode = v;
                            _errorObj = null;
                          });
                        }
                      },
                children: {
                  0: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(s.signIn),
                  ),
                  1: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(s.signUp),
                  ),
                },
              ),
              const SizedBox(height: 20),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemBlue.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  s.isTr
                      ? 'EkipChat Web sürümünde doğrudan kayıt kapalıdır. Hesabınız yoksa aşağıdan Web Hesap Oluşturma ticketı açabilirsiniz.'
                      : 'Direct sign-up is disabled on EkipChat Web. If you need an account, open a Web Account Request ticket below.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(height: 16),
            ],
            CupertinoListSection.insetGrouped(
              margin: EdgeInsets.zero,
              footer: Text(
                (showSignUpTab && _mode == 1)
                    ? '${s.usernameRules}\n${s.passwordRules}'
                    : s.passwordRules,
              ),
              children: [
                CupertinoTextFormFieldRow(
                  controller: _usernameController,
                  prefix: const Icon(CupertinoIcons.at, size: 20),
                  placeholder: s.usernameHint,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  enabled: !isBusy,
                ),
                CupertinoFormRow(
                  prefix: const Icon(CupertinoIcons.lock, size: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: CupertinoTextField.borderless(
                          controller: _passwordController,
                          placeholder: s.password,
                          obscureText: _obscurePassword,
                          enabled: !isBusy,
                          textInputAction: (showSignUpTab && _mode == 1)
                              ? TextInputAction.next
                              : TextInputAction.done,
                          onSubmitted: (!showSignUpTab || _mode == 0)
                              ? (_) => _submit()
                              : null,
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(32, 32),
                        onPressed: () {
                          setState(() => _obscurePassword = !_obscurePassword);
                        },
                        child: Icon(
                          _obscurePassword
                              ? CupertinoIcons.eye
                              : CupertinoIcons.eye_slash,
                          size: 20,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(context),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showSignUpTab && _mode == 1)
                  CupertinoFormRow(
                    prefix: const Icon(CupertinoIcons.lock_fill, size: 20),
                    child: CupertinoTextField.borderless(
                      controller: _confirmController,
                      placeholder: s.passwordConfirm,
                      obscureText: _obscurePassword,
                      enabled: !isBusy,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
              ],
            ),
            if (showSignUpTab && _mode == 1) ...[
              const SizedBox(height: 16),
              Text(
                s.isTr ? 'OKULUN' : 'YOUR SCHOOL',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
              const SizedBox(height: 8),
              SchoolQuickSelector(
                selectedCode: _selectedSchoolCode,
                enabled: !isBusy,
                onChanged: (code) =>
                    setState(() => _selectedSchoolCode = code),
              ),
            ],
            if (_errorObj != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemRed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: FriendlyErrorText(
                  error: _errorObj!,
                  style: const TextStyle(
                    color: CupertinoColors.systemRed,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 22),
            CupertinoButton.filled(
              onPressed: isBusy ? null : _submit,
              child: isBusy
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const CupertinoActivityIndicator(
                          color: CupertinoColors.white,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            widget.authService.statusMessage ?? s.loading,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    )
                  : Text((!showSignUpTab || _mode == 0) ? s.signIn : s.signUp),
            ),
            if (!showSignUpTab || _mode == 0) ...[
              const SizedBox(height: 6),
              HigPointer(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  onPressed: () => _openSupportTickets(
                    initial: TicketCategory.passwordReset,
                    showPasswordResetShortcut: true,
                  ),
                  child: Text(
                    s.forgotPassword,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            HigPointer(
              child: CupertinoButton(
                color: CupertinoColors.secondarySystemGroupedBackground
                    .resolveFrom(context),
                onPressed: () => _openSupportTickets(
                  initial: kIsWeb
                      ? TicketCategory.webAccount
                      : TicketCategory.connection,
                ),
                child: Text(
                  kIsWeb
                      ? (s.isTr
                          ? 'Web Hesabı Talep Et / Destek Ticket'
                          : 'Request Web Account / Support Ticket')
                      : (s.isTr
                          ? 'Destek & Ticket Aç'
                          : 'Open Support Ticket'),
                  style: const TextStyle(
                    color: CupertinoColors.systemBlue,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (kIsWeb) ...[
              const SizedBox(height: 8),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(vertical: 6),
                onPressed: _openInviteSignUpSheet,
                child: Text(
                  s.isTr
                      ? 'Mod Davet Kodun Var mı? Hesap Oluştur'
                      : 'Have a Mod Invite Code? Create Account',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isWebIosSafari() && !isWebStandalonePwa())
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemIndigo.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    s.isTr
                        ? 'iOS Safari ipucu: Tam ekran ve bildirimler için Paylaş → Ana Ekrana Ekle seçeneğini kullanın.'
                        : 'iOS Safari tip: Use Share → Add to Home Screen for full screen and notifications.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  CupertinoIcons.lock_fill,
                  size: 14,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'X25519 + Ed25519 + AES-256-GCM E2EE',
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ),
              ],
            ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
