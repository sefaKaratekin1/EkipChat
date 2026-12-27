import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import 'profanity_filter_service.dart';

/// Shared cache and RPC client for Feed and Group polls.
class PollService extends ChangeNotifier {
  PollService._();

  static final PollService instance = PollService._();

  SupabaseClient get _client => Supabase.instance.client;

  final Map<String, PollItem> _polls = {};
  final Set<String> _inFlight = {};
  final Set<String> _pendingRealtimeRefresh = {};
  String? _cachedForUserId;
  RealtimeChannel? _votesChannel;
  Timer? _realtimeDebounce;

  void _ensureUserCacheScope() {
    final uid = _client.auth.currentUser?.id;
    if (uid != _cachedForUserId) {
      _cachedForUserId = uid;
      _polls.clear();
      _inFlight.clear();
      _pendingRealtimeRefresh.clear();
      _realtimeDebounce?.cancel();
      _votesChannel?.unsubscribe();
      _votesChannel = null;
    }
  }

  void _ensureRealtimeSubscribed() {
    final uid = _client.auth.currentUser?.id;
    if (uid == null || _votesChannel != null) return;
    try {
      _votesChannel = _client.channel('ekipchat-poll-votes-$uid')
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'poll_votes',
          callback: (payload) {
            final rawPollId = (payload.newRecord['poll_id'] ??
                    payload.oldRecord['poll_id'])
                ?.toString();
            if (rawPollId == null || !_polls.containsKey(rawPollId)) return;
            _pendingRealtimeRefresh.add(rawPollId);
            _realtimeDebounce?.cancel();
            _realtimeDebounce = Timer(const Duration(milliseconds: 350), () {
              final ids = _pendingRealtimeRefresh.toList();
              _pendingRealtimeRefresh.clear();
              if (ids.isNotEmpty) {
                unawaited(fetchPolls(ids, force: true));
              }
            });
          },
        )
        ..subscribe();
    } catch (_) {}
  }

  PollItem? getPoll(String pollId) {
    _ensureUserCacheScope();
    return _polls[pollId];
  }

  Future<void> ensureLoaded(String pollId) async {
    _ensureUserCacheScope();
    if (pollId.isEmpty) return;
    if (_polls.containsKey(pollId) || _inFlight.contains(pollId)) return;
    await fetchPolls([pollId]);
  }

  Future<void> fetchPolls(
    Iterable<String> pollIds, {
    bool force = false,
  }) async {
    _ensureUserCacheScope();
    if (_client.auth.currentUser == null) return;
    _ensureRealtimeSubscribed();

    final toFetch = pollIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .where((id) => force || (!_polls.containsKey(id) && !_inFlight.contains(id)))
        .toList();
    if (toFetch.isEmpty) return;

    _inFlight.addAll(toFetch);
    try {
      final res = await _client.rpc<dynamic>(
        'get_polls_summary',
        params: {'p_poll_ids': toFetch},
      );
      if (res is List) {
        var changed = false;
        for (final raw in res) {
          if (raw is Map) {
            final item = PollItem.fromMap(Map<String, dynamic>.from(raw));
            if (item.id.isNotEmpty) {
              _polls[item.id] = item;
              changed = true;
            }
          }
        }
        if (changed) notifyListeners();
      }
    } catch (_) {
    } finally {
      _inFlight.removeAll(toFetch);
    }
  }

  Future<PollItem> createPoll({
    required String contextType,
    required String question,
    required List<String> options,
    required bool showVoters,
    required bool allowMultiple,
    DateTime? closesAt,
    String? feedPostId,
    String? conversationId,
  }) async {
    _ensureUserCacheScope();
    _ensureRealtimeSubscribed();

    final cleanQuestion = question.trim();
    if (cleanQuestion.isEmpty || cleanQuestion.length > 200) {
      throw ArgumentError('Anket sorusu 1-200 karakter arasında olmalıdır.');
    }
    final qCheck = ProfanityFilterService.checkBlockedContent(cleanQuestion);
    if (qCheck.isBlocked) {
      throw ArgumentError(
        qCheck.reason ?? 'Uygunsuz ifadeler içeren anket oluşturulamaz.',
      );
    }

    final cleanOptions = <String>[];
    for (final rawOpt in options) {
      final opt = rawOpt.trim();
      if (opt.isEmpty) continue;
      if (opt.length > 80) {
        throw ArgumentError('Her seçenek en fazla 80 karakter olabilir.');
      }
      final oCheck = ProfanityFilterService.checkBlockedContent(opt);
      if (oCheck.isBlocked) {
        throw ArgumentError(
          oCheck.reason ?? 'Uygunsuz ifadeler içeren seçenek eklenemez.',
        );
      }
      cleanOptions.add(opt);
    }
    if (cleanOptions.length < 2) {
      throw ArgumentError('En az 2 seçenek eklemelisiniz.');
    }
    if (cleanOptions.length > 6) {
      throw ArgumentError('En fazla 6 seçenek ekleyebilirsiniz.');
    }

    final res = await _client.rpc<dynamic>(
      'create_poll',
      params: {
        'p_context_type': contextType,
        'p_question': cleanQuestion,
        'p_options': cleanOptions,
        'p_show_voters': showVoters,
        'p_allow_multiple': allowMultiple,
        'p_closes_at': closesAt?.toUtc().toIso8601String(),
        'p_feed_post_id': feedPostId,
        'p_conversation_id': conversationId,
      },
    );
    if (res is! Map) {
      throw StateError('Anket oluşturulamadı.');
    }
    final item = PollItem.fromMap(Map<String, dynamic>.from(res));
    _polls[item.id] = item;
    notifyListeners();
    return item;
  }

  Future<PollItem> vote({
    required String pollId,
    required String optionId,
  }) async {
    _ensureUserCacheScope();
    final res = await _client.rpc<dynamic>(
      'vote_poll',
      params: {
        'p_poll_id': pollId,
        'p_option_id': optionId,
      },
    );
    if (res is! Map) {
      throw StateError('Oy kaydedilemedi.');
    }
    final updated = PollItem.fromMap(Map<String, dynamic>.from(res));
    _polls[updated.id] = updated;
    notifyListeners();
    return updated;
  }

  Future<List<PollOptionVoters>> fetchVoters(String pollId) async {
    final res = await _client.rpc<dynamic>(
      'get_poll_voters',
      params: {'p_poll_id': pollId},
    );
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((m) => PollOptionVoters.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  void dispose() {
    _realtimeDebounce?.cancel();
    _votesChannel?.unsubscribe();
    super.dispose();
  }
}
