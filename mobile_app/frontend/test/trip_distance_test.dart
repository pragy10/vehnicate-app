import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vehnway/services/trip_distance.dart';

const _lat = 13.0, _lon = 80.0;
double _north(double m) => _lat + m / 111195;
double _east(double m) => _lon + m / (111195 * math.cos(_lat * math.pi / 180));
DateTime _t(num s) =>
    DateTime.utc(2026).add(Duration(milliseconds: (s * 1000).round()));

void main() {
  test('a parked phone covers no distance and shows 0', () {
    for (final measured in [true, false]) {
      final d = TripDistance(), r = math.Random(4);
      for (var s = 0; s < 600; s++) {
        final shown = d.addFix(
          _t(s),
          _north(r.nextDouble() * 24 - 12),
          _east(r.nextDouble() * 24 - 12),
          // Measured speed at rest is small; one worked out from the
          // wandering positions is not.
          speed: measured ? r.nextDouble() * 0.7 : r.nextDouble() * 12,
          speedMeasured: measured,
          accuracy: 12,
        );
        expect(shown, 0);
      }
      expect(d.meters, 0, reason: 'speed measured: $measured');
    }
  });

  test('a single false speed while parked counts nothing', () {
    final d = TripDistance();
    for (var s = 0; s < 120; s++) {
      final spike = s % 20 == 10;
      d.addFix(_t(s), _north(spike ? 25 : 0), _lon, speed: spike ? 4 : 0.1);
    }
    expect(d.meters, 0);
  });

  test('a drive is counted in full, also at walking pace and in traffic', () {
    for (final v in [2.0, 8.0, 25.0]) {
      final d = TripDistance();
      double? shown;
      for (var s = 0; s <= 300; s++) {
        shown = d.addFix(_t(s), _north(v * s), _lon, speed: v, accuracy: 5);
      }
      expect(shown, v);
      expect(d.meters, closeTo(v * 300, math.max(25, v)), reason: '$v m/s');
    }
    // Stop and go: 10 s driving, 20 s standing.
    final d = TripDistance();
    var m = 0.0;
    for (var s = 0; s < 600; s++) {
      final go = s % 30 < 10;
      if (go) m += 6;
      d.addFix(_t(s), _north(m), _lon, speed: go ? 6 : 0, accuracy: 5);
    }
    expect(d.meters, closeTo(m, 25));
  });

  test('a tunnel is bridged, a glitch and rough fixes are not counted', () {
    final d = TripDistance();
    for (var s = 0; s <= 60; s++) {
      d.addFix(_t(s), _north(20.0 * s), _lon, speed: 20, accuracy: 5);
    }
    // 60 s without fixes, then 60 s more driving.
    for (var s = 120; s <= 180; s++) {
      final glitch = s == 150;
      d.addFix(
        _t(s),
        _north(20.0 * s + (glitch ? 5000 : 0)),
        _lon,
        speed: 20,
        accuracy: 5,
      );
      d.addFix(_t(s + 0.5), _north(0), _lon, speed: 20, accuracy: 400);
    }
    expect(d.meters, closeTo(3600, 60));
  });

  test('driving on a phone that gives no speed still counts', () {
    final d = TripDistance();
    double? shown;
    for (var s = 0; s <= 300; s++) {
      shown = d.addFix(
        _t(s),
        _north(10.0 * s),
        _lon,
        speed: 10,
        speedMeasured: false,
        accuracy: 15,
      );
    }
    expect(d.meters, closeTo(3000, 110));
    expect(shown, 10);
  });
}
