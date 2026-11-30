import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:safetrip/sos/sos_composer.dart';
import 'package:safetrip/sos/sos_watchdog.dart';
import 'package:safetrip/time_util.dart';

/// Same fixture as core/tests/test_sos.py: the Dart and Python composers must agree.
void main() {
  final fixture = jsonDecode(File('../schemas/fixtures/sos_cases.json').readAsStringSync()) as Map;

  for (final c in (fixture['cases'] as List).cast<Map>()) {
    final i = (c['input'] as Map).cast<String, dynamic>();
    test('composer matches Python: ${(i['description'] as String).split(' ').take(3).join(' ')}', () {
      final r = composeSos(
        lon: (i['lon'] as num?)?.toDouble(),
        lat: (i['lat'] as num?)?.toDouble(),
        approx: i['approx'] as bool,
        people: i['people'] as int?,
        vehicles: i['vehicles'] as int?,
        drive: i['drive'] as String?,
        waterLeftL: (i['water_left_l'] as num?)?.toDouble(),
        description: i['description'] as String?,
        returnBy: i['return_by'] as String?,
        tripId: i['trip_id'] as String?,
      );
      expect(r, equals(c['expected']));
    });
  }

  test('num1 mirrors Python half-up rounding', () {
    expect(num1(6), '6');
    expect(num1(12.5), '12.5');
    expect(num1(1.15), '1.2');
    expect(num1(2.04), '2');
  });

  test('dead-man switch fires only after the control time', () {
    final now = parseAktau('2026-11-28T10:00:00+05:00');
    final w = SosWatchdog()..arm('2026-11-28T18:00:00+05:00', now);
    expect(w.tick(parseAktau('2026-11-28T18:00:00+05:00')), isFalse);
    expect(w.tick(parseAktau('2026-11-28T18:01:00+05:00'), draftText: 'SOS'), isTrue);
    expect(w.s.state, 'prepared');
    w.reportOnline(parseAktau('2026-11-28T18:05:00+05:00'));
    expect(w.s.state, 'prepared'); // only the user can cancel after the alarm
  });

  test('back online before the control time disarms', () {
    final now = parseAktau('2026-11-28T10:00:00+05:00');
    final w = SosWatchdog()..arm('2026-11-28T18:00:00+05:00', now);
    w.reportOnline(parseAktau('2026-11-28T12:00:00+05:00'));
    expect(w.s.state, 'cancelled');
    expect(w.s.reason, 'back_online');
  });
}
