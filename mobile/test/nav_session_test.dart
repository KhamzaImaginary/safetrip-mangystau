import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:safetrip/nav/nav_session.dart';
import 'package:safetrip/nav/route_plan.dart';

/// Route east along 43.6N for ~8 km, then a right turn south for ~5.5 km.
RoutePlan _plan() => RoutePlan.fromEngine({
      'coords': [
        [51.00, 43.60], [51.05, 43.60], [51.10, 43.60], [51.10, 43.55],
      ],
      'steps': [
        {'type': 'depart', 'location': [51.00, 43.60], 'distance_km': 8.05, 'instruction': {'en': 'Head off'}},
        {'type': 'turn', 'modifier': 'right', 'location': [51.10, 43.60], 'distance_km': 5.56,
         'instruction': {'en': 'Turn right', 'ru': 'Поверните направо'}},
        {'type': 'arrive', 'location': [51.10, 43.55], 'distance_km': 0, 'instruction': {'en': 'You have arrived'}},
      ],
      'distance_km': 13.6, 'drive_min': 20.0, 'legs': [], 'snapped': [{'node': 'a'}, {'node': 'b'}],
    });

void main() {
  test('progress, next maneuver and remaining time', () {
    final n = NavSession(_plan());
    expect(n.totalM, closeTo(13600, 150));
    n.update(const LatLng(43.6003, 51.05)); // 30 m north of the line, half way to the turn
    expect(n.offRoute, isFalse);
    expect(n.nextStep!.text('ru'), 'Поверните направо');
    expect(n.metersToNextStep, closeTo(4030, 80));
    expect(n.remainingMin, closeTo(20 * 9570 / 13600, 0.5));
  });

  test('off route after 3 far fixes; progress never goes backwards', () {
    final n = NavSession(_plan());
    n.update(const LatLng(43.60, 51.08));
    final p = n.progressM;
    n.update(const LatLng(43.60, 51.06)); // noisy fix behind
    expect(n.progressM, p);
    for (var i = 0; i < 2; i++) {
      expect(n.update(const LatLng(43.65, 51.08)), isFalse);
    }
    expect(n.update(const LatLng(43.65, 51.08)), isTrue);
  });

  test('arrival', () {
    final n = NavSession(_plan());
    n.update(const LatLng(43.5502, 51.10));
    expect(n.arrived, isTrue);
    expect(n.nextStep!.type, 'arrive');
  });

  test('formatting', () {
    expect(formatKm(0.234, 'ru'), '230 м');
    expect(formatKm(4.26, 'ru'), '4,3 км');
    expect(formatKm(42.4, 'en'), '42 km');
    expect(formatMin(125, 'kk'), '2 сағ 5 мин');
  });
}
