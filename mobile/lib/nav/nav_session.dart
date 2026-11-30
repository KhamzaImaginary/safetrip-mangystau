import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'route_plan.dart';

/// Follows the user along a RoutePlan: progress, next maneuver, remaining distance/time,
/// off-route detection (the app then asks the router for a new route) and arrival.
/// Pure Dart, no plugins - unit-tested in test/nav_session_test.dart.
class NavSession {
  NavSession(this.plan) {
    _cum = [0];
    for (var i = 1; i < plan.points.length; i++) {
      _cum.add(_cum.last + _m(plan.points[i - 1], plan.points[i]));
    }
    // where along the line each step starts (nearest vertex at or after the previous one)
    _stepAt = [];
    var from = 0;
    for (final s in plan.steps) {
      var best = from, bestD = double.infinity;
      for (var i = from; i < plan.points.length; i++) {
        final d = _m(plan.points[i], s.location);
        if (d < bestD) {
          bestD = d;
          best = i;
        }
        if (d < 1) break;
      }
      _stepAt.add(_cum[best]);
      from = best;
    }
  }

  static const offRouteM = 70.0;
  static const offRouteFixes = 3;
  static const arriveM = 40.0;

  final RoutePlan plan;
  late final List<double> _cum; // metres from start to each vertex
  late final List<double> _stepAt;

  double progressM = 0;
  double offsetM = 0; // distance from the route line
  int _off = 0;
  bool arrived = false;

  double get totalM => _cum.isEmpty ? 0 : _cum.last;
  double get remainingKm => math.max(0, totalM - progressM) / 1000;

  /// Remaining drive time, proportional to the remaining distance.
  double get remainingMin => totalM == 0 ? 0 : plan.driveMin * (1 - progressM / totalM);

  bool get offRoute => _off >= offRouteFixes;

  /// Index of the next maneuver (the first one strictly ahead), or the arrival step.
  int get nextStepIndex {
    for (var i = 1; i < _stepAt.length; i++) {
      if (_stepAt[i] > progressM + 5) return i;
    }
    return plan.steps.length - 1;
  }

  NavStep? get nextStep => plan.steps.isEmpty ? null : plan.steps[nextStepIndex];

  double get metersToNextStep => plan.steps.isEmpty ? 0 : math.max(0, _stepAt[nextStepIndex] - progressM);

  /// Feed a GPS fix. Returns true when the user has left the route (caller should reroute).
  bool update(LatLng p) {
    if (plan.points.length < 2) return false;
    var bestD = double.infinity, bestAlong = progressM;
    // search near the last known progress first; fall back to the whole line
    for (var i = 0; i < plan.points.length - 1; i++) {
      final a = plan.points[i], b = plan.points[i + 1];
      final r = _project(p, a, b);
      if (r.$1 < bestD) {
        bestD = r.$1;
        bestAlong = _cum[i] + r.$2 * (_cum[i + 1] - _cum[i]);
      }
    }
    offsetM = bestD;
    if (bestD > offRouteM) {
      _off++;
    } else {
      _off = 0;
      progressM = math.max(progressM, bestAlong); // never jump backwards on noisy fixes
    }
    if (_m(p, plan.points.last) < arriveM || totalM - progressM < arriveM) arrived = true;
    return offRoute;
  }

  // ---- geometry (equirectangular, fine for a few km)
  static double _m(LatLng a, LatLng b) {
    const r = 6371008.8, rad = math.pi / 180;
    final x = (b.longitude - a.longitude) * rad * math.cos((a.latitude + b.latitude) / 2 * rad);
    final y = (b.latitude - a.latitude) * rad;
    return r * math.sqrt(x * x + y * y);
  }

  /// (distance in metres from p to segment ab, position along ab in 0..1)
  static (double, double) _project(LatLng p, LatLng a, LatLng b) {
    const rad = math.pi / 180;
    final k = math.cos(a.latitude * rad);
    final ax = a.longitude * k, ay = a.latitude, bx = b.longitude * k, by = b.latitude;
    final px = p.longitude * k, py = p.latitude;
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final q = LatLng(ay + t * dy, (ax + t * dx) / k);
    return (_m(p, q), t);
  }
}
