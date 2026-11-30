import 'dart:math' as math;

import '../time_util.dart';

/// Dart port of core/safetrip/sos.py `compose` so SOS works on the phone even
/// when the engine is not running. Both are tested against
/// schemas/fixtures/sos_cases.json (see test/sos_composer_test.dart).
///
/// Output: <= 160 characters, ASCII (Latin) only. Never sends anything.
const int sosMaxChars = 160;
const String _sep = ' | ';
const int _minDesc = 8;

const Map<String, String> _tr = {
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'yo', 'ж': 'zh', 'з': 'z', 'и': 'i',
  'й': 'y', 'к': 'k', 'л': 'l', 'м': 'm', 'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't',
  'у': 'u', 'ф': 'f', 'х': 'kh', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch', 'ъ': '', 'ы': 'y', 'ь': '',
  'э': 'e', 'ю': 'yu', 'я': 'ya',
  // Kazakh letters
  'ә': 'a', 'ғ': 'gh', 'қ': 'q', 'ң': 'ng', 'ө': 'o', 'ұ': 'u', 'ү': 'u', 'һ': 'h', 'і': 'i',
};

/// A few accented Latin letters. Python uses Unicode NFKD for all of them;
/// characters outside this table become '?' here (known, minor divergence).
const Map<String, String> _accents = {
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ó': 'o', 'ò': 'o',
  'ô': 'o', 'ö': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ç': 'c', 'ñ': 'n', 'ş': 's', 'ğ': 'g',
};

String toLatin(String text) {
  final buf = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    final mapped = _tr[ch];
    if (mapped != null) {
      buf.write(mapped);
    } else if (rune < 128) {
      buf.write(ch);
    } else {
      buf.write(_accents[ch] ?? '?');
    }
  }
  final s = buf.toString().replaceAll('|', '/');
  return s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
}

/// Mirrors Python Decimal(repr(x)).quantize(Decimal('0.1'), ROUND_HALF_UP).
String num1(double x) {
  var s = x.toString();
  if (s.contains('e') || s.contains('E')) s = x.toStringAsFixed(6);
  final neg = s.startsWith('-');
  if (neg) s = s.substring(1);
  final parts = s.split('.');
  final frac = parts.length > 1 ? parts[1] : '';
  var scaled = int.parse(parts[0]) * 10 + (frac.isNotEmpty ? int.parse(frac[0]) : 0);
  if (frac.length > 1 && int.parse(frac[1]) >= 5) scaled += 1;
  final sign = neg && scaled != 0 ? '-' : '';
  return scaled % 10 == 0 ? '$sign${scaled ~/ 10}' : '$sign${scaled ~/ 10}.${scaled % 10}';
}

String _coord(double v, String pos, String neg, int places) =>
    '${v.abs().toStringAsFixed(places)}${v >= 0 ? pos : neg}';

Map<String, dynamic> composeSos({
  required double? lon,
  required double? lat,
  required bool approx,
  required int? people,
  required int? vehicles,
  required String? drive,
  required double? waterLeftL,
  required String? description,
  String? returnBy,
  String? tripId,
}) {
  final missing = <String>[
    if (lon == null || lat == null) 'coordinates',
    if (people == null) 'people',
    if (vehicles == null) 'vehicles',
    if (waterLeftL == null) 'water_left_l',
    if ((description ?? '').trim().isEmpty) 'description',
  ];
  if (missing.isNotEmpty) {
    return {'status': 'needs_input', 'missing': missing, 'text': null, 'length': 0};
  }
  final places = approx ? 3 : 5;
  final head = 'SOS ${approx ? '~' : ''}${_coord(lat!, 'N', 'S', places)} ${_coord(lon!, 'E', 'W', places)}';
  final group = '${people}ppl ${vehicles}car ${toLatin((drive == null || drive.isEmpty) ? '?' : drive).toUpperCase()}';
  final water = 'water ${num1(waterLeftL!)}L';
  var tail = <String>[if (returnBy != null && returnBy.isNotEmpty) 'ret ${ddmmHhmm(parseAktau(returnBy))}'];
  final desc = toLatin(description!);

  int fit(List<String> t) => sosMaxChars - [head, group, water, ...t].join(_sep).length - _sep.length;

  var budget = fit(tail);
  if (budget < _minDesc && tail.isNotEmpty) {
    tail = [];
    budget = fit(tail);
  }
  final d = desc.length <= budget
      ? desc
      : '${desc.substring(0, math.max(0, budget - 2)).trimRight()}..';
  final parts = [head, group, water, d, ...tail];
  if (tripId != null && tripId.isNotEmpty) {
    final tid = String.fromCharCodes(tripId.runes.map((r) => (r < 128 && r != 0x7C) ? r : 0x3F));
    if ([...parts, 'trip $tid'].join(_sep).length <= sosMaxChars) parts.add('trip $tid');
  }
  final text = parts.join(_sep);
  return {'status': 'prepared', 'missing': <String>[], 'text': text, 'length': text.length};
}
