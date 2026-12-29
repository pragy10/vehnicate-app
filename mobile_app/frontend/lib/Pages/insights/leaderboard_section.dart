import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:vehnway/Pages/club/badges_page.dart' show TealBar;
import 'package:vehnway/Pages/insights/insights_widgets.dart';
import 'package:vehnway/Providers/user_provider.dart';
import 'package:vehnway/Widgets/brand/brand.dart';
import 'package:vehnway/Widgets/star_loader.dart';
import 'package:vehnway/core/constants/app_gradients.dart';
import 'package:vehnway/services/supabase/insights_service.dart';
import 'package:vehnway/services/supabase/rank_service.dart';
import 'package:vehnway/utils/app_logger.dart';

const _metrics = [
  ('distance', 'Distance'),
  ('frozen_ellar', 'Frozen Ellars'),
  ('liquid_ellar', 'Liquid Ellars'),
  ('trip_time', 'Time spent'),
];

/// National and regional top 10, laid out like the dashboard's leaderboard.
/// Only the user's own name is shown in full.
class LeaderboardSection extends StatefulWidget {
  const LeaderboardSection({super.key});

  @override
  State<LeaderboardSection> createState() => _LeaderboardSectionState();
}

/// One loaded list, with everything needed to show it.
class _Board {
  const _Board({
    required this.rows,
    required this.metric,
    required this.region,
    this.me,
    this.total,
  });
  final List<LeaderboardEntry> rows;
  final String metric;
  final String? region;

  /// The user's code and national place, if they are ranked.
  final ({String code, int rank})? me;
  final double? total;
}

class _LeaderboardSectionState extends State<LeaderboardSection> {
  bool _regional = false;
  String _metric = 'distance';
  List<String> _regions = const [];
  String? _region;
  Map<String, String> _names = const {};
  _Board? _board;
  bool _loading = true;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _reload();
    InsightsService().leaderboardRegions().then((r) {
      if (!mounted) return;
      setState(() {
        _regions = r;
        _region ??= r.contains('Chennai') ? 'Chennai' : r.firstOrNull;
      });
      if (_regional) _reload();
    });
    _loadNames();
  }

  Future<void> _loadNames() async {
    try {
      final names = await RankService().maskedNames();
      if (mounted) setState(() => _names = names);
    } catch (e, s) {
      AppLogger.warning('Leaderboard: names not loaded', e, s);
    }
  }

  /// A failure here only costs the "you" row, not the list.
  Future<T?> _orNull<T>(Future<T?> f) async {
    try {
      return await f;
    } catch (e, s) {
      AppLogger.warning('Leaderboard: own place not loaded', e, s);
      return null;
    }
  }

  Future<void> _reload() async {
    final request = ++_request;
    final metric = _metric;
    final region = _regional ? _region : null;
    if (_regional && region == null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    _Board? board;
    try {
      final (rows, me, total) =
          await (
            InsightsService().leaderboard(metric: metric, region: region),
            // Everyone is only ranked by these two; the code is the same.
            _orNull(
              RankService().myRow(
                metric == 'liquid_ellar' ? metric : 'distance',
              ),
            ),
            _orNull<double>(InsightsService().myTotal(metric)),
          ).wait;
      board = _Board(
        rows: rows,
        metric: metric,
        region: region,
        me: me,
        total: total,
      );
    } catch (e, s) {
      AppLogger.error('Leaderboard not loaded', e, s);
    }
    // Something else may have been picked in the meantime.
    if (!mounted || request != _request) return;
    setState(() {
      _board = board;
      _failed = board == null;
      _loading = false;
    });
  }

  Future<void> _pick<T>({
    required String title,
    required List<(T, String)> options,
    required T? selected,
    required ValueChanged<T> onPicked,
  }) async {
    final picked = await showModalBottomSheet<(T,)>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder:
          (ctx) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                    child: Text(title, style: BrandText.display(size: 22)),
                  ),
                  for (final (value, label) in options)
                    ListTile(
                      title: Text(
                        label,
                        style: TextStyle(color: AppColors.text),
                      ),
                      trailing:
                          value == selected
                              ? const Icon(
                                Icons.check_rounded,
                                color: AppColors.heroTeal,
                              )
                              : null,
                      onTap: () => Navigator.pop(ctx, (value,)),
                    ),
                ],
              ),
            ),
          ),
    );
    if (picked == null || picked.$1 == selected || !mounted) return;
    onPicked(picked.$1);
    _reload();
  }

  void _setRegional(bool regional) {
    if (_regional == regional) return;
    setState(() => _regional = regional);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<UserProvider>().currentUser;
    final board = _board;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        14,
        16,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _GlassButton(
              label: 'National',
              active: !_regional,
              onTap: () => _setRegional(false),
            ),
            _GlassButton(
              label: 'Regional',
              active: _regional,
              onTap: () => _setRegional(true),
            ),
            if (_regional)
              _GlassButton(
                label: _region ?? 'Region',
                icon: Icons.location_on_outlined,
                menu: true,
                onTap:
                    _regions.isEmpty
                        ? null
                        : () => _pick<String>(
                          title: 'Choose region',
                          options: [for (final r in _regions) (r, r)],
                          selected: _region,
                          onPicked: (r) => _region = r,
                        ),
              ),
            _GlassButton(
              label: _metrics.firstWhere((m) => m.$1 == _metric).$2,
              icon: Icons.bar_chart_rounded,
              menu: true,
              onTap:
                  () => _pick<String>(
                    title: 'Ranked by',
                    options: _metrics,
                    selected: _metric,
                    onPicked: (m) => _metric = m,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_failed)
          _Message(
            "Couldn't load the leaderboard.",
            action: TextButton(
              onPressed: _reload,
              child: const Text(
                'Try again',
                style: TextStyle(color: AppColors.heroTeal),
              ),
            ),
          )
        else if (board == null)
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: StarLoader()),
          )
        else
          // The last list stays while the next one loads.
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _loading ? 0.45 : 1,
            child: LeaderboardCard(
              rows: board.rows,
              metric: board.metric,
              region: board.region,
              names: _names,
              me: board.me,
              total: board.total,
              myName:
                  (user?.username ?? '').isNotEmpty
                      ? '@${user!.username}'
                      : (user?.name ?? '').isNotEmpty
                      ? user!.name
                      : 'You',
            ),
          ),
      ],
    );
  }
}

String leaderboardScore(String metric, double v) => switch (metric) {
  'distance' => '${formatCount(v, 1)} km',
  'trip_time' => formatDuration(Duration(seconds: v.floor())),
  _ => '${formatCount(v, 1)} Ellars',
};

/// What someone outside the top 10 needs to get in, or null when they are in
/// it or it can't be told. [part] is how far they are, 0 to 1.
({String need, double? part})? topTenGap({
  required List<LeaderboardEntry> rows,
  required String metric,
  required String? region,
  required String? myCode,
  required double? total,
}) {
  if (total == null || (myCode != null && rows.any((r) => r.code == myCode))) {
    return null;
  }
  final last = rows.length > 9 ? rows[9].value : null;
  // A free place, or already past 10th without being listed, means no driving
  // in this region yet.
  if (region != null && (last == null || total > last)) {
    return (need: 'Drive in $region to join this list', part: null);
  }
  if (last == null) return null;
  final step = metric == 'trip_time' ? 60.0 : 0.1;
  final gap = math.max(
    step,
    (math.max(0.0, last - total) / step - 1e-9).ceil() * step,
  );
  return (
    need: '${leaderboardScore(metric, gap)} more to reach the top 10',
    part: last > 0 ? total / last : 0,
  );
}

/// The list itself: the place's skyline behind it, #1 with a crown, and the
/// user's own row marked.
class LeaderboardCard extends StatelessWidget {
  const LeaderboardCard({
    super.key,
    required this.rows,
    required this.metric,
    required this.region,
    required this.names,
    required this.me,
    required this.total,
    required this.myName,
  });
  final List<LeaderboardEntry> rows;
  final String metric;
  final String? region;
  final Map<String, String> names;
  final ({String code, int rank})? me;
  final double? total;
  final String myName;

  @override
  Widget build(BuildContext context) {
    final code = me?.code;
    // Codes are short: if two rows share one, neither can be marked.
    final mine =
        code != null && rows.where((r) => r.code == code).length == 1
            ? code
            : null;
    final gap = topTenGap(
      rows: rows,
      metric: metric,
      region: region,
      myCode: code,
      total: total,
    );
    final nationalRank =
        region == null && (metric == 'distance' || metric == 'liquid_ellar');
    final file = (region ?? 'India').toLowerCase().replaceAll(
      RegExp('[^a-z0-9]+'),
      '-',
    );
    return GlassCard(
      radius: 22,
      padding: EdgeInsets.zero,
      child: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: 0.09,
              child: Image.asset(
                'assets/images/cities/$file.webp',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                // Not every region has a picture.
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                child: Text(
                  region ?? 'National',
                  style: BrandText.display(size: 24),
                ),
              ),
              if (rows.isEmpty) const _Message('No one here yet.'),
              for (final r in rows)
                _Row(
                  entry: r,
                  value: leaderboardScore(metric, r.value),
                  name: r.code == mine ? myName : names[r.code],
                  mine: r.code == mine,
                ),
              if (gap != null)
                _Outside(
                  rank: nationalRank && me != null ? 'P${me!.rank}' : 'You',
                  name: myName,
                  value: leaderboardScore(metric, total!),
                  need: gap.need,
                  part: gap.part,
                )
              else
                const SizedBox(height: 8),
            ],
          ),
        ],
      ),
    );
  }
}

const _outline = Color(0xFF45B3CC);

BoxDecoration _mineDecoration() => BoxDecoration(
  color: AppColors.brandTeal.withValues(alpha: 0.30),
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: _outline, width: 2),
);

class _Row extends StatelessWidget {
  const _Row({
    required this.entry,
    required this.value,
    required this.name,
    required this.mine,
  });
  final LeaderboardEntry entry;
  final String value;

  /// Null while the masked name isn't known.
  final String? name;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final bold = TextStyle(
      color: AppColors.text,
      fontSize: 14,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration:
          mine
              ? _mineDecoration()
              : BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppColors.ink.withValues(alpha: 0.06)),
                ),
              ),
      child: Row(
        children: [
          SizedBox(
            width: 54,
            child: Row(
              children: [
                Text('P${entry.rank}', style: bold),
                if (entry.rank == 1) ...[
                  const SizedBox(width: 5),
                  const Icon(
                    Icons.workspace_premium_rounded,
                    size: 17,
                    color: AppColors.lightTeal,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name ?? '••••••',
                  semanticsLabel: name == null ? 'Hidden name' : null,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      mine
                          ? bold
                          : TextStyle(color: AppColors.textBody, fontSize: 14),
                ),
                if (entry.region.isNotEmpty)
                  Text(
                    entry.region,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(value, style: bold),
        ],
      ),
    );
  }
}

/// Below the list when the user isn't in it.
class _Outside extends StatelessWidget {
  const _Outside({
    required this.rank,
    required this.name,
    required this.value,
    required this.need,
    required this.part,
  });
  final String rank;
  final String name;
  final String value;
  final String need;
  final double? part;

  @override
  Widget build(BuildContext context) {
    final bold = TextStyle(
      color: AppColors.text,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: _mineDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 54, child: Text(rank, style: bold)),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: bold,
                ),
              ),
              const SizedBox(width: 10),
              Text(value, style: bold),
            ],
          ),
          const SizedBox(height: 8),
          Text(need, style: TextStyle(color: AppColors.textBody, fontSize: 13)),
          if (part != null) ...[const SizedBox(height: 8), TealBar(part!)],
        ],
      ),
    );
  }
}

/// Rounded glass button; the chosen one has a teal outline.
class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.active = false,
    this.menu = false,
  });
  final String label;
  final IconData? icon;
  final bool active;

  /// Opens a list of choices.
  final bool menu;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    child: Material(
      color:
          active
              ? AppColors.brandTeal.withValues(alpha: 0.35)
              : AppColors.cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: active ? _outline : AppColors.cardBorder,
          width: active ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: AppColors.lightTeal),
                const SizedBox(width: 7),
              ],
              Text(
                label,
                style: TextStyle(
                  color: AppColors.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (menu) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  size: 17,
                  color: AppColors.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
    child: Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
        ),
        if (action != null) action!,
      ],
    ),
  );
}
