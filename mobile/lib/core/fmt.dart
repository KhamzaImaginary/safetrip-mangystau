/// Time zone, rounding and number/time formatting - a line-by-line port of
/// core/safetrip/fmt.py. All SafeTrip times are UTC+5 (Aktau). Thresholds are always
/// compared on raw doubles; these helpers are for output only.
///
/// Internally every time is a UTC [DateTime]; [iso] renders it with "+05:00".
library;

const Duration aktauOffset = Duration(hours: 5);

final RegExp _hasOffset = RegExp(r'(Z|z|[+-]\d\d:?\d\d)$');

/// Parses ISO 8601; values without an offset are taken as UTC+5. Throws FormatException.
DateTime parseDt(String value) {
  var v = value.trim();
  if (!_hasOffset.hasMatch(v)) v = '$v+05:00';
  return DateTime.parse(v).toUtc();
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "YYYY-MM-DDTHH:MM:SS+05:00" (seconds truncated, like Python isoformat(timespec="seconds")).
String iso(DateTime dt) {
  final t = dt.toUtc().add(aktauOffset);
  return '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}'
      'T${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}+05:00';
}

/// HH:MM in Aktau time.
String hhmm(DateTime dt) {
  final t = dt.toUtc().add(aktauOffset);
  return '${_two(t.hour)}:${_two(t.minute)}';
}

/// Aktau calendar date (year, month, day) of an instant.
(int, int, int) aktauDate(DateTime dt) {
  final t = dt.toUtc().add(aktauOffset);
  return (t.year, t.month, t.day);
}

/// Adds fractional minutes the way Python's timedelta(minutes=x) does (microsecond precision).
DateTime addMinutes(DateTime t, double minutes) =>
    t.add(Duration(microseconds: (minutes * 60000000).round()));

/// Decimal ROUND_HALF_UP of the shortest decimal form of [x] (Python: Decimal(repr(x)).quantize).
/// Returns an int when the result is integral (Python prints those without ".0").
num halfUp(double x, int places) {
  if (x.isNaN || x.isInfinite) return x;
  var s = x.toString();
  if (s.contains('e') || s.contains('E')) {
    // tiny or huge values: plain rounding is exact enough for SafeTrip's magnitudes
    final f = _pow10(places);
    return _asNum((x * f).round() / f);
  }
  final neg = s.startsWith('-');
  if (neg) s = s.substring(1);
  final parts = s.split('.');
  final intPart = parts[0];
  final frac = parts.length > 1 ? parts[1] : '';
  if (frac.length <= places) return _asNum(x);
  final keep = frac.substring(0, places);
  final up = frac.codeUnitAt(places) >= 0x35; // '5'
  var n = BigInt.parse('$intPart$keep');
  if (up) n += BigInt.one;
  var digits = n.toString().padLeft(places + 1, '0');
  final whole = digits.substring(0, digits.length - places);
  final fraction = digits.substring(digits.length - places);
  final text = places > 0 ? '$whole.$fraction' : whole;
  final v = double.parse(text);
  return _asNum(neg ? -v : v);
}

double _pow10(int p) {
  var f = 1.0;
  for (var i = 0; i < p; i++) {
    f *= 10;
  }
  return f;
}

num _asNum(double v) => (v == v.truncateToDouble() && v.abs() < 9e15) ? v.toInt() : v;

/// Distance for output: 0.1 km.
num km(double x) => halfUp(x, 1);

/// Time for output: nearest minute.
int minutes(double x) => halfUp(x, 0).toInt();

num numOut(double x, [int places = 1]) => halfUp(x, places);

/// Number as text; ru/kk use a decimal comma.
String numText(num x, String lang, [int places = 1]) {
  final s = halfUp(x.toDouble(), places).toString();
  return (lang == 'ru' || lang == 'kk') ? s.replaceAll('.', ',') : s;
}

int ceilInt(double x) => (x - 1e-9).ceil();

double toDouble(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.parse(v.trim());
  throw FormatException('not a number: $v');
}

int toInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return double.parse(v.trim()).toInt();
  throw FormatException('not a number: $v');
}
