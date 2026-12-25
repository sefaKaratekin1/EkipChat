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

  factory FriendlyError.from(Object error) {
    if (error is FriendlyError) {
      return error;
    }
    if (error is AuthExceptionFriendly) {
      return FriendlyError(message: error.message);
    }
    if (error is PostgrestException) {
      final raw = error.toString();
      return FriendlyError(
        message: _humanizePostgresMessage(error.message),
        technicalDetails: raw,
      );
    }
    if (error is AuthException) {
      final raw = error.toString();
      return FriendlyError(
        message: _humanizeAuthMessage(error.message),
        technicalDetails: raw,
      );
    }
    if (error is FunctionException) {
      final raw = error.toString();
      return FriendlyError(
        message: _extractFunctionMessage(error.details),
        technicalDetails: raw,
      );
    }

    final raw = error.toString().trim();
    if (raw.startsWith('PostgrestException(')) {
      final inner = _extractFieldMessage(raw);
      return FriendlyError(
        message: _humanizePostgresMessage(inner ?? raw),
        technicalDetails: raw,
      );
    }
    if (raw.startsWith('AuthApiException(') ||
        raw.startsWith('AuthException(')) {
      final inner = _extractFieldMessage(raw);
      return FriendlyError(
        message: _humanizeAuthMessage(inner ?? raw),
        technicalDetails: raw,
      );
    }
    if (raw.startsWith('Exception: ')) {
      final stripped = raw.substring('Exception: '.length).trim();
      return FriendlyError(
        message: stripped.isEmpty ? raw : stripped,
        technicalDetails: raw,
      );
    }

    return FriendlyError(message: raw);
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

  static String _humanizePostgresMessage(String rawMessage) {
    final msg = rawMessage.trim();
    final lower = msg.toLowerCase();
    if (lower.contains('permission denied')) {
      return 'Bu işlem için yetkiniz yok.';
    }
    if (lower.contains('row-level security')) {
      return 'Bu işlem güvenlik kuralları gereği engellendi.';
    }
    if (lower.contains('duplicate key')) {
      return 'Bu kayıt zaten mevcut.';
    }
    return msg.isEmpty ? 'Beklenmeyen bir veritabanı hatası oluştu.' : msg;
  }

  static String _humanizeAuthMessage(String rawMessage) {
    final msg = rawMessage.trim();
    final lower = msg.toLowerCase();
    if (lower.contains('same_password') ||
        lower.contains('different from the old password')) {
      return 'Yeni şifre mevcut şifrenizden farklı olmalıdır.';
    }
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid_credentials')) {
      return 'Kullanıcı adı veya şifre hatalı.';
    }
    if (lower.contains('weak_password') ||
        lower.contains('password should be at least')) {
      return 'Şifre çok zayıf. En az 6 karakterli daha güçlü bir şifre girin.';
    }
    if (lower.contains('rate limit') || lower.contains('too many requests')) {
      return 'Çok fazla deneme yapıldı. Lütfen biraz bekleyin.';
    }
    return msg.isEmpty ? 'Kimlik doğrulama sırasında bir hata oluştu.' : msg;
  }

  static String _extractFunctionMessage(Object? details) {
    if (details is Map) {
      final err = details['error'] ?? details['message'];
      if (err is String && err.trim().isNotEmpty) {
        return err.trim();
      }
    } else if (details is String && details.trim().isNotEmpty) {
      return details.trim();
    }
    return 'Sunucu isteği başarısız oldu.';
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
  final friendly = FriendlyError.from(error);
  final s = AppStrings.of(context);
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
