/// Astronomical sunset/sunrise - a port of core/safetrip/sun.py (NOAA solar position after
/// Meeus, evaluated at local noon, zenith 90.833 deg, UTC+5). Used only when a trip does not
/// give sunset times for a point.
library;

import 'dart:math' as math;

import 'fmt.dart';

const double _tzHours = 5.0;

double _rad(double d) => d * math.pi / 180.0;
double _deg(double r) => r * 180.0 / math.pi;

/// (sunrise, sunset) in minutes after local midnight, or null (polar day/night).
(double, double)? _sunMinutes(int y, int m, int d, double lat, double lon) {
  final days = DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 86400000;
  final jd = days + 2440587.5 + (12.0 - _tzHours) / 24.0; // Julian day at local noon
  final t = (jd - 2451545.0) / 36525.0;
  final l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)) % 360.0;
  final mm = 357.52911 + t * (35999.05029 - 0.0001537 * t);
  final e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t);
  final mr = _rad(mm);
  final c = math.sin(mr) * (1.914602 - t * (0.004817 + 0.000014 * t)) +
      math.sin(2 * mr) * (0.019993 - 0.000101 * t) +
      math.sin(3 * mr) * 0.000289;
  final omega = _rad(125.04 - 1934.136 * t);
  final appLong = _rad(l0 + c - 0.00569 - 0.00478 * math.sin(omega));
  final eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60;
  final eps = _rad(eps0 + 0.00256 * math.cos(omega));
  final decl = math.asin(math.sin(eps) * math.sin(appLong));
  final yy = math.pow(math.tan(eps / 2), 2).toDouble();
  final l0r = _rad(l0);
  final eqtime = 4 *
      _deg(yy * math.sin(2 * l0r) -
          2 * e * math.sin(mr) +
          4 * e * yy * math.sin(mr) * math.cos(2 * l0r) -
          0.5 * yy * yy * math.sin(4 * l0r) -
          1.25 * e * e * math.sin(2 * mr));
  final latr = _rad(lat);
  final cosHa = math.cos(_rad(90.833)) / (math.cos(latr) * math.cos(decl)) - math.tan(latr) * math.tan(decl);
  if (cosHa < -1.0 || cosHa > 1.0) return null;
  final ha = _deg(math.acos(cosHa));
  final noon = 720.0 - 4.0 * lon - eqtime + _tzHours * 60.0;
  return (noon - 4.0 * ha, noon + 4.0 * ha);
}

/// Local midnight (UTC+5) of a calendar date, as a UTC instant.
DateTime _localMidnight(int y, int m, int d) => DateTime.utc(y, m, d).subtract(aktauOffset);

/// (sunrise, sunset) for a calendar date at a point, or null.
(DateTime, DateTime)? sunriseSunset(int y, int m, int d, double lon, double lat) {
  final r = _sunMinutes(y, m, d, lat, lon);
  if (r == null) return null;
  final base = _localMidnight(y, m, d);
  return (addMinutes(base, r.$1), addMinutes(base, r.$2));
}

/// The two (sunset, next sunrise) windows that can contain [moment].
List<(DateTime, DateTime)> nightWindowsAround(DateTime moment, double lon, double lat) {
  final (y, m, d) = aktauDate(moment);
  final day = DateTime.utc(y, m, d);
  final out = <(DateTime, DateTime)>[];
  for (final day0 in [day.subtract(const Duration(days: 1)), day]) {
    final next = day0.add(const Duration(days: 1));
    final a = sunriseSunset(day0.year, day0.month, day0.day, lon, lat);
    final b = sunriseSunset(next.year, next.month, next.day, lon, lat);
    if (a != null && b != null) out.add((a.$2, b.$1));
  }
  return out;
}

/// Today's (sunrise, sunset) at a point, for the Guide AI.
(DateTime, DateTime)? sunTimesOn(DateTime moment, double lon, double lat) {
  final (y, m, d) = aktauDate(moment);
  return sunriseSunset(y, m, d, lon, lat);
}
