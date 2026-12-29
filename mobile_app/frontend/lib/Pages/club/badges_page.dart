import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vehnway/Widgets/brand/brand.dart';
import 'package:vehnway/Widgets/star_loader.dart';
import 'package:vehnway/Widgets/star_refresh_indicator.dart';
import 'package:vehnway/core/constants/app_gradients.dart';
import 'package:vehnway/services/supabase/rank_service.dart';
import 'package:vehnway/utils/app_logger.dart';

/// Milestones: a wall of badges like the dashboard's. Tap one to see it.
class BadgesPage extends StatefulWidget {
  const BadgesPage({super.key, this.load});

  /// Where the numbers come from; only tests pass their own.
  final Future<Map<String, Standing>> Function()? load;

  @override
  State<BadgesPage> createState() => _BadgesPageState();
}

class _BadgesPageState extends State<BadgesPage> {
  Map<String, Standing>? _mine;
  bool _failed = false;
  int _fresh = 0;
  (RankCategory, int)? _picked;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final mine = await (widget.load ?? RankService().mine)();
      if (!mounted) return;
      setState(() {
        _mine = mine;
        _failed = false;
      });
      await _countNew(RankService.badgesEarned(mine));
    } catch (e, s) {
      AppLogger.error('Badges not loaded', e, s);
      if (mounted) setState(() => _failed = true);
    }
  }

  /// How many were earned since this page was last opened on this phone.
  Future<void> _countNew(int earned) async {
    if (widget.load != null) return;
    final key = 'badges_seen_${FirebaseAuth.instance.currentUser?.uid}';
    final prefs = await SharedPreferences.getInstance();
    final before = prefs.getInt(key);
    await prefs.setInt(key, earned);
    if (mounted && before != null && earned > before) {
      setState(() => _fresh = earned - before);
    }
  }

  double _value(RankCategory c) => _mine?[c.key]?.value ?? 0;

  /// The locked badge closest to being earned.
  (RankCategory, int) get _closest {
    (RankCategory, int)? best;
    var bestPart = -1.0;
    for (final c in rankCategories) {
      final i = c.earned(_value(c));
      if (i == c.badges.length) continue;
      final part = _value(c) / c.badges[i].$1;
      if (part > bestPart) {
        bestPart = part;
        best = (c, i);
      }
    }
    return best ?? (rankCategories.first, 0);
  }

  @override
  Widget build(BuildContext context) {
    final mine = _mine;
    if (mine == null) {
      if (!_failed) return const Center(child: StarLoader());
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "Couldn't load your badges.",
              style: TextStyle(color: AppColors.textMuted, fontSize: 14),
            ),
            TextButton(
              onPressed: () {
                setState(() => _failed = false);
                _load();
              },
              child: const Text(
                'Try again',
                style: TextStyle(color: AppColors.heroTeal),
              ),
            ),
          ],
        ),
      );
    }
    final (category, index) = _picked ?? _closest;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: _Featured(
            category: category,
            index: index,
            value: _value(category),
            earned: RankService.badgesEarned(mine),
            fresh: _fresh,
          ),
        ),
        Expanded(
          child: StarRefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                for (final c in rankCategories) ...[
                  _Wall(
                    category: c,
                    standing: mine[c.key],
                    selected: c == category ? index : null,
                    onPick: (i) => setState(() => _picked = (c, i)),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The chosen badge, large, and how far it is.
class _Featured extends StatelessWidget {
  const _Featured({
    required this.category,
    required this.index,
    required this.value,
    required this.earned,
    required this.fresh,
  });
  final RankCategory category;
  final int index;
  final double value;
  final int earned;
  final int fresh;

  @override
  Widget build(BuildContext context) {
    final (target, name) = category.badges[index];
    final got = value >= target;
    final muted = TextStyle(color: AppColors.textMuted, fontSize: 12.5);
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            transitionBuilder:
                (child, a) => ScaleTransition(
                  scale: a,
                  child: FadeTransition(opacity: a, child: child),
                ),
            child: Image.asset(
              category.image(index, earned: got),
              key: ValueKey('${category.key}$index'),
              width: 96,
              height: 96,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: BrandText.display(size: 22)),
                const SizedBox(height: 4),
                Text(
                  got
                      ? '${formatCount(target)} ${category.unit}, earned'
                      : '${formatCount(target)} ${category.unit}, '
                          '${formatCount(target - value, category.decimals)} '
                          'to go',
                  style: TextStyle(color: AppColors.textBody, fontSize: 13),
                ),
                const SizedBox(height: 10),
                TealBar(value / target),
                const SizedBox(height: 10),
                Text.rich(
                  TextSpan(
                    text: '$earned of $badgeCount badges',
                    children: [
                      if (fresh > 0)
                        TextSpan(
                          text: '  ·  $fresh new',
                          style: const TextStyle(
                            color: AppColors.heroTeal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  style: muted,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// All badges of one category, with the user's total and title.
class _Wall extends StatelessWidget {
  const _Wall({
    required this.category,
    required this.standing,
    required this.selected,
    required this.onPick,
  });
  final RankCategory category;
  final Standing? standing;
  final int? selected;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final value = standing?.value ?? 0;
    final place = standing;
    return GlassCard(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(category.icon, size: 17, color: AppColors.heroTeal),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  category.label,
                  style: TextStyle(
                    color: AppColors.text,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${formatCount(value, category.decimals)} ${category.unit}',
                style: TextStyle(color: AppColors.textBody, fontSize: 12.5),
              ),
            ],
          ),
          if (place != null && place.rank > 0)
            Padding(
              padding: const EdgeInsets.only(left: 25, top: 2),
              child: Text(
                '${place.title(category)}  ·  #${place.rank} of ${place.of}',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, box) {
              const columns = 5;
              final width =
                  ((box.maxWidth - 8 * (columns - 1)) / columns)
                      .floorToDouble();
              return Wrap(
                spacing: 8,
                runSpacing: 12,
                children: [
                  for (final (i, (target, name)) in category.badges.indexed)
                    _Badge(
                      width: width,
                      image: category.image(i, earned: value >= target),
                      target: target,
                      label:
                          '$name: ${formatCount(target)} ${category.unit}, '
                          '${value >= target ? 'earned' : 'locked'}',
                      earned: value >= target,
                      selected: i == selected,
                      onTap: () => onPick(i),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.width,
    required this.image,
    required this.target,
    required this.label,
    required this.earned,
    required this.selected,
    required this.onTap,
  });
  final double width;
  final String image;
  final int target;
  final String label;
  final bool earned;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            AnimatedScale(
              scale: selected ? 1.08 : 1,
              duration: const Duration(milliseconds: 180),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    if (selected)
                      BoxShadow(
                        color: AppColors.heroTeal.withValues(alpha: 0.55),
                        blurRadius: 16,
                      ),
                  ],
                ),
                child: Image.asset(
                  image,
                  width: math.min(width, 72),
                  height: math.min(width, 72),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              formatCount(target),
              style: TextStyle(
                color: earned ? AppColors.text : AppColors.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Thin progress bar in the brand teal; [part] is 0 to 1.
class TealBar extends StatelessWidget {
  const TealBar(this.part, {super.key});
  final double part;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(99),
    child: LinearProgressIndicator(
      value: part.clamp(0, 1).toDouble(),
      minHeight: 6,
      color: AppColors.heroTeal,
      backgroundColor: AppColors.ink.withValues(alpha: 0.08),
    ),
  );
}
