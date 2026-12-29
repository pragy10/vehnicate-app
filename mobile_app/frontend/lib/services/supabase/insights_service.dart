import 'package:firebase_auth/firebase_auth.dart';
import 'package:vehnway/core/constants/app_config.dart';
import 'package:vehnway/models/drive_model.dart';
import 'package:vehnway/utils/app_logger.dart';

import 'supabase_core_service.dart';
import 'supabase_drive_service.dart';

class LeaderboardEntry {
  const LeaderboardEntry({
    required this.rank,
    required this.code,
    required this.region,
    required this.value,
  });

  final int rank;

  /// First letters of a scrambled id; the dashboard's names use the same.
  final String code;
  final String region;
  final double value;

  factory LeaderboardEntry.fromJson(Map<String, dynamic> j) => LeaderboardEntry(
    rank: (j['rank'] as num?)?.toInt() ?? 0,
    code: _code(j['animation_key'] as String? ?? ''),
    region: [
      j['region'],
      j['region_state'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(', '),
    value: (j['value'] as num?)?.toDouble() ?? 0,
  );

  static String _code(String key) =>
      key.substring(0, key.length < 4 ? key.length : 4).toUpperCase();
}

/// Read-only queries behind the Insights section. Nothing here writes.
class InsightsService {
  static final InsightsService _instance = InsightsService._internal();
  factory InsightsService() => _instance;
  InsightsService._internal();

  final _core = SupabaseCoreService();

  /// Every trip the signed-in user recorded (by Firebase uid), newest first.
  Future<List<Drive>> tripsForUser() async {
    final rows = await SupabaseDriveService().fetchUserDrives();
    return Drive.listFromJson(rows);
  }

  final _roadEvents = <String, int>{};

  /// How many road events were found on [trips] together: the same ones each
  /// trip's own page counts. (`sessions.road_defects` stays 0.) Throws if they
  /// can't be loaded.
  Future<int> roadEventTotal(List<Drive> trips) async {
    final missing = [
      for (final t in trips)
        if (!_roadEvents.containsKey(t.tripId)) t.tripId,
    ];
    var found = const <String, int>{};
    if (missing.isNotEmpty) {
      final client = await _core.getAuthenticatedClient();
      found = await countBySession(
        missing,
        (ids, from, to) => client
            .from('imu_events')
            .select('session_id')
            .inFilter('session_id', ids)
            .order('session_id', ascending: true)
            .order('start_time', ascending: true)
            .range(from, to),
      );
      // Trips without events are asked for again: they may still be waiting
      // for the server.
      for (final t in trips) {
        final n = found[t.tripId];
        if (n != null && t.processed) _roadEvents[t.tripId] = n;
      }
    }
    return trips.fold<int>(
      0,
      (sum, t) => sum + (_roadEvents[t.tripId] ?? found[t.tripId] ?? 0),
    );
  }

  /// Counts rows per session. [page] returns rows [from]..[to] (inclusive) for
  /// some of the [ids]; PostgREST gives at most 1000 at a time.
  static Future<Map<String, int>> countBySession(
    List<String> ids,
    Future<List<Map<String, dynamic>>> Function(
      List<String> ids,
      int from,
      int to,
    )
    page,
  ) async {
    const pageSize = 1000, idsPerRequest = 100;
    final counts = <String, int>{};
    for (var i = 0; i < ids.length; i += idsPerRequest) {
      final some = ids.skip(i).take(idsPerRequest).toList();
      for (var from = 0; ; from += pageSize) {
        final rows = await page(some, from, from + pageSize - 1);
        for (final r in rows) {
          final id = r['session_id'] as String;
          counts[id] = (counts[id] ?? 0) + 1;
        }
        if (rows.length < pageSize) break;
      }
    }
    return counts;
  }

  Future<List<String>> leaderboardRegions() async {
    try {
      final client = await _core.getAuthenticatedClient();
      final rows = await client.rpc('public_leaderboard_regions');
      return [
        for (final r in List<Map<String, dynamic>>.from(rows))
          if (r['region'] is String && (r['region'] as String).isNotEmpty)
            r['region'] as String,
      ];
    } catch (e, s) {
      AppLogger.error('Insights: regions fetch failed', e, s);
      return [];
    }
  }

  /// The user's own total for a leaderboard [metric], counted the same way.
  Future<double?> myTotal(String metric) async {
    if (metric == 'trip_time') {
      final trips = await tripsForUser();
      return trips.fold<double>(0, (sum, t) {
        final seconds = t.duration.inSeconds;
        return seconds > 0 ? sum + seconds : sum;
      });
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    final client = await _core.getAuthenticatedClient();
    final row =
        await client
            .from(AppConfig.tableUserDetails)
            .select(metric)
            .eq('firebaseuid', uid)
            .maybeSingle();
    return (row?[metric] as num?)?.toDouble();
  }

  /// [metric]: distance | frozen_ellar | liquid_ellar | trip_time.
  Future<List<LeaderboardEntry>> leaderboard({
    required String metric,
    String? region,
  }) async {
    final client = await _core.getAuthenticatedClient();
    final rows = await client.rpc(
      'get_public_leaderboard',
      params: {
        'p_metric': metric,
        'p_scope': region == null ? 'global' : 'regional',
        'p_region': region,
      },
    );
    return [
      for (final r in List<Map<String, dynamic>>.from(rows).take(10))
        LeaderboardEntry.fromJson(r),
    ];
  }
}
