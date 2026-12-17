import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/models.dart';

/// Fetches mainstream song search & Turkey Top charts via the `music-proxy` Edge Function
/// and builds Web CORS-safe / mobile preview playback URLs.
class MusicService {
  MusicService._();

  static SupabaseClient get _client => Supabase.instance.client;

  static Future<List<MusicTrack>> fetchPopularTracks() async {
    final res = await _client.functions.invoke(
      'music-proxy',
      body: const {'action': 'popular'},
    );
    return _extractTracks(res);
  }

  static Future<List<MusicTrack>> searchTracks(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      return fetchPopularTracks();
    }
    final res = await _client.functions.invoke(
      'music-proxy',
      body: {'action': 'search', 'query': clean, 'limit': 25},
    );
    return _extractTracks(res);
  }

  static Future<MusicTrack?> lookupTrack(String trackId) async {
    final cleanId = trackId.trim();
    if (cleanId.isEmpty) return null;
    try {
      final res = await _client.functions.invoke(
        'music-proxy',
        body: {'action': 'lookup', 'trackId': cleanId},
      );
      if (res.status >= 400 || res.data is! Map) return null;
      final rawTrack = (res.data as Map)['track'];
      if (rawTrack is! Map) return null;
      final track = MusicTrack.fromMap(Map<String, dynamic>.from(rawTrack));
      return track.trackId.isNotEmpty && track.previewUrl.isNotEmpty ? track : null;
    } catch (_) {
      return null;
    }
  }

  static List<MusicTrack> _extractTracks(FunctionResponse res) {
    if (res.status >= 400 || res.data is! Map) {
      final msg = res.data is Map && (res.data as Map)['error'] is String
          ? (res.data as Map)['error'] as String
          : 'Müzik listesi alınamadı.';
      throw StateError(msg);
    }
    final rawList = (res.data as Map)['tracks'];
    if (rawList is! List) return const [];
    return rawList
        .whereType<Map>()
        .map((m) => MusicTrack.fromMap(Map<String, dynamic>.from(m)))
        .where((t) => t.trackId.isNotEmpty && t.previewUrl.isNotEmpty)
        .toList();
  }

  static String resolvePlaybackUrl({
    required String trackId,
    required String previewUrl,
  }) {
    final base = AppConfig.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final proxyUrl =
        '$base/functions/v1/music-proxy?action=stream&trackId=${Uri.encodeQueryComponent(trackId.trim())}';
    if (kIsWeb) {
      return proxyUrl;
    }
    final cleanPreview = previewUrl.trim();
    return cleanPreview.isNotEmpty ? cleanPreview : proxyUrl;
  }
}
