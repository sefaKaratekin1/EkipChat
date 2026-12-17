import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';

class SavedGuestTicket {
  final String ticketCode;
  final String accessCode;
  final String subject;
  final String categoryDb;

  const SavedGuestTicket({
    required this.ticketCode,
    required this.accessCode,
    required this.subject,
    required this.categoryDb,
  });

  Map<String, dynamic> toJson() => {
        'ticket_code': ticketCode,
        'access_code': accessCode,
        'subject': subject,
        'category': categoryDb,
      };

  factory SavedGuestTicket.fromJson(Map<String, dynamic> json) {
    return SavedGuestTicket(
      ticketCode: json['ticket_code'] as String? ?? '',
      accessCode: json['access_code'] as String? ?? '',
      subject: json['subject'] as String? ?? '',
      categoryDb: json['category'] as String? ?? 'other',
    );
  }
}

/// Parameterized RPC wrapper for the support ticket and mod invite system.
class SupportService {
  SupportService._();

  static const String _prefSavedGuestTickets = 'ekipchat_saved_guest_tickets_v1';

  static SupabaseClient get _client => Supabase.instance.client;

  static Future<T> _retryTransient<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      final msg = e.toString();
      final isTransient = msg.contains('Failed to fetch') ||
          msg.contains('ClientException') ||
          msg.contains('SocketException');
      if (!isTransient) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      return await fn();
    }
  }

  static Future<CreatedTicketResult> createTicket({
    required TicketCategory category,
    required String subject,
    required String description,
    required String contactName,
    String? requestedUsername,
  }) async {
    final res = await _client.rpc<dynamic>(
      'create_support_ticket',
      params: {
        'p_category': category.dbValue,
        'p_subject': subject.trim(),
        'p_description': description.trim(),
        'p_contact_name': contactName.trim(),
        'p_requested_username': (requestedUsername?.trim().isNotEmpty == true)
            ? requestedUsername!.trim().toLowerCase()
            : null,
      },
    );

    final map = Map<String, dynamic>.from(res as Map);
    final ticket =
        SupportTicket.fromMap(Map<String, dynamic>.from(map['ticket'] as Map));
    final accessCode = map['access_code'] as String? ?? '';
    return CreatedTicketResult(ticket: ticket, accessCode: accessCode);
  }

  static Future<SupportTicket?> getGuestTicket({
    required String ticketCode,
    required String accessCode,
  }) async {
    final res = await _client.rpc<dynamic>(
      'get_guest_ticket',
      params: {
        'p_ticket_code': ticketCode.trim().toUpperCase(),
        'p_access_code': accessCode.trim().toUpperCase(),
      },
    );
    if (res == null) return null;
    return SupportTicket.fromMap(Map<String, dynamic>.from(res as Map));
  }

  static Future<SupportTicket> replyGuestTicket({
    required String ticketCode,
    required String accessCode,
    required String body,
  }) async {
    final res = await _client.rpc<dynamic>(
      'reply_guest_ticket',
      params: {
        'p_ticket_code': ticketCode.trim().toUpperCase(),
        'p_access_code': accessCode.trim().toUpperCase(),
        'p_body': body.trim(),
      },
    );
    return SupportTicket.fromMap(Map<String, dynamic>.from(res as Map));
  }

  static Future<List<SupportTicket>> listMyTickets() async {
    final res = await _retryTransient(
      () => _client.rpc<dynamic>('list_my_tickets'),
    );
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((m) => SupportTicket.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  static Future<SupportTicket> replyMyTicket({
    required String ticketId,
    required String body,
  }) async {
    final res = await _client.rpc<dynamic>(
      'reply_my_ticket',
      params: {
        'p_ticket_id': ticketId,
        'p_body': body.trim(),
      },
    );
    return SupportTicket.fromMap(Map<String, dynamic>.from(res as Map));
  }

  static Future<List<SupportTicket>> modListTickets({
    String? status,
    TicketCategory? category,
  }) async {
    final res = await _retryTransient(
      () => _client.rpc<dynamic>(
        'mod_list_tickets',
        params: {
          'p_status': status,
          'p_category': category?.dbValue,
        },
      ),
    );
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((m) => SupportTicket.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  static Future<SupportTicket> modReplyTicket({
    required String ticketId,
    required String body,
    String newStatus = 'answered',
  }) async {
    final res = await _client.rpc<dynamic>(
      'mod_reply_ticket',
      params: {
        'p_ticket_id': ticketId,
        'p_body': body.trim(),
        'p_new_status': newStatus,
      },
    );
    return SupportTicket.fromMap(Map<String, dynamic>.from(res as Map));
  }

  static Future<SupportTicket> modUpdateTicketStatus({
    required String ticketId,
    required String status,
  }) async {
    final res = await _client.rpc<dynamic>(
      'mod_update_ticket_status',
      params: {
        'p_ticket_id': ticketId,
        'p_status': status,
      },
    );
    return SupportTicket.fromMap(Map<String, dynamic>.from(res as Map));
  }

  static Future<IssuedInviteResult> modIssueWebInvite({
    required String ticketId,
    String? allowedUsername,
  }) async {
    final cleanUser = allowedUsername?.trim().toLowerCase();
    final res = await _client.rpc<dynamic>(
      'mod_issue_web_invite',
      params: {
        'p_ticket_id': ticketId,
        'p_allowed_username':
            (cleanUser != null && cleanUser.isNotEmpty) ? cleanUser : null,
      },
    );
    final map = Map<String, dynamic>.from(res as Map);
    return IssuedInviteResult(
      inviteCode: map['invite_code'] as String? ?? '',
      allowedUsername: map['allowed_username'] as String?,
      ticket: SupportTicket.fromMap(
        Map<String, dynamic>.from(map['ticket'] as Map),
      ),
    );
  }

  static Future<IssuedPasswordResetResult> modIssuePasswordResetCode({
    required String ticketId,
    String? targetUsername,
  }) async {
    final cleanUser = targetUsername?.trim().toLowerCase();
    final res = await _client.rpc<dynamic>(
      'mod_issue_password_reset_code',
      params: {
        'p_ticket_id': ticketId,
        'p_target_username':
            (cleanUser != null && cleanUser.isNotEmpty) ? cleanUser : null,
      },
    );
    final map = Map<String, dynamic>.from(res as Map);
    return IssuedPasswordResetResult(
      resetCode: map['reset_code'] as String? ?? '',
      targetUsername: map['target_username'] as String? ?? '',
      ticket: SupportTicket.fromMap(
        Map<String, dynamic>.from(map['ticket'] as Map),
      ),
    );
  }

  static Future<List<SavedGuestTicket>> loadSavedGuestTickets() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefSavedGuestTickets);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => SavedGuestTicket.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.ticketCode.isNotEmpty && e.accessCode.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveGuestTicket(SavedGuestTicket item) async {
    final existing = await loadSavedGuestTickets();
    final updated = [
      item,
      ...existing.where((e) => e.ticketCode != item.ticketCode),
    ].take(20).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefSavedGuestTickets,
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
  }
}
