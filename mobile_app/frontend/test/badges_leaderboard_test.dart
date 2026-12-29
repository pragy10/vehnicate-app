import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vehnway/Pages/club/badges_page.dart';
import 'package:vehnway/Pages/insights/leaderboard_section.dart';
import 'package:vehnway/services/background_permission.dart';
import 'package:vehnway/services/supabase/insights_service.dart';
import 'package:vehnway/services/supabase/rank_service.dart';

const _mine = {
  'defects_confirmed': Standing(value: 5818, rank: 1, of: 60),
  'hexagons_explored': Standing(value: 19182, rank: 3, of: 60),
  'distance': Standing(value: 1203.8, rank: 10, of: 60),
  'liquid_ellar': Standing(value: 791.3, rank: 30, of: 60),
  'journeys': Standing(value: 107, rank: 3, of: 60),
};

LeaderboardEntry _row(int rank, double value, [String key = '']) =>
    LeaderboardEntry.fromJson({
      'rank': rank,
      'value': value,
      'region': 'Chennai',
      'animation_key':
          key.isEmpty ? 'aa${rank.toString().padLeft(2, '0')}' : key,
    });

Future<void> _pump(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(1080, 4800);
  t.view.devicePixelRatio = 2.625;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await t.pump(const Duration(seconds: 1));
}

void main() {
  test('badges are counted as on the dashboard, and all have pictures', () {
    expect(badgeCount, 43);
    expect(RankService.badgesEarned(_mine), 32);
    for (final c in rankCategories) {
      for (var i = 0; i < c.badges.length; i++) {
        for (final earned in [true, false]) {
          expect(File(c.image(i, earned: earned)).existsSync(), isTrue);
        }
      }
    }
    expect(
      _mine['defects_confirmed']!.title(rankCategories[0]),
      'Byomkesh of roads',
    );
    expect(
      _mine['hexagons_explored']!.title(rankCategories[1]),
      'Columbus of roads',
    );
    expect(_mine['liquid_ellar']!.title(rankCategories[3]), 'Ellar starter');
  });

  testWidgets('the badges page starts on the closest one and shows a tap', (
    t,
  ) async {
    await _pump(t, BadgesPage(load: () async => _mine));
    expect(find.text('32 of 43 badges'), findsOneWidget);
    // 791.3 of 1,000 Ellars is the nearest.
    expect(find.text('Treasure keeper'), findsOneWidget);
    expect(find.text('1,000 Ellars, 208.7 to go'), findsOneWidget);
    await t.tap(find.bySemanticsLabel(RegExp('^Pothole pal')));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Pothole pal'), findsOneWidget);
    expect(find.text('5 defects, earned'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('the gap to the top 10', () {
    final rows = [for (var i = 1; i <= 10; i++) _row(i, 1000 - i * 50)];
    ({String need, double? part})? gap(
      double? total, {
      String? region,
      String? code,
      List<LeaderboardEntry>? list,
    }) => topTenGap(
      rows: list ?? rows,
      metric: 'distance',
      region: region,
      myCode: code,
      total: total,
    );
    expect(gap(250)!.need, '250.0 km more to reach the top 10');
    expect(gap(250)!.part, 0.5);
    expect(gap(500)!.need, '0.1 km more to reach the top 10');
    expect(gap(900, code: 'AA02'), isNull);
    expect(gap(900, region: 'Surat')!.need, 'Drive in Surat to join this list');
    expect(gap(5, list: rows.take(3).toList()), isNull);
    expect(gap(null), isNull);
  });

  testWidgets('the leaderboard marks me and hides everyone else', (t) async {
    await _pump(
      t,
      SingleChildScrollView(
        child: LeaderboardCard(
          rows: [_row(1, 900), _row(2, 800, 'beef99'), _row(3, 700)],
          metric: 'distance',
          region: null,
          names: const {'AA01': 'ro****er'},
          me: (code: 'BEEF', rank: 2),
          total: 800,
          myName: '@me',
        ),
      ),
    );
    expect(find.text('National'), findsOneWidget);
    expect(find.text('ro****er'), findsOneWidget);
    expect(find.text('@me'), findsOneWidget);
    expect(find.text('••••••'), findsOneWidget);
    expect(find.text('900.0 km'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the background question answers yes or no', (t) async {
    bool? answer;
    await _pump(
      t,
      Builder(
        builder:
            (context) => TextButton(
              onPressed:
                  () async =>
                      answer = await showDialog<bool>(
                        context: context,
                        builder: (_) => const BackgroundPermissionDialog(),
                      ),
              child: const Text('go'),
            ),
      ),
    );
    for (final (button, expected) in [('Allow', true), ('Not now', false)]) {
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await t.tap(find.text(button));
      await t.pumpAndSettle();
      expect(answer, expected);
    }
  });
}
