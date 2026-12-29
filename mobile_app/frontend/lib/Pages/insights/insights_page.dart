import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:vehnway/Widgets/star_loader.dart';
import 'package:vehnway/Widgets/star_refresh_indicator.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:vehnway/Pages/dashboard/widgets/home_widgets.dart';
import 'package:vehnway/Pages/insights/insights_widgets.dart';
import 'package:vehnway/Providers/user_provider.dart';
import 'package:vehnway/Providers/vehicle_provider.dart';
import 'package:vehnway/Widgets/brand/brand.dart';
import 'package:vehnway/Widgets/brand/line_tabs.dart';
import 'package:vehnway/core/constants/app_gradients.dart';
import 'package:vehnway/models/drive_model.dart';
import 'package:vehnway/services/supabase/insights_service.dart';
import 'package:vehnway/services/supabase/ledger_service.dart';
import 'package:vehnway/utils/app_logger.dart';
import 'package:vehnway/utils/ist_date_time.dart';

enum _Section { overview, rewards }

/// Insights tab: analytics over time, rewards and road map,
/// all for the signed-in user's own vehicles.
class InsightsPage extends StatefulWidget {
  const InsightsPage({super.key});

  @override
  State<InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends State<InsightsPage>
    with AutomaticKeepAliveClientMixin {
  _Section _section = _Section.overview;
  List<Drive>? _trips;

  /// The user's Ellar history. Null until loaded.
  List<LedgerEntry>? _ledger;
  bool _ledgerFailed = false;
  String _loadedFor = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ids = context.watch<VehicleProvider>().vehicles.map((v) => v.id);
    final key = ids.join(',');
    if (key != _loadedFor) {
      _loadedFor = key;
      _load();
    }
  }

  Future<void> _load({bool full = false}) =>
      Future.wait([_loadTrips(), _loadLedger(full)]);

  Future<void> _loadTrips() async {
    final trips = await InsightsService().tripsForUser();
    if (mounted) setState(() => _trips = trips);
  }

  Future<void> _loadLedger(bool full) async {
    final service = LedgerService();
    // What the phone already has shows at once, and offline.
    if (_ledger == null) {
      final saved = service.cached();
      if (saved.isNotEmpty) setState(() => _ledger = saved);
    }
    try {
      final entries = await service.load(full: full);
      if (!mounted) return;
      setState(() {
        _ledger = entries;
        _ledgerFailed = false;
      });
    } catch (e, s) {
      AppLogger.error('Insights: ledger not loaded', e, s);
      if (mounted) setState(() => _ledgerFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        LineTabs<_Section>(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          options: const [
            (_Section.overview, 'Overview'),
            (_Section.rewards, 'Rewards'),
          ],
          selected: _section,
          onChanged: (s) => setState(() => _section = s),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: KeyedSubtree(key: ValueKey(_section), child: _body()),
          ),
        ),
      ],
    );
  }

  Widget _body() {
    final trips = _trips;
    if (trips == null) {
      return const Center(child: StarLoader());
    }
    return StarRefreshIndicator(
      onRefresh: () => _load(full: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          if (_section == _Section.overview)
            _Overview(
              trips: trips,
              ledger: _ledger,
              ledgerFailed: _ledgerFailed,
            ),
          if (_section == _Section.rewards)
            _Rewards(ledger: _ledger, failed: _ledgerFailed, onRetry: _load),
        ],
      ),
    );
  }
}

// ─── Overview ────────────────────────────────────────────────────────────────

enum _Range { week, month, quarter, year }

enum _Metric { hours, distance, drives }

class _Bucket {
  _Bucket(this.start, this.label);
  final DateTime start;
  final String label;
  double hours = 0, km = 0, drives = 0;
}

List<_Bucket> _bucketize(List<Drive> trips, _Range range) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final buckets = <_Bucket>[];
  switch (range) {
    case _Range.week:
    case _Range.month:
      final n = range == _Range.week ? 7 : 30;
      for (var i = n - 1; i >= 0; i--) {
        final d = today.subtract(Duration(days: i));
        buckets.add(
          _Bucket(
            d,
            range == _Range.week
                ? DateFormat('E').format(d).substring(0, 1)
                : DateFormat('d MMM').format(d),
          ),
        );
      }
    case _Range.quarter:
      final monday = today.subtract(Duration(days: today.weekday - 1));
      for (var i = 12; i >= 0; i--) {
        final d = monday.subtract(Duration(days: 7 * i));
        buckets.add(_Bucket(d, DateFormat('d MMM').format(d)));
      }
    case _Range.year:
      for (var i = 11; i >= 0; i--) {
        final d = DateTime(today.year, today.month - i);
        buckets.add(_Bucket(d, DateFormat('MMM').format(d)));
      }
  }
  for (final t in trips) {
    final s = t.startTime.toIst();
    for (var i = buckets.length - 1; i >= 0; i--) {
      if (!s.isBefore(buckets[i].start)) {
        final b = buckets[i];
        b.hours += t.duration.inSeconds / 3600;
        b.km += t.distance;
        b.drives += 1;
        break;
      }
    }
  }
  return buckets;
}

class _Overview extends StatefulWidget {
  const _Overview({
    required this.trips,
    required this.ledger,
    required this.ledgerFailed,
  });
  final List<Drive> trips;
  final List<LedgerEntry>? ledger;
  final bool ledgerFailed;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  _Range _range = _Range.week;
  _Metric _metric = _Metric.distance;

  /// Road defects in the chosen period. Null while loading.
  int? _defects;
  bool _defectsFailed = false;
  int _defectsRequest = 0;

  @override
  void initState() {
    super.initState();
    _loadDefects();
  }

  @override
  void didUpdateWidget(_Overview old) {
    super.didUpdateWidget(old);
    if (!identical(old.trips, widget.trips)) _loadDefects();
  }

  List<Drive> _inRange(List<_Bucket> buckets) {
    final from = buckets.first.start;
    return widget.trips
        .where((t) => !t.startTime.toIst().isBefore(from))
        .toList();
  }

  Future<void> _loadDefects() async {
    final request = ++_defectsRequest;
    _defects = null;
    _defectsFailed = false;
    int? total;
    try {
      total = await InsightsService().roadEventTotal(
        _inRange(_bucketize(widget.trips, _range)),
      );
    } catch (e, s) {
      AppLogger.error('Insights: road defects not loaded', e, s);
    }
    // Another period may have been picked in the meantime.
    if (!mounted || request != _defectsRequest) return;
    setState(() {
      _defects = total;
      _defectsFailed = total == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final trips = widget.trips;
    final buckets = _bucketize(trips, _range);
    final inRange = _inRange(buckets);

    final values = [
      for (final b in buckets)
        switch (_metric) {
          _Metric.hours => b.hours,
          _Metric.distance => b.km,
          _Metric.drives => b.drives,
        },
    ];
    final total = values.fold<double>(0, (a, v) => a + v);
    final (String totalText, String unit) = switch (_metric) {
      _Metric.hours => (
        formatDuration(Duration(seconds: (total * 3600).round())),
        '',
      ),
      _Metric.distance => (total.toStringAsFixed(1), 'km'),
      _Metric.drives => (total.toStringAsFixed(0), 'drives'),
    };

    final rangeTime = inRange.fold<Duration>(
      Duration.zero,
      (a, t) => a + t.duration,
    );
    final ledger = widget.ledger;
    final rangeEllars =
        ledger != null
            ? formatEllars(
              LedgerService.earnedSince(ledger, buckets.first.start),
            )
            : widget.ledgerFailed
            ? '–'
            : '…';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        PillSelector<_Range>(
          options: const [
            (_Range.week, '7D'),
            (_Range.month, '1M'),
            (_Range.quarter, '3M'),
            (_Range.year, '1Y'),
          ],
          selected: _range,
          onChanged: (r) {
            setState(() => _range = r);
            _loadDefects();
          },
        ),
        const SizedBox(height: 10),
        // ── Activity chart ──────────────────────────────────────────
        GlassCard(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.bar_chart_rounded,
                    size: 16,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'Activity',
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12.5,
                    ),
                  ),
                  const Spacer(),
                  _MetricToggle(
                    selected: _metric,
                    onChanged: (m) => setState(() => _metric = m),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(totalText, style: BrandText.metric(size: 40)),
                  if (unit.isNotEmpty) ...[
                    const SizedBox(width: 5),
                    Text(
                      unit,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              PillBarChart(values: values, height: 96),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final i in _labelIndexes(buckets.length))
                    Text(
                      buckets[i].label,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: StatTile(
                icon: Icons.schedule_rounded,
                label: 'Driving time',
                value: formatDuration(rangeTime),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatTile(
                icon: Icons.directions_car_filled_outlined,
                label: 'Drives',
                value: '${inRange.length}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: StatTile(
                icon: Icons.toll_rounded,
                iconColor: AppColors.heroTeal,
                label: 'Ellars earned',
                value: rangeEllars,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatTile(
                icon: Icons.warning_amber_rounded,
                iconColor: const Color(0xFFFACC15),
                label: 'Road defects',
                value: _defectsFailed ? '–' : '${_defects ?? '…'}',
              ),
            ),
          ],
        ),
        const InsightHeading('Driving habits'),
        _Habits(trips: trips),
      ],
    );
  }

  List<int> _labelIndexes(int n) {
    if (n <= 7) return List.generate(n, (i) => i);
    return [0, n ~/ 3, (2 * n) ~/ 3, n - 1];
  }
}

class _MetricToggle extends StatelessWidget {
  const _MetricToggle({required this.selected, required this.onChanged});
  final _Metric selected;
  final ValueChanged<_Metric> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget item(_Metric m, String label) {
      final active = m == selected;
      return GestureDetector(
        onTap: () => onChanged(m),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: active ? AppColors.heroTeal : AppColors.textMuted,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        item(_Metric.distance, 'Km'),
        item(_Metric.hours, 'Hours'),
        item(_Metric.drives, 'Drives'),
      ],
    );
  }
}

class _Habits extends StatelessWidget {
  const _Habits({required this.trips});
  final List<Drive> trips;

  @override
  Widget build(BuildContext context) {
    if (trips.isEmpty) {
      return GlassCard(
        radius: 20,
        padding: EdgeInsets.all(18),
        child: Text(
          'Your habits show up here after your first drive.',
          style: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
        ),
      );
    }
    final totalTime = trips.fold<Duration>(
      Duration.zero,
      (a, t) => a + t.duration,
    );
    final totalKm = trips.fold<double>(0, (a, t) => a + t.distance);
    final longest = trips.reduce((a, b) => a.distance >= b.distance ? a : b);
    final byDay = <int, int>{};
    for (final t in trips) {
      final wd = t.startTime.toIst().weekday;
      byDay[wd] = (byDay[wd] ?? 0) + 1;
    }
    final topDay =
        byDay.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final dayName = DateFormat('EEEE').format(DateTime(2024, 1, topDay));

    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        children: [
          InsightRow(
            icon: Icons.timer_outlined,
            label: 'Average drive',
            value: formatDuration(
              Duration(seconds: totalTime.inSeconds ~/ trips.length),
            ),
          ),
          InsightRow(
            icon: Icons.straighten_rounded,
            label: 'Average distance',
            value: '${(totalKm / trips.length).toStringAsFixed(1)} km',
          ),
          InsightRow(
            icon: Icons.emoji_events_outlined,
            label: 'Longest drive',
            value: '${longest.distance.toStringAsFixed(1)} km',
          ),
          InsightRow(
            icon: Icons.calendar_today_rounded,
            label: 'Most active day',
            value: dayName,
          ),
        ],
      ),
    );
  }
}

// ─── Rewards ─────────────────────────────────────────────────────────────────

enum _TrendRange { d7, d30, d90, all }

class _Rewards extends StatefulWidget {
  const _Rewards({
    required this.ledger,
    required this.failed,
    required this.onRetry,
  });
  final List<LedgerEntry>? ledger;
  final bool failed;
  final VoidCallback onRetry;

  @override
  State<_Rewards> createState() => _RewardsState();
}

class _RewardsState extends State<_Rewards> {
  _TrendRange _range = _TrendRange.d30;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<UserProvider>().currentUser;

    final today = DateTime.now().toIst();
    final days = switch (_range) {
      _TrendRange.d7 => 7,
      _TrendRange.d30 => 30,
      _TrendRange.d90 => 90,
      _TrendRange.all => null,
    };
    final from =
        days == null
            ? null
            : DateTime(today.year, today.month, today.day - days + 1);
    final ledger = widget.ledger;
    _EllarChart chart({required bool frozen}) => _EllarChart(
      label: frozen ? 'Frozen Ellar' : 'Liquid Ellar',
      icon: frozen ? Icons.ac_unit_rounded : Icons.water_drop_outlined,
      color: frozen ? AppColors.lightTeal : AppColors.heroTeal,
      trend: LedgerService.trend(
        ledger!,
        frozen: frozen,
        today: today,
        from: from,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: StatTile(
                icon: Icons.water_drop_outlined,
                iconColor: AppColors.heroTeal,
                label: 'Liquid Ellar',
                value: '${(user?.liquidEllar ?? 0).floor()}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StatTile(
                icon: Icons.ac_unit_rounded,
                iconColor: AppColors.lightTeal,
                label: 'Frozen Ellar',
                value: '${user?.frozenEllar ?? 0}',
              ),
            ),
          ],
        ),
        const InsightHeading('Ellars over time'),
        PillSelector<_TrendRange>(
          options: const [
            (_TrendRange.d7, '7D'),
            (_TrendRange.d30, '30D'),
            (_TrendRange.d90, '90D'),
            (_TrendRange.all, 'All'),
          ],
          selected: _range,
          onChanged: (r) => setState(() => _range = r),
        ),
        const SizedBox(height: 10),
        // One each: they grow at different rates, and sharing a scale
        // flattens the smaller one.
        if (ledger != null) ...[
          chart(frozen: false),
          const SizedBox(height: 10),
          chart(frozen: true),
        ] else if (widget.failed)
          Center(
            child: Column(
              children: [
                const SizedBox(height: 24),
                Text(
                  "Couldn't load your Ellar history.",
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
                ),
                TextButton(
                  onPressed: widget.onRetry,
                  child: const Text(
                    'Try again',
                    style: TextStyle(color: AppColors.heroTeal),
                  ),
                ),
              ],
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: StarLoader()),
          ),
      ],
    );
  }
}

/// 12 or 12.5, without a sign.
String formatEllars(double v) {
  final rounded = (v * 10).round() / 10;
  return NumberFormat('#,##0.#').format(rounded == 0 ? 0 : rounded);
}

/// How one kind of Ellar changed over the chosen days, on its own scale.
class _EllarChart extends StatelessWidget {
  const _EllarChart({
    required this.label,
    required this.icon,
    required this.color,
    required this.trend,
  });
  final String label;
  final IconData icon;
  final Color color;

  /// Total change by the end of each day, starting at 0.
  final ({DateTime from, List<double> totals, int entries}) trend;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.textMuted, fontSize: 12.5);
    final (:from, :totals, :entries) = trend;
    final total = totals.last;
    final spots = [
      for (final (i, n) in totals.indexed) FlSpot(i.toDouble(), n),
    ];
    // Frozen Ellars also go down, when they thaw.
    final low = totals.reduce(math.min), high = totals.reduce(math.max);
    final sign = total >= 0.05 ? '+' : '';
    final day = DateFormat('d MMM');
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 7),
              Expanded(child: Text(label, style: muted)),
              Text(entries == 1 ? '1 entry' : '$entries entries', style: muted),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '$sign${formatEllars(total)}',
            style: BrandText.metric(size: 30),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 120,
            child:
                entries == 0
                    ? Center(
                      child: Text('Nothing in this period.', style: muted),
                    )
                    : LineChart(
                      LineChartData(
                        minY: low,
                        maxY: high > low ? high * 1.04 : low + 1,
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          getDrawingHorizontalLine:
                              (_) => FlLine(
                                color: AppColors.ink.withValues(alpha: 0.05),
                                strokeWidth: 1,
                              ),
                        ),
                        borderData: FlBorderData(show: false),
                        titlesData: const FlTitlesData(show: false),
                        lineTouchData: const LineTouchData(enabled: false),
                        lineBarsData: [
                          LineChartBarData(
                            spots: spots,
                            isCurved: true,
                            preventCurveOverShooting: true,
                            color: color,
                            barWidth: 2.5,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  color.withValues(alpha: 0.25),
                                  color.withValues(alpha: 0),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(day.format(from), style: muted.copyWith(fontSize: 11)),
              Text('Today', style: muted.copyWith(fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }
}
