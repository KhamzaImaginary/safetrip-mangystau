// Parity: the on-phone Dart engine must give exactly what the Python engine gives.
// Cases are recorded from the Python test suite by tools/export_engine_fixtures.py
// (T-001, Appendix A edge cases, engine rules, navigation).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safetrip/core/dataset.dart';
import 'package:safetrip/core/guide_ai.dart';
import 'package:safetrip/core/risk_engine.dart';
import 'package:safetrip/core/router.dart';

/// Deep equality; numbers equal within 1e-6 (JSON ints vs doubles), map key order ignored.
String? diff(Object? a, Object? b, [String path = r'$', double tol = 1e-6]) {
  if (a is num && b is num) return (a - b).abs() <= tol ? null : '$path: $a != $b';
  if (a is Map && b is Map) {
    final keys = {...a.keys, ...b.keys};
    for (final k in keys) {
      if (!a.containsKey(k)) return '$path.$k missing in actual';
      if (!b.containsKey(k)) return '$path.$k unexpected in actual (${a[k]})';
      final d = diff(a[k], b[k], '$path.$k', tol);
      if (d != null) return d;
    }
    return null;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return '$path: length ${a.length} != ${b.length}  ($a vs $b)';
    for (var i = 0; i < a.length; i++) {
      final d = diff(a[i], b[i], '$path[$i]', tol);
      if (d != null) return d;
    }
    return null;
  }
  return a == b ? null : '$path: "$a" != "$b"';
}

void main() {
  final fx = jsonDecode(File('test/fixtures/engine_cases.json').readAsStringSync()) as Map<String, dynamic>;
  Dataset ds(int i) => Dataset.fromFixture(Map<String, dynamic>.from((fx['datasets'] as List)[i] as Map));

  group('risk engine parity', () {
    final cases = (fx['assess'] as List).cast<Map>();
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i];
      test('${c['name']} #$i', () {
        final a = assess(Map<String, dynamic>.from(c['trip'] as Map), ds(c['ds'] as int));
        final d = diff(a.result, c['expected']);
        expect(d, isNull, reason: d);
      });
    }
  });

  group('router parity', () {
    final cases = (fx['route'] as List).cast<Map>();
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i];
      test('${c['name']} #$i', () {
        final r = planRoute(ds(c['ds'] as int), [for (final p in c['points'] as List) p as Map],
            drive: '${c['drive'] ?? '4WD'}');
        final exp = c['expected'] as Map;
        for (final k in ['distance_km', 'drive_min', 'edges', 'snapped', 'legs', 'surfaces_km']) {
          final d = diff(r[k], exp[k], k, 1.5e-3); // Python round() vs Dart rounding at the last digit
          expect(d, isNull, reason: d);
        }
        final steps = [
          for (final s in r['steps'] as List)
            {for (final k in ['type', 'modifier', 'distance_km', 'road', 'surface', 'instruction']) k: (s as Map)[k]}
        ];
        final d = diff(steps, exp['steps'], 'steps', 1.5e-3);
        expect(d, isNull, reason: d);
      });
    }
  });

  test('T-001 is red with fuel_gap (brief 5.1)', () {
    final i = (fx['assess'] as List).indexWhere((c) => '${(c as Map)['name']}'.contains('t001'));
    final c = (fx['assess'] as List)[i] as Map;
    final a = assess(Map<String, dynamic>.from(c['trip'] as Map), ds(c['ds'] as int));
    expect(a.result['risk'], 'red');
    expect((a.result['factors'] as List).first['code'], 'fuel_gap');
    expect(a.mitigations, isNotEmpty);
  });

  group('Guide AI offline answers', () {
    final c = (fx['assess'] as List).firstWhere((c) => '${(c as Map)['name']}'.contains('t001')) as Map;
    final data = ds(c['ds'] as int);
    final trip = Map<String, dynamic>.from(c['trip'] as Map);
    final a = assess(trip, data);
    final guide = GuideAI(data);
    final ctx = GuideContext(
      tripId: 'T-001',
      trip: trip,
      assessment: a,
      fromNode: 'A',
      targetNode: 'C',
      departAt: DateTime.utc(2026, 11, 28, 9), // 14:00 Aktau
      routeNodes: const ['A', 'B', 'C'],
    );

    test('chips exist in all three languages', () {
      final chips = guide.suggestions(ctx);
      expect(chips.length, greaterThanOrEqualTo(8));
      for (final ch in chips) {
        for (final l in ['ru', 'kk', 'en']) {
          expect(ch.label[l], isNotEmpty);
        }
      }
    });

    for (final lang in ['ru', 'kk', 'en']) {
      test('every chip answers or abstains ($lang)', () {
        for (final ch in guide.suggestions(ctx)) {
          final ans = guide.answer(ch, ctx, lang);
          expect(ans.text, isNotEmpty, reason: ch.id);
          if (!ans.abstained) expect(ans.citations, isNotEmpty, reason: ch.id);
        }
      });
    }

    test('sunset: T-001 arrives 16:00, sunset 17:00 (input window) -> yes, cites the route', () {
      final ch = guide.suggestions(ctx).firstWhere((x) => x.id == 'sunset');
      final ans = guide.answer(ch, ctx, 'ru');
      expect(ans.abstained, isFalse);
      expect(ans.text, contains('16:00'));
      expect(ans.text, contains('17:00'));
      expect(ans.citations, ['calc:T-001#route']);
    });

    test('fuel: 90 km against 100 km x 0.8 = 80 km -> no', () {
      final ch = guide.suggestions(ctx).firstWhere((x) => x.id == 'fuel_enough');
      final ans = guide.answer(ch, ctx, 'en');
      expect(ans.text, startsWith('No.'));
      expect(ans.text, contains('90'));
    });

    test('risks without a checked trip -> abstains, names what is missing', () {
      final bare = GuideContext(tripId: 'x', departAt: DateTime.utc(2026, 11, 28));
      final ans = guide.answer(GuideChip('risks', const {'en': 'risks'}), bare, 'kk');
      expect(ans.abstained, isTrue);
      expect(ans.missing, ['trip_details']);
    });
  });
}
