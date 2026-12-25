import 'package:flutter/cupertino.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/app_strings.dart';
import '../services/auth_service.dart';
import 'hig_hover.dart';

/// Holds a short user-friendly error message alongside optional raw technical details.
class FriendlyError {
  final String message;
  final String? technicalDetails;

  const FriendlyError({
    required this.message,
    this.technicalDetails,
  });

  factory FriendlyError.from(Object error, {bool isTr = true}) {
    if (error is FriendlyError) {
      return FriendlyError(
        message: _translateKnownMessage(error.message, isTr: isTr),
        technicalDetails: error.technicalDetails,
      );
    }
    if (error is AuthExceptionFriendly) {
      return FriendlyError(
        message: _translateKnownMessage(error.message, isTr: isTr),
      );
    }
    if (error is PostgrestException) {
      final raw = error.toString();
      return FriendlyError(
        message: _humanizePostgresMessage(error.message, isTr: isTr),
        technicalDetails: raw,
      );
    }
    if (error is AuthException) {
      final raw = error.toString();
      return FriendlyError(
        message: _humanizeAuthMessage(error.message, isTr: isTr),
        technicalDetails: raw,
      );
    }
    if (error is FunctionException) {
      final raw = error.toString();
      return FriendlyError(
        message: _extractFunctionMessage(error.details, isTr: isTr),
        technicalDetails: raw,
      );
    }

    final raw = error.toString().trim();
    if (raw.startsWith('PostgrestException(')) {
      final inner = _extractFieldMessage(raw);
      return FriendlyError(
        message: _humanizePostgresMessage(inner ?? raw, isTr: isTr),
        technicalDetails: raw,
      );
    }
    if (raw.startsWith('AuthApiException(') ||
        raw.startsWith('AuthException(')) {
      final inner = _extractFieldMessage(raw);
      return FriendlyError(
        message: _humanizeAuthMessage(inner ?? raw, isTr: isTr),
        technicalDetails: raw,
      );
    }
    if (raw.startsWith('Exception: ')) {
      final stripped = raw.substring('Exception: '.length).trim();
      return FriendlyError(
        message: _translateKnownMessage(
          stripped.isEmpty ? raw : stripped,
          isTr: isTr,
        ),
        technicalDetails: raw,
      );
    }

    return FriendlyError(message: _translateKnownMessage(raw, isTr: isTr));
  }

  static String? _extractFieldMessage(String raw) {
    const marker = 'message:';
    final start = raw.indexOf(marker);
    if (start < 0) return null;
    final after = raw.substring(start + marker.length);
    final cutCandidates = <int>[
      after.indexOf(', code:'),
      after.indexOf(', statusCode:'),
      after.indexOf(', details:'),
      after.indexOf(', hint:'),
      after.lastIndexOf(')'),
    ].where((idx) => idx >= 0).toList();
    if (cutCandidates.isEmpty) return after.trim();
    cutCandidates.sort();
    final extracted = after.substring(0, cutCandidates.first).trim();
    return extracted.isEmpty ? null : extracted;
  }

  static String _translateKnownMessage(String rawMessage, {required bool isTr}) {
    final msg = rawMessage.trim();
    final lower = msg.toLowerCase();

    if (lower.contains('demo hesabı') || lower.contains('demo account')) {
      if (lower.contains('sohbet başlatabilir') ||
          lower.contains('start chats')) {
        return isTr
            ? 'Demo hesabı yalnızca moderatörlerle sohbet başlatabilir.'
            : 'The demo account can only start chats with moderators.';
      }
      if (lower.contains('mesaj gönderebilir') ||
          lower.contains('send messages')) {
        return isTr
            ? 'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.'
            : 'The demo account can only send messages to moderators.';
      }
      if (lower.contains('arayabilir') || lower.contains('only call')) {
        return isTr
            ? 'Demo hesabı yalnızca moderatörleri arayabilir.'
            : 'The demo account can only call moderators.';
      }
      if (lower.contains('şifresi değiştirilemez') ||
          lower.contains('password cannot be changed')) {
        return isTr
            ? 'Demo hesabının şifresi değiştirilemez.'
            : 'The demo account password cannot be changed.';
      }
      if (lower.contains('profili değiştirilemez') ||
          lower.contains('profile cannot be edited')) {
        return isTr
            ? 'Demo hesap profili değiştirilemez.'
            : 'The demo account profile cannot be edited.';
      }
      if (lower.contains('hesabı silinemez') ||
          lower.contains('cannot be deleted')) {
        return isTr
            ? 'Demo hesabı silinemez.'
            : 'The demo account cannot be deleted.';
      }
    }

    if (isTr) return msg;

    return switch (msg) {
      'Mevcut şifreniz yanlış.' => 'Your current password is incorrect.',
      'Yeni şifre en az 6 karakter olmalı.' =>
        'New password must be at least 6 characters.',
      'Yeni şifreler birbiriyle eşleşmiyor.' => 'New passwords do not match.',
      'Oturum açık değil.' => 'Not signed in.',
      'Anahtar kasası tuzu alınamadı.' => 'Could not load key vault salt.',
      'Kullanıcı adı veya şifre hatalı.' => 'Invalid username or password.',
      _ => msg,
    };
  }

  static String _humanizePostgresMessage(String rawMessage, {required bool isTr}) {
    final msg = rawMessage.trim();
    final lower = msg.toLowerCase();
    if (lower.contains('demo hesabı') || lower.contains('demo account')) {
      return _translateKnownMessage(msg, isTr: isTr);
    }
    if (lower.contains('permission denied')) {
      return isTr
          ? 'Bu işlem için yetkiniz yok.'
          : 'You do not have permission for this action.';
    }
    if (lower.contains('row-level security')) {
      return isTr
          ? 'Bu işlem güvenlik kuralları gereği engellendi.'
          : 'This action was blocked by security rules.';
    }
    if (lower.contains('duplicate key')) {
      return isTr
          ? 'Bu kayıt zaten mevcut.'
          : 'This record already exists.';
    }
    if (msg.isEmpty) {
      return isTr
          ? 'Beklenmeyen bir veritabanı hatası oluştu.'
          : 'An unexpected database error occurred.';
    }
    return _translateKnownMessage(msg, isTr: isTr);
  }

  static String _humanizeAuthMessage(String rawMessage, {required bool isTr}) {
    final msg = rawMessage.trim();
    final lower = msg.toLowerCase();
    if (lower.contains('same_password') ||
        lower.contains('different from the old password')) {
      return isTr
          ? 'Yeni şifre mevcut şifrenizden farklı olmalıdır.'
          : 'New password must be different from your current password.';
    }
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid_credentials')) {
      return isTr
          ? 'Kullanıcı adı veya şifre hatalı.'
          : 'Invalid username or password.';
    }
    if (lower.contains('weak_password') ||
        lower.contains('password should be at least')) {
      return isTr
          ? 'Şifre çok zayıf. En az 6 karakterli daha güçlü bir şifre girin.'
          : 'Password is too weak. Use at least 6 characters.';
    }
    if (lower.contains('rate limit') || lower.contains('too many requests')) {
      return isTr
          ? 'Çok fazla deneme yapıldı. Lütfen biraz bekleyin.'
          : 'Too many attempts. Please wait a moment and try again.';
    }
    if (msg.isEmpty) {
      return isTr
          ? 'Kimlik doğrulama sırasında bir hata oluştu.'
          : 'An authentication error occurred.';
    }
    return _translateKnownMessage(msg, isTr: isTr);
  }

  static String _extractFunctionMessage(Object? details, {required bool isTr}) {
    if (details is Map) {
      final err = details['error'] ?? details['message'];
      if (err is String && err.trim().isNotEmpty) {
        return _translateKnownMessage(err.trim(), isTr: isTr);
      }
    } else if (details is String && details.trim().isNotEmpty) {
      return _translateKnownMessage(details.trim(), isTr: isTr);
    }
    return isTr ? 'Sunucu isteği başarısız oldu.' : 'Server request failed.';
  }
}

/// Displays a clean error message; tapping once toggles the full raw Postgres/technical error.
class FriendlyErrorText extends StatefulWidget {
  final FriendlyError error;
  final TextAlign textAlign;
  final TextStyle? style;
  final Color? textColor;

  const FriendlyErrorText({
    super.key,
    required this.error,
    this.textAlign = TextAlign.start,
    this.style,
    this.textColor,
  });

  @override
  State<FriendlyErrorText> createState() => _FriendlyErrorTextState();
}

class _FriendlyErrorTextState extends State<FriendlyErrorText> {
  bool _expanded = false;

  @override
  void didUpdateWidget(FriendlyErrorText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.error.message != widget.error.message ||
        oldWidget.error.technicalDetails != widget.error.technicalDetails) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final baseStyle = (widget.style ?? const TextStyle(fontSize: 14)).copyWith(
      color: widget.textColor ?? widget.style?.color,
    );
    final details = widget.error.technicalDetails;

    if (details == null || details.trim().isEmpty) {
      return Text(
        widget.error.message,
        textAlign: widget.textAlign,
        style: baseStyle,
      );
    }

    final align = widget.textAlign == TextAlign.center
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;

    return HigPointer(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _expanded = !_expanded),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: align,
          children: [
            Text(
              widget.error.message,
              textAlign: widget.textAlign,
              style: baseStyle,
            ),
            const SizedBox(height: 4),
            Text(
              _expanded ? s.tapToHideDetails : s.tapForTechnicalDetails,
              textAlign: widget.textAlign,
              style: TextStyle(
                fontSize: 11,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
                decoration: TextDecoration.underline,
                decorationColor:
                    CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
            if (_expanded) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: CupertinoColors.tertiarySystemFill.resolveFrom(context),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: Text(
                      details,
                      textAlign: TextAlign.left,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: CupertinoColors.secondaryLabel
                            .resolveFrom(context),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> showFriendlyErrorDialog(
  BuildContext context,
  Object error, {
  String? title,
}) {
  final s = AppStrings.of(context);
  final friendly = FriendlyError.from(error, isTr: s.isTr);
  return showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title ?? s.errorTitle),
      content: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: FriendlyErrorText(
          error: friendly,
          textAlign: TextAlign.center,
          textColor: CupertinoColors.label.resolveFrom(ctx),
        ),
      ),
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
