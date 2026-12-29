import 'package:geolocator/geolocator.dart';

/// Adds up how far a trip has gone, without counting a parked phone.
///
/// A still phone's position wanders by several metres a second, and adding
/// every step made the distance grow while standing still. Here distance only
/// counts once the phone is really moving: measured from the last counted
/// point ([_anchor]), so nothing is lost when a slow crawl turns into driving.
class TripDistance {
  /// Slower than this (5.4 km/h) is standing still, as far as GPS can tell.
  static const movingMps = 1.5;

  /// Shown as 0: a parked GPS often reports a little speed.
  static const _stillMps = 0.8;

  /// Movement smaller than this is GPS wander.
  static const minStepMeters = 15.0;

  /// Without a measured speed only a clear change of place counts.
  static const _minStepNoSpeedMeters = 100.0;

  /// This many moving fixes in a row: one alone can be a glitch.
  static const _fixesToMove = 3;

  /// Fixes that may be further off than this don't count.
  static const _maxErrorMeters = 30.0;

  /// Faster than this between two fixes (250 km/h) is a glitch, not a car.
  static const _maxMps = 70.0;

  static const _movingFor = Duration(seconds: 30);

  double _meters = 0;
  double get meters => _meters;

  ({DateTime at, double lat, double lon})? _anchor, _last;
  DateTime? _countedAt;
  int _movingFixes = 0;

  /// Takes one fix and returns the speed to show, in m/s.
  ///
  /// [speedMeasured] is false when the phone gave no speed and it was worked
  /// out from two positions: at rest that is only wander.
  double? addFix(
    DateTime at,
    double lat,
    double lon, {
    double? speed,
    bool speedMeasured = true,
    double? accuracy,
  }) {
    final measured = speedMeasured && speed != null && speed >= 0;
    _movingFixes = measured && speed >= movingMps ? _movingFixes + 1 : 0;

    if (accuracy == null || accuracy <= _maxErrorMeters) {
      _count((at: at, lat: lat, lon: lon), measured);
    }

    if (speed == null || speed < 0) return null;
    if (measured) return speed < _stillMps ? 0 : speed;
    final counted = _countedAt;
    final moving = counted != null && at.difference(counted) < _movingFor;
    return moving ? speed : 0;
  }

  void _count(({DateTime at, double lat, double lon}) fix, bool measured) {
    final last = _last, anchor = _anchor;
    if (last != null && !fix.at.isAfter(last.at)) return; // late or repeated
    _last = fix;
    if (last == null || anchor == null) {
      _anchor = fix;
      return;
    }
    final seconds = fix.at.difference(last.at).inMilliseconds / 1000;
    if (_between(last, fix) / seconds > _maxMps) {
      _anchor = fix;
      return;
    }
    if (measured && _movingFixes < _fixesToMove) return;
    final step = _between(anchor, fix);
    if (step < (measured ? minStepMeters : _minStepNoSpeedMeters)) return;
    _meters += step;
    _anchor = fix;
    _countedAt = fix.at;
  }

  static double _between(
    ({DateTime at, double lat, double lon}) a,
    ({DateTime at, double lat, double lon}) b,
  ) => Geolocator.distanceBetween(a.lat, a.lon, b.lat, b.lon);
}
