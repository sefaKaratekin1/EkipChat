import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../l10n/app_strings.dart';

class SetupServerScreen extends StatefulWidget {
  final VoidCallback onConfigured;
  final bool allowDismiss;

  const SetupServerScreen({
    super.key,
    required this.onConfigured,
    this.allowDismiss = false,
  });

  @override
  State<SetupServerScreen> createState() => _SetupServerScreenState();
}

class _SetupServerScreenState extends State<SetupServerScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  late final TextEditingController _turnUrlController;
  late final TextEditingController _turnUserController;
  late final TextEditingController _turnPassController;
  bool _saving = false;
  String? _error;
  String? _infoMessage;

  @override
  void initState() {
    super.initState();
    final hideBaked = AppConfig.hasBuildTimeConfig;
    _urlController = TextEditingController(
      text: hideBaked ? '' : AppConfig.supabaseUrl,
    );
    _keyController = TextEditingController(
      text: hideBaked ? '' : AppConfig.supabaseAnonKey,
    );
    _turnUrlController = TextEditingController(text: AppConfig.turnUrl);
    _turnUserController = TextEditingController(text: AppConfig.turnUsername);
    _turnPassController = TextEditingController(text: AppConfig.turnCredential);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    _turnUrlController.dispose();
    _turnUserController.dispose();
    _turnPassController.dispose();
    super.dispose();
  }

  Future<void> _pasteQuickConfig() async {
    setState(() {
      _error = null;
      _infoMessage = null;
    });
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (clip?.text ?? '').trim();
    if (!raw.startsWith('ekipchat-cfg:')) {
      setState(() {
        _error =
            'Panoda geçerli bir "ekipchat-cfg:..." hızlı bağlantı kodu bulunamadı.';
      });
      return;
    }
    try {
      final encoded = raw.substring('ekipchat-cfg:'.length).trim();
      final decoded = utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
      final map = jsonDecode(decoded) as Map<String, dynamic>;
      _urlController.text = (map['u'] as String? ?? '').trim();
      _keyController.text = (map['k'] as String? ?? '').trim();
      _turnUrlController.text = (map['tu'] as String? ?? '').trim();
      _turnUserController.text = (map['tn'] as String? ?? '').trim();
      _turnPassController.text = (map['tp'] as String? ?? '').trim();
      await _save();
    } catch (_) {
      setState(() {
        _error = 'Hızlı bağlantı kodu çözümlenemedi.';
      });
    }
  }

  Future<void> _copyQuickConfig() async {
    final url = _urlController.text.trim();
    final key = _keyController.text.trim();
    if (!AppConfig.isValidHttpsUrl(url) ||
        key.length < 20 ||
        AppConfig.isForbiddenSecretKey(key)) {
      setState(() => _error = 'Önce geçerli URL ve Anahtar bilgilerini girin.');
      return;
    }
    final payload = jsonEncode({
      'u': url,
      'k': key,
      if (_turnUrlController.text.trim().isNotEmpty)
        'tu': _turnUrlController.text.trim(),
      if (_turnUserController.text.trim().isNotEmpty)
        'tn': _turnUserController.text.trim(),
      if (_turnPassController.text.trim().isNotEmpty)
        'tp': _turnPassController.text.trim(),
    });
    final code = 'ekipchat-cfg:${base64UrlEncode(utf8.encode(payload))}';
    await Clipboard.setData(ClipboardData(text: code));
    await HapticFeedback.lightImpact();
    if (mounted) {
      setState(() {
        _error = null;
        _infoMessage =
            'Tek satırlık kurulum kodu kopyalandı! Arkadaşlarına gönderip tek dokunuşla yapıştırabilirsin.';
      });
    }
  }

  Future<void> _save() async {
    final url = _urlController.text.trim();
    final key = _keyController.text.trim();
    if (!AppConfig.isValidHttpsUrl(url) || key.length < 20) {
      setState(() {
        _error = 'Geçerli bir Supabase URL (https://...) ve Anon/Publishable Key girin.';
      });
      return;
    }
    if (AppConfig.isForbiddenSecretKey(key)) {
      setState(() {
        _error =
            'GÜVENLİK HATASI: service_role / sb_secret admin anahtarı uygulamaya girilemez! Yalnızca anon (public) veya Publishable anahtarı kullanın.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await AppConfig.saveBackendConfig(
        url: url,
        anonKey: key,
        turnServerUrl: _turnUrlController.text,
        turnUser: _turnUserController.text,
        turnPass: _turnPassController.text,
      );
      try {
        await Supabase.instance.dispose();
      } catch (_) {}
      await Supabase.initialize(url: url, publishableKey: key);
      await HapticFeedback.mediumImpact();
      if (!mounted) return;
      widget.onConfigured();
      if (widget.allowDismiss && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      setState(() {
        _error = 'Bağlantı başlatılamadı: $e';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.serverSettings),
        leading: widget.allowDismiss
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.cancel),
              )
            : null,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text(
                s.serverConfigRequired,
                style: TextStyle(
                  fontSize: 15,
                  color: CupertinoColors.secondaryLabel.resolveFrom(context),
                ),
              ),
            ),
            CupertinoListSection.insetGrouped(
              header: const Text('HIZLI KURULUM KODU'),
              children: [
                CupertinoListTile(
                  leading: const Icon(
                    CupertinoIcons.doc_on_clipboard_fill,
                    color: CupertinoColors.systemBlue,
                  ),
                  title: const Text('Panodan Hızlı Kod Yapıştır'),
                  onTap: _saving ? null : _pasteQuickConfig,
                ),
                if (!AppConfig.hasBuildTimeConfig)
                  CupertinoListTile(
                    leading: const Icon(
                      CupertinoIcons.share,
                      color: CupertinoColors.systemGreen,
                    ),
                    title: const Text('Arkadaşlar İçin Kurulum Kodu Kopyala'),
                    onTap: _saving ? null : _copyQuickConfig,
                  ),
              ],
            ),
            CupertinoListSection.insetGrouped(
              header: const Text('SUPABASE (ÜCRETSİZ PLAN)'),
              footer: AppConfig.hasBuildTimeConfig
                  ? const Text(
                      'Bu uygulama yerleşik sunucu yapılandırmasıyla derlenmiştir. Mevcut anahtar güvenlik için gizlenmiştir.',
                    )
                  : null,
              children: [
                CupertinoFormRow(
                  prefix: Text(s.supabaseUrlLabel),
                  child: CupertinoTextField.borderless(
                    controller: _urlController,
                    placeholder: AppConfig.hasBuildTimeConfig
                        ? 'Yerleşik sunucu aktif'
                        : 'https://xyz.supabase.co',
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textAlign: TextAlign.end,
                  ),
                ),
                CupertinoFormRow(
                  prefix: Text(s.supabaseAnonKeyLabel),
                  child: CupertinoTextField.borderless(
                    controller: _keyController,
                    placeholder: AppConfig.hasBuildTimeConfig
                        ? '••••••••••••••••'
                        : 'sb_publishable_... / eyJ...',
                    obscureText: true,
                    autocorrect: false,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
            CupertinoListSection.insetGrouped(
              header: Text(s.turnOptionalHeader.toUpperCase()),
              footer: const Text(
                'Google STUN sunucuları varsayılan olarak etkindir. Sadece sıkı şirket/mobil ağları için isteğe bağlı ücretsiz TURN ekleyebilirsiniz.',
              ),
              children: [
                CupertinoFormRow(
                  prefix: const Text('TURN URL'),
                  child: CupertinoTextField.borderless(
                    controller: _turnUrlController,
                    placeholder: 'turn:openrelay.metered.ca:80',
                    autocorrect: false,
                    textAlign: TextAlign.end,
                  ),
                ),
                CupertinoFormRow(
                  prefix: Text(s.username),
                  child: CupertinoTextField.borderless(
                    controller: _turnUserController,
                    placeholder: 'openrelayproject',
                    autocorrect: false,
                    textAlign: TextAlign.end,
                  ),
                ),
                CupertinoFormRow(
                  prefix: Text(s.password),
                  child: CupertinoTextField.borderless(
                    controller: _turnPassController,
                    placeholder: 'openrelayproject',
                    autocorrect: false,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
            if (_infoMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  _infoMessage!,
                  style: const TextStyle(
                    color: CupertinoColors.systemGreen,
                    fontSize: 14,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: CupertinoColors.systemRed,
                    fontSize: 14,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: CupertinoButton.filled(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const CupertinoActivityIndicator(
                        color: CupertinoColors.white,
                      )
                    : Text(s.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
