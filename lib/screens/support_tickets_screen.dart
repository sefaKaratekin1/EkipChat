import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/support_service.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/linkified_text.dart';
import '../widgets/member_tag_badge.dart';

class SupportTicketsScreen extends StatefulWidget {
  final AuthService authService;
  final TicketCategory initialCategory;
  final bool embedded;
  final bool showPasswordResetCodeShortcut;
  final VoidCallback? onPasswordResetSuccess;

  const SupportTicketsScreen({
    super.key,
    required this.authService,
    this.initialCategory = TicketCategory.connection,
    this.embedded = false,
    this.showPasswordResetCodeShortcut = false,
    this.onPasswordResetSuccess,
  });

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  int _tab = 0; // 0 = Yeni Ticket, 1 = Ticketlarım
  late TicketCategory _category;

  final _contactCtrl = TextEditingController();
  final _requestedUsernameCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  bool _submitting = false;
  String? _formError;

  final _lookupCodeCtrl = TextEditingController();
  final _lookupAccessCtrl = TextEditingController();
  bool _loadingList = false;
  String? _listError;
  List<SupportTicket> _myTickets = [];
  List<SavedGuestTicket> _savedGuestRefs = [];
  final Map<String, SupportTicket> _guestTicketsByCode = {};

  bool get _isLoggedIn => widget.authService.currentProfile != null;

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
    if (_category == TicketCategory.webAccount &&
        _subjectCtrl.text.isEmpty) {
      _subjectCtrl.text = 'Web hesap oluşturma talebi';
    } else if (_category == TicketCategory.passwordReset &&
        _subjectCtrl.text.isEmpty) {
      _subjectCtrl.text = 'Şifre sıfırlama talebi';
    }
    _loadTickets();
  }

  @override
  void dispose() {
    _contactCtrl.dispose();
    _requestedUsernameCtrl.dispose();
    _subjectCtrl.dispose();
    _descCtrl.dispose();
    _lookupCodeCtrl.dispose();
    _lookupAccessCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTickets() async {
    setState(() {
      _loadingList = true;
      _listError = null;
    });
    try {
      if (_isLoggedIn) {
        final rows = await SupportService.listMyTickets();
        if (mounted) setState(() => _myTickets = rows);
      } else {
        final saved = await SupportService.loadSavedGuestTickets();
        final loaded = <String, SupportTicket>{};
        for (final item in saved) {
          try {
            final t = await SupportService.getGuestTicket(
              ticketCode: item.ticketCode,
              accessCode: item.accessCode,
            );
            if (t != null) loaded[item.ticketCode] = t;
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            _savedGuestRefs = saved;
            _guestTicketsByCode
              ..clear()
              ..addAll(loaded);
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _listError = e.toString());
    } finally {
      if (mounted) setState(() => _loadingList = false);
    }
  }

  Future<void> _submitTicket() async {
    FocusScope.of(context).unfocus();
    setState(() => _formError = null);

    final subject = _subjectCtrl.text.trim();
    final desc = _descCtrl.text.trim();
    final contact = _isLoggedIn
        ? widget.authService.currentProfile!.displayName
        : _contactCtrl.text.trim();
    final needsUsername = _category == TicketCategory.webAccount ||
        _category == TicketCategory.passwordReset;
    final reqUser =
        needsUsername ? _requestedUsernameCtrl.text.trim().toLowerCase() : null;

    if (!_isLoggedIn && contact.length < 2) {
      setState(() => _formError = 'Adınızı veya iletişim bilginizi girin.');
      return;
    }
    if (subject.length < 3) {
      setState(() => _formError = 'Konu başlığı en az 3 karakter olmalıdır.');
      return;
    }
    if (desc.length < 5) {
      setState(() => _formError = 'Açıklama en az 5 karakter olmalıdır.');
      return;
    }
    if (needsUsername &&
        (reqUser == null || !AuthService.usernameRegex.hasMatch(reqUser))) {
      setState(() => _formError =
          'Kullanıcı adı 3-24 karakter (küçük harf, rakam, _, .) olmalıdır.');
      return;
    }

    setState(() => _submitting = true);
    try {
      final res = await SupportService.createTicket(
        category: _category,
        subject: subject,
        description: desc,
        contactName: contact,
        requestedUsername: reqUser,
      );

      if (!_isLoggedIn) {
        await SupportService.saveGuestTicket(
          SavedGuestTicket(
            ticketCode: res.ticket.ticketCode,
            accessCode: res.accessCode,
            subject: res.ticket.subject,
            categoryDb: res.ticket.category.dbValue,
          ),
        );
      }

      _subjectCtrl.clear();
      _descCtrl.clear();
      _requestedUsernameCtrl.clear();

      if (!mounted) return;
      await _loadTickets();
      if (!mounted) return;
      setState(() => _tab = 1);

      await _showCreatedDialog(res);
    } catch (e) {
      if (mounted) setState(() => _formError = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showCreatedDialog(CreatedTicketResult res) async {
    final copyText = _isLoggedIn
        ? res.ticket.ticketCode
        : 'Ticket Kodu: ${res.ticket.ticketCode}\nErişim Kodu: ${res.accessCode}';
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Ticket Oluşturuldu'),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            children: [
              Text(
                '${res.ticket.category.prefixBadge}\n${res.ticket.ticketCode}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (!_isLoggedIn) ...[
                const SizedBox(height: 8),
                Text(
                  'Erişim Kodu: ${res.accessCode}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: CupertinoColors.systemBlue,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Moderatör yanıtlarını ve hesap davet kodunuzu görmek için bu kodları saklayın.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: copyText));
              Navigator.of(ctx).pop();
            },
            child: const Text('Kodları Kopyala'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }

  Future<void> _lookupGuestTicket() async {
    FocusScope.of(context).unfocus();
    final code = _lookupCodeCtrl.text.trim().toUpperCase();
    final access = _lookupAccessCtrl.text.trim().toUpperCase();
    if (code.isEmpty || access.isEmpty) {
      setState(() => _listError = 'Ticket kodu ve erişim kodunu girin.');
      return;
    }

    setState(() {
      _loadingList = true;
      _listError = null;
    });
    try {
      final ticket = await SupportService.getGuestTicket(
        ticketCode: code,
        accessCode: access,
      );
      if (ticket == null) {
        if (mounted) {
          setState(() => _listError = 'Ticket veya erişim kodu eşleşmedi.');
        }
        return;
      }
      await SupportService.saveGuestTicket(
        SavedGuestTicket(
          ticketCode: ticket.ticketCode,
          accessCode: access,
          subject: ticket.subject,
          categoryDb: ticket.category.dbValue,
        ),
      );
      _lookupCodeCtrl.clear();
      _lookupAccessCtrl.clear();
      await _loadTickets();
    } catch (e) {
      if (mounted) setState(() => _listError = e.toString());
    } finally {
      if (mounted) setState(() => _loadingList = false);
    }
  }

  void _openTicketDetail(SupportTicket ticket, {String? guestAccessCode}) {
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => _TicketDetailScreen(
          initialTicket: ticket,
          guestAccessCode: guestAccessCode,
          onUpdated: _loadTickets,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        automaticallyImplyLeading: !widget.embedded,
        middle: Text(s.supportTicketsTitle),
        trailing: HigPointer(
          enabled: !_loadingList,
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: _loadingList ? null : _loadTickets,
            child: const Icon(CupertinoIcons.refresh),
          ),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<int>(
                      groupValue: _tab,
                      onValueChanged: (v) {
                        if (v != null) {
                          setState(() => _tab = v);
                          if (v == 1) _loadTickets();
                        }
                      },
                      children: {
                        0: HigSegmentLabel(
                          s.isTr ? 'Yeni Ticket Aç' : 'New Ticket',
                        ),
                        1: HigSegmentLabel(
                          s.isTr ? 'Ticketlarım & Takip' : 'My Tickets',
                        ),
                      },
                    ),
                  ),
                ),
                Expanded(
                  child: _tab == 0 ? _buildCreateTab() : _buildListTab(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCreateTab() {
    final s = AppStrings.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            s.isTr ? 'KONU ÖN EKİ (PREFIX) SEÇİN' : 'SELECT CATEGORY',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: TicketCategory.values.map((cat) {
            final selected = _category == cat;
            final baseBg = CupertinoColors.secondarySystemGroupedBackground
                .resolveFrom(context);
            return HigHoverSurface(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _category = cat;
                  final currSubj = _subjectCtrl.text.trim();
                  if (cat == TicketCategory.webAccount &&
                      (currSubj.isEmpty ||
                          currSubj == 'Şifre sıfırlama talebi')) {
                    _subjectCtrl.text = 'Web hesap oluşturma talebi';
                  } else if (cat == TicketCategory.passwordReset &&
                      (currSubj.isEmpty ||
                          currSubj == 'Web hesap oluşturma talebi')) {
                    _subjectCtrl.text = 'Şifre sıfırlama talebi';
                  }
                });
              },
              selected: selected,
              selectedColor: CupertinoColors.systemBlue,
              baseColor: baseBg,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? CupertinoColors.systemBlue
                    : CupertinoColors.separator.resolveFrom(context),
                width: 0.8,
              ),
              child: Text(
                cat.localizedPrefixBadge(s.isTr),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? CupertinoColors.white
                      : CupertinoColors.label.resolveFrom(context),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        CupertinoListSection.insetGrouped(
          margin: EdgeInsets.zero,
          footer: Text(
            switch (_category) {
              TicketCategory.webAccount => s.isTr
                  ? 'Moderatörler (osman, afsin, sefa) talebinizi onayladığında bilet üzerinden tek kullanımlık Web davet kodu paylaşacaktır.'
                  : 'Once approved, moderators (osman, afsin, sefa) will share a single-use Web invite code in your ticket.',
              TicketCategory.passwordReset => s.isTr
                  ? 'Moderatörler (osman, afsin, sefa) hesabınız için yalnızca o hesapta ve 1 kez kullanılabilen geçici şifre sıfırlama kodu verecektir.'
                  : 'Moderators (osman, afsin, sefa) will issue a single-use password reset code locked to your account.',
              _ => s.isTr
                  ? 'Tüm alanlar parametreli RPC ile korunur; sorununuzu detaylıca anlatabilirsiniz.'
                  : 'All fields are protected via parameterized RPCs; describe your issue in detail.',
            },
          ),
          children: [
            if (!_isLoggedIn)
              CupertinoTextFormFieldRow(
                controller: _contactCtrl,
                prefix: Text(s.isTr ? 'Adınız' : 'Your Name'),
                placeholder: s.isTr ? 'Örn. Ahmet Yılmaz' : 'e.g. Alex Smith',
                textAlign: TextAlign.end,
              ),
            if (_category == TicketCategory.webAccount ||
                _category == TicketCategory.passwordReset)
              CupertinoTextFormFieldRow(
                controller: _requestedUsernameCtrl,
                prefix: Text(s.isTr ? 'Kullanıcı Adı' : 'Username'),
                placeholder: _category == TicketCategory.passwordReset
                    ? (s.isTr ? 'Sıfırlanacak @kullanici_adi' : 'Target @username')
                    : (s.isTr ? 'İstediğiniz @kullanici_adi' : 'Desired @username'),
                autocorrect: false,
                textAlign: TextAlign.end,
              ),
            CupertinoTextFormFieldRow(
              controller: _subjectCtrl,
              prefix: Text(s.isTr ? 'Başlık' : 'Subject'),
              placeholder: s.isTr ? 'Kısa özet' : 'Short summary',
              textAlign: TextAlign.end,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: CupertinoTextField.borderless(
                controller: _descCtrl,
                placeholder: s.isTr
                    ? 'Sorununuzu veya talebinizi ayrıntılı yazın...'
                    : 'Describe your issue or request in detail...',
                minLines: 4,
                maxLines: 8,
              ),
            ),
          ],
        ),
        if (_formError != null) ...[
          const SizedBox(height: 12),
          Text(
            _formError!,
            style: const TextStyle(
              color: CupertinoColors.systemRed,
              fontSize: 14,
            ),
          ),
        ],
        const SizedBox(height: 18),
        HigPointer(
          enabled: !_submitting,
          child: CupertinoButton.filled(
            onPressed: _submitting ? null : _submitTicket,
            child: _submitting
                ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                : Text(
                    '${s.isTr ? 'Ticket Gönder' : 'Submit Ticket'} ${_category.localizedPrefixBadge(s.isTr)}',
                  ),
          ),
        ),
        if (!_isLoggedIn &&
            (widget.showPasswordResetCodeShortcut ||
                _category == TicketCategory.passwordReset)) ...[
          const SizedBox(height: 12),
          HigPointer(
            child: CupertinoButton(
              padding: const EdgeInsets.symmetric(vertical: 8),
              onPressed: _openPasswordResetCodeSheet,
              child: Text(
                s.isTr
                    ? 'Moderatör tarafından verilen bir koda mı sahipsiniz?'
                    : 'Have a reset code from a moderator?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _openPasswordResetCodeSheet() {
    final s = AppStrings.of(context);
    final userCtrl =
        TextEditingController(text: _requestedUsernameCtrl.text.trim());
    final codeCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();
    var obscure = true;
    var busy = false;
    String? modalError;

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            middle: Text(
              s.isTr ? 'Kod ile Şifre Sıfırla' : 'Reset Password with Code',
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
                            ? 'Moderatör tarafından verilen kod yalnızca hedef kullanıcı adına bağlıdır ve tek kullanımlıktır. Şifre sıfırlandığında yeni E2EE anahtar kasanız oluşturulur.'
                            : 'This moderator-issued code is single-use and locked to your username. A new E2EE key vault is created after resetting.',
                      ),
                      children: [
                        CupertinoTextFormFieldRow(
                          controller: userCtrl,
                          prefix: Text(s.isTr ? 'Kullanıcı Adı' : 'Username'),
                          placeholder: s.isTr ? '@kullanici_adi' : '@username',
                          autocorrect: false,
                          textAlign: TextAlign.end,
                          enabled: !busy,
                        ),
                        CupertinoTextFormFieldRow(
                          controller: codeCtrl,
                          prefix: Text(s.isTr ? 'Mod Kodu' : 'Mod Code'),
                          placeholder: 'RST-XXXXXXXX',
                          autocorrect: false,
                          textAlign: TextAlign.end,
                          enabled: !busy,
                        ),
                        CupertinoFormRow(
                          prefix: Text(s.newPassword),
                          child: Row(
                            children: [
                              Expanded(
                                child: CupertinoTextField.borderless(
                                  controller: newPassCtrl,
                                  placeholder: s.isTr
                                      ? 'En az 6 karakter'
                                      : 'At least 6 characters',
                                  obscureText: obscure,
                                  textAlign: TextAlign.end,
                                  enabled: !busy,
                                ),
                              ),
                              CupertinoButton(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                minimumSize: const Size(28, 28),
                                onPressed: () =>
                                    setModalState(() => obscure = !obscure),
                                child: Icon(
                                  obscure
                                      ? CupertinoIcons.eye
                                      : CupertinoIcons.eye_slash,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                        CupertinoTextFormFieldRow(
                          controller: confirmPassCtrl,
                          prefix: Text(s.passwordConfirm),
                          placeholder: s.isTr
                              ? 'Şifreyi tekrarlayın'
                              : 'Repeat password',
                          obscureText: obscure,
                          textAlign: TextAlign.end,
                          enabled: !busy,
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
                    const SizedBox(height: 18),
                    HigPointer(
                      enabled: !busy,
                      child: CupertinoButton.filled(
                        onPressed: busy
                            ? null
                            : () async {
                                if (newPassCtrl.text != confirmPassCtrl.text) {
                                  setModalState(
                                    () => modalError = s.isTr
                                        ? 'Yeni şifreler birbiriyle eşleşmiyor.'
                                        : 'New passwords do not match.',
                                  );
                                  return;
                                }
                                setModalState(() {
                                  busy = true;
                                  modalError = null;
                                });
                                try {
                                  await widget.authService
                                      .resetPasswordWithModCode(
                                    username: userCtrl.text,
                                    resetCode: codeCtrl.text,
                                    newPassword: newPassCtrl.text,
                                    creatingKeysLabel: s.creatingKeys,
                                    unlockingLabel: s.unlockingVault,
                                  );
                                  if (!ctx.mounted) return;
                                  Navigator.of(ctx).pop();
                                  if (!mounted) return;
                                  Navigator.of(context).maybePop();
                                  widget.onPasswordResetSuccess?.call();
                                } on AuthExceptionFriendly catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(() => modalError = e.message);
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setModalState(
                                        () => modalError = e.toString());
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
                                    ? 'Şifreyi Güncelle ve Giriş Yap'
                                    : 'Update Password & Sign In',
                              ),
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

  Widget _buildListTab() {
    final s = AppStrings.of(context);
    final guestEntries = _savedGuestRefs
        .where((ref) => _guestTicketsByCode.containsKey(ref.ticketCode))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        if (!_isLoggedIn) ...[
          CupertinoListSection.insetGrouped(
            margin: EdgeInsets.zero,
            header: Text(
              s.isTr ? 'KOD İLE TICKET SORGULA' : 'LOOK UP TICKET BY CODE',
            ),
            children: [
              CupertinoTextFormFieldRow(
                controller: _lookupCodeCtrl,
                prefix: Text(s.isTr ? 'Ticket Kodu' : 'Ticket Code'),
                placeholder: s.isTr ? 'Örn. TKT-0001' : 'e.g. TKT-0001',
                textAlign: TextAlign.end,
              ),
              CupertinoTextFormFieldRow(
                controller: _lookupAccessCtrl,
                prefix: Text(s.isTr ? 'Erişim Kodu' : 'Access Code'),
                placeholder: s.isTr ? '12 haneli kod' : '12-char code',
                textAlign: TextAlign.end,
              ),
            ],
          ),
          const SizedBox(height: 10),
          HigPointer(
            enabled: !_loadingList,
            child: CupertinoButton(
              color: CupertinoColors.secondarySystemGroupedBackground
                  .resolveFrom(context),
              onPressed: _loadingList ? null : _lookupGuestTicket,
              child: Text(s.isTr ? 'Ticket Sorgula' : 'Look Up Ticket'),
            ),
          ),
          const SizedBox(height: 18),
        ],
        if (_listError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _listError!,
              style: const TextStyle(
                color: CupertinoColors.systemRed,
                fontSize: 13,
              ),
            ),
          ),
        if (_loadingList)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CupertinoActivityIndicator()),
          )
        else if (_isLoggedIn && _myTickets.isEmpty)
          _emptyTicketsBox(
            s.isTr
                ? 'Henüz açılmış bir destek ticketınız yok.'
                : 'You have not opened any support tickets yet.',
          )
        else if (!_isLoggedIn && guestEntries.isEmpty)
          _emptyTicketsBox(
            s.isTr
                ? 'Bu tarayıcıda kayıtlı misafir ticketı yok. Yukarıdan yeni ticket açabilir veya kod ile sorgulayabilirsiniz.'
                : 'No guest tickets saved in this browser. Create a ticket or look one up above.',
          )
        else if (_isLoggedIn)
          ..._myTickets.map(
            (t) => _TicketSummaryCard(
              ticket: t,
              onTap: () => _openTicketDetail(t),
            ),
          )
        else
          ...guestEntries.map((ref) {
            final t = _guestTicketsByCode[ref.ticketCode]!;
            return _TicketSummaryCard(
              ticket: t,
              accessCodeHint: ref.accessCode,
              onTap: () =>
                  _openTicketDetail(t, guestAccessCode: ref.accessCode),
            );
          }),
      ],
    );
  }

  Widget _emptyTicketsBox(String text) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: CupertinoColors.secondarySystemGroupedBackground
            .resolveFrom(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: CupertinoColors.secondaryLabel.resolveFrom(context),
        ),
      ),
    );
  }
}

class _TicketSummaryCard extends StatelessWidget {
  final SupportTicket ticket;
  final String? accessCodeHint;
  final VoidCallback onTap;

  const _TicketSummaryCard({
    required this.ticket,
    this.accessCodeHint,
    required this.onTap,
  });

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
    final modBanner =
        ticket.localizedModAnsweredBanner(AppStrings.of(context).isTr);
    final baseBg =
        CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
    return HigHoverSurface(
      onTap: onTap,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      baseColor: baseBg,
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
                    ticket.category
                        .localizedPrefixBadge(AppStrings.of(context).isTr),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: CupertinoColors.systemBlue,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  ticket.ticketCode,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
                    ticket.localizedStatusLabel(AppStrings.of(context).isTr),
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
            const SizedBox(height: 8),
            if (modBanner != null) ...[
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: CupertinoColors.systemGreen.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.checkmark_seal_fill,
                      size: 14,
                      color: CupertinoColors.systemGreen,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        modBanner,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.systemGreen,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const ModBadge(fontSize: 9.5),
                  ],
                ),
              ),
            ],
            Row(
              children: [
                Text(
                  AppStrings.of(context).isTr
                      ? '${ticket.messages.length} yanıt'
                      : '${ticket.messages.length} replies',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                  ),
                ),
                if (accessCodeHint != null) ...[
                  const SizedBox(width: 10),
                  Text(
                    'Erişim: $accessCodeHint',
                    style: TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.tertiaryLabel.resolveFrom(context),
                    ),
                  ),
                ],
                const Spacer(),
                const Icon(
                  CupertinoIcons.chevron_right,
                  size: 16,
                  color: CupertinoColors.systemGrey,
                ),
              ],
            ),
          ],
        ),
      );
  }
}

class _TicketDetailScreen extends StatefulWidget {
  final SupportTicket initialTicket;
  final String? guestAccessCode;
  final VoidCallback onUpdated;

  const _TicketDetailScreen({
    required this.initialTicket,
    this.guestAccessCode,
    required this.onUpdated,
  });

  @override
  State<_TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<_TicketDetailScreen> {
  late SupportTicket _ticket;
  final _replyCtrl = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ticket = widget.initialTicket;
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendReply() async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final SupportTicket updated;
      if (widget.guestAccessCode != null) {
        updated = await SupportService.replyGuestTicket(
          ticketCode: _ticket.ticketCode,
          accessCode: widget.guestAccessCode!,
          body: text,
        );
      } else {
        updated = await SupportService.replyMyTicket(
          ticketId: _ticket.id,
          body: text,
        );
      }
      _replyCtrl.clear();
      if (mounted) {
        setState(() => _ticket = updated);
        widget.onUpdated();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String? _extractInviteCode(String text) {
    final match = RegExp(r'\b(EKIP-[A-Z0-9]{8})\b').firstMatch(text);
    return match?.group(1);
  }

  String? _extractResetCode(String text) {
    final match = RegExp(r'\b(RST-[A-Z0-9]{8})\b').firstMatch(text);
    return match?.group(1);
  }

  @override
  Widget build(BuildContext context) {
    final isClosed = _ticket.status == 'closed';
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text('${_ticket.ticketCode} · ${_ticket.statusLabel}'),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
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
                              '${_ticket.category.localizedPrefixBadge(AppStrings.of(context).isTr)} ${_ticket.subject}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (_ticket.requestedUsername != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                'İstenen Kullanıcı Adı: @${_ticket.requestedUsername}',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.systemBlue,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            LinkifiedText(
                              text: _ticket.description,
                              style: const TextStyle(fontSize: 14.5),
                            ),
                            if (_ticket.modAnsweredBannerText != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: CupertinoColors.systemGreen
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      CupertinoIcons.checkmark_seal_fill,
                                      size: 15,
                                      color: CupertinoColors.systemGreen,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _ticket.localizedModAnsweredBanner(
                                              AppStrings.of(context).isTr,
                                            ) ??
                                            '',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: CupertinoColors.systemGreen,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    const ModBadge(fontSize: 9.5),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_ticket.messages.isEmpty)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              AppStrings.of(context).isTr
                                  ? 'Moderatör yanıtı bekleniyor...'
                                  : 'Waiting for moderator reply...',
                              style: TextStyle(
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                          ),
                        )
                      else
                        ..._ticket.messages.map((m) {
                          final invite = _extractInviteCode(m.body);
                          final resetCode = _extractResetCode(m.body);
                          return Container(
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
                                if (invite != null) ...[
                                  const SizedBox(height: 8),
                                  HigPointer(
                                    child: CupertinoButton(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      minimumSize: const Size(0, 30),
                                      color: CupertinoColors.systemBlue,
                                      onPressed: () {
                                        Clipboard.setData(
                                            ClipboardData(text: invite));
                                      },
                                      child: Text(
                                        AppStrings.of(context).isTr
                                            ? 'Davet Kodunu Kopyala: $invite'
                                            : 'Copy Invite Code: $invite',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: CupertinoColors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (resetCode != null) ...[
                                  const SizedBox(height: 8),
                                  HigPointer(
                                    child: CupertinoButton(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      minimumSize: const Size(0, 30),
                                      color: CupertinoColors.systemOrange,
                                      onPressed: () {
                                        Clipboard.setData(
                                            ClipboardData(text: resetCode));
                                      },
                                      child: Text(
                                        AppStrings.of(context).isTr
                                            ? 'Sıfırlama Kodunu Kopyala: $resetCode'
                                            : 'Copy Reset Code: $resetCode',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: CupertinoColors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        }),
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
                if (!isClosed)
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
                                ? 'Yanıt yazın...'
                                : 'Write a reply...',
                            maxLines: 4,
                            minLines: 1,
                          ),
                        ),
                        const SizedBox(width: 8),
                        HigPointer(
                          enabled: !_sending,
                          child: CupertinoButton.filled(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            onPressed: _sending ? null : _sendReply,
                            child: _sending
                                ? const CupertinoActivityIndicator(
                                    color: CupertinoColors.white,
                                  )
                                : Text(AppStrings.of(context).isTr ? 'Gönder' : 'Send'),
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
