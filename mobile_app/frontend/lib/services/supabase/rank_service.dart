import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:vehnway/services/supabase/supabase_core_service.dart';

/// One of the five things drivers are ranked on, with its milestone badges.
/// Names, targets and pictures are the same as on the dashboard
/// (vehnicate-mvp: apps/user/src/services/ranks.js and utils/badges.js).
class RankCategory {
  const RankCategory({
    required this.key,
    required this.label,
    required this.unit,
    required this.icon,
    required this.titles,
    required this.badges,
    this.decimals = 0,
  });
  final String key;
  final String label;
  final String unit;
  final IconData icon;
  final int decimals;

  /// For #1, the top 5%, the top 25% and everyone else.
  final List<String> titles;

  /// Milestone target and badge name, easiest first.
  final List<(int, String)> badges;

  String image(int index, {required bool earned}) =>
      'assets/images/badges/${key}_$index${earned ? '' : '_locked'}.webp';

  int earned(double value) => badges.where((b) => b.$1 <= value).length;
}

const rankCategories = [
  RankCategory(
    key: 'defects_confirmed',
    label: 'Defects confirmed',
    unit: 'defects',
    icon: Icons.verified_user_outlined,
    titles: [
      'Byomkesh of roads',
      'Sherlock of road defects',
      'Road detective',
      'Road scout',
    ],
    badges: [
      (5, 'Pothole pal'),
      (25, 'Crack finder'),
      (50, 'Cone collector'),
      (100, 'Bump detective'),
      (250, 'Road doctor'),
      (500, 'Night owl'),
      (1000, 'Crater hunter'),
      (2500, 'Road knight'),
      (5000, 'Road legend'),
    ],
  ),
  RankCategory(
    key: 'hexagons_explored',
    label: 'Hexagons explored',
    unit: 'hexagons',
    icon: Icons.hexagon_outlined,
    titles: [
      'Raja Raja Chola of roads',
      'Columbus of roads',
      'Trailblazer',
      'Pathfinder',
    ],
    badges: [
      (50, 'First steps'),
      (100, 'True north'),
      (250, 'Map reader'),
      (500, 'Sharp eyes'),
      (1000, 'Summit seeker'),
      (2500, 'High flyer'),
      (5000, 'Globetrotter'),
      (10000, 'Rocket scout'),
      (25000, 'Cosmic wanderer'),
    ],
  ),
  RankCategory(
    key: 'distance',
    label: 'Distance covered',
    unit: 'km',
    icon: Icons.route_outlined,
    decimals: 1,
    titles: [
      'Vivekananda of roads',
      'Ibn Battuta of roads',
      'Long hauler',
      'Cruiser',
    ],
    badges: [
      (50, 'Rolling out'),
      (100, 'Open road'),
      (250, 'Full tank'),
      (500, 'Road buddy'),
      (1000, 'Coast cruiser'),
      (5000, 'Express'),
      (10000, 'Jet setter'),
      (25000, 'Around the world'),
    ],
  ),
  RankCategory(
    key: 'liquid_ellar',
    label: 'Liquid Ellars',
    unit: 'Ellars',
    icon: Icons.water_drop_outlined,
    decimals: 1,
    titles: [
      'Kubera of roads',
      'Ellar tycoon',
      'Droplet collector',
      'Ellar starter',
    ],
    badges: [
      (10, 'First drop'),
      (50, 'Refresher'),
      (100, 'Bucket brigade'),
      (250, 'Piggy saver'),
      (500, 'Rainmaker'),
      (1000, 'Treasure keeper'),
      (2500, 'Big splash'),
      (5000, 'Ellar royalty'),
    ],
  ),
  RankCategory(
    key: 'journeys',
    label: 'Journeys completed',
    unit: 'journeys',
    icon: Icons.flag_outlined,
    titles: [
      'Sher Shah Suri of roads',
      'Road regular',
      'Weekend wanderer',
      'Trip starter',
    ],
    badges: [
      (5, 'Key holder'),
      (10, 'Coffee run'),
      (25, 'Sunday driver'),
      (50, 'Pack leader'),
      (100, 'Party of 100'),
      (250, 'Memory maker'),
      (500, 'Campfire tales'),
      (1000, 'Road veteran'),
      (2500, 'Forever on the road'),
    ],
  ),
];

final badgeCount = rankCategories.fold<int>(0, (n, c) => n + c.badges.length);

/// The user's place in one category.
class Standing {
  const Standing({required this.value, required this.rank, required this.of});
  final double value;
  final int rank;
  final int of;

  String title(RankCategory c) {
    if (rank == 1) return c.titles[0];
    final top = (rank / math.max(of, rank) * 100).ceil();
    return c.titles[top <= 5
        ? 1
        : top <= 25
        ? 2
        : 3];
  }
}

class RankService {
  static final RankService _instance = RankService._internal();
  factory RankService() => _instance;
  RankService._internal();

  Future<List<Map<String, dynamic>>> _call(
    String name, [
    Map<String, dynamic>? params,
  ]) async {
    final client = await SupabaseCoreService().getAuthenticatedClient();
    final rows = await client.rpc(name, params: params);
    return List<Map<String, dynamic>>.from(rows as List);
  }

  /// By category key. A category without an entry has nothing yet.
  Future<Map<String, Standing>> mine() async => {
    for (final r in await _call('get_my_rank_profile'))
      r['category'] as String: Standing(
        value: (r['my_value'] as num?)?.toDouble() ?? 0,
        rank: (r['my_rank'] as num?)?.toInt() ?? 0,
        of: (r['total_users'] as num?)?.toInt() ?? 0,
      ),
  };

  static int badgesEarned(Map<String, Standing> mine) =>
      rankCategories.fold(0, (n, c) => n + c.earned(mine[c.key]?.value ?? 0));

  /// The user's own row in the ranking of everyone: their code and place.
  Future<({String code, int rank})?> myRow(String metric) async {
    final rows = await _call('get_category_leaderboard', {
      'p_metric': metric,
      'p_limit': 500,
    });
    for (final r in rows) {
      if (r['is_me'] == true) {
        return (
          code: '${r['driver_code'] ?? ''}',
          rank: (r['rank_value'] as num).toInt(),
        );
      }
    }
    return null;
  }

  /// Usernames with the middle starred out ("ro****er"), by driver code.
  Future<Map<String, String>> maskedNames() async => {
    for (final r in await _call('get_masked_names'))
      '${r['code']}': '${r['masked']}',
  };
}

/// 12345.6 -> 12,345.6 (Indian grouping, as on the dashboard).
String formatCount(num v, [int decimals = 0]) =>
    (NumberFormat.decimalPattern('en_IN')
          ..minimumFractionDigits = decimals
          ..maximumFractionDigits = decimals)
        .format(v);
