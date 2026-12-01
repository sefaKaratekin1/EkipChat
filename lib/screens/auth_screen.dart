import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../services/auth_service.dart';
import 'setup_server_screen.dart';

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
  String? _errorText;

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
    setState(() => _errorText = null);

    final username = _usernameController.text;
    final password = _passwordController.text;

    if (_mode == 1 && password != _confirmController.text) {
      setState(() => _errorText = 'Şifreler birbiriyle eşleşmiyor.');
      return;
    }

    try {
      await HapticFeedback.lightImpact();
      if (_mode == 0) {
        await widget.authService.signInWithUsername(
          username: username,
          password: password,
          unlockingLabel: s.unlockingVault,
        );
      } else {
        await widget.authService.signUpWithUsername(
          username: username,
          password: password,
          creatingKeysLabel: s.creatingKeys,
        );
      }
      if (!mounted) return;
      await HapticFeedback.mediumImpact();
      widget.onAuthenticated();
    } on AuthExceptionFriendly catch (e) {
      setState(() => _errorText = e.message);
    } catch (e) {
      setState(() => _errorText = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isBusy = widget.authService.isBusy;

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
            CupertinoSlidingSegmentedControl<int>(
              groupValue: _mode,
              onValueChanged: isBusy
                  ? (_) {}
                  : (v) {
                      if (v != null) {
                        setState(() {
                          _mode = v;
                          _errorText = null;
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
            CupertinoListSection.insetGrouped(
              margin: EdgeInsets.zero,
              footer: Text(_mode == 1 ? '${s.usernameRules}\n${s.passwordRules}' : s.passwordRules),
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
                          textInputAction: _mode == 1
                              ? TextInputAction.next
                              : TextInputAction.done,
                          onSubmitted: _mode == 0 ? (_) => _submit() : null,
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
                if (_mode == 1)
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
            if (_errorText != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemRed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _errorText!,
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
                  : Text(_mode == 0 ? s.signIn : s.signUp),
            ),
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
    );
  }
}
