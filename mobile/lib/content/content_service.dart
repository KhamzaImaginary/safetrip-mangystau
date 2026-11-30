import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Downloadable content packs - currently the sacred-site etiquette pack (content/sacred_rules.json,
/// researched from public sources and listed with them). Downloaded while online, stored on the
/// phone, then loaded into the on-phone engine on every start so Guide AI can answer
/// "how to behave at ..." offline, with citations.
class SacredPack {
  SacredPack(this.json);

  final Map<String, dynamic> json;

  int get version => (json['version'] as num?)?.toInt() ?? 0;
  String get sourceDate => '${json['source_date'] ?? ''}';

  List<Map<String, dynamic>> get places =>
      [for (final p in (json['places'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];

  List<Map<String, dynamic>> get general =>
      [for (final g in (json['general'] as List? ?? const [])) Map<String, dynamic>.from(g as Map)];

  List<Map<String, dynamic>> get sources =>
      [for (final s in (json['sources'] as List? ?? const [])) Map<String, dynamic>.from(s as Map)];

  String note(String lang) => '${(json['note'] as Map?)?[lang] ?? ''}';

  /// Rules of the pack site within [radiusKm] of a position (or null).
  Map<String, dynamic>? siteNear(double lat, double lon, {double radiusKm = 2.0}) {
    Map<String, dynamic>? best;
    var bestD = radiusKm;
    for (final s in places) {
      final c = s['coordinates'] as List?;
      if (c == null || c.length < 2) continue;
      final d = _km(lat, lon, (c[1] as num).toDouble(), (c[0] as num).toDouble());
      if (d <= bestD) {
        bestD = d;
        best = s;
      }
    }
    return best;
  }

  static double _km(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0088, rad = math.pi / 180;
    final dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1 * rad) * math.cos(lat2 * rad) * math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
  }
}

class ContentService {
  static Future<File> _file() async =>
      File(p.join((await getApplicationDocumentsDirectory()).path, 'content', 'sacred_rules.json'));

  static Future<SacredPack?> loadLocal() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return null;
      return SacredPack(Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map));
    } catch (_) {
      return null;
    }
  }

  /// Downloads and stores the pack. Throws with a readable message on failure.
  static Future<SacredPack> download(String url, {http.Client? client}) async {
    if (url.isEmpty) throw StateError('No download address for the etiquette pack (Settings -> Content)');
    final r = await (client ?? http.Client())
        .get(Uri.parse(url), headers: {'User-Agent': 'SafeTripMangystau/1.0'}).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw StateError('HTTP ${r.statusCode} from $url');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || j['pack'] != 'sacred_rules' || j['places'] is! List) {
      throw StateError('That address did not return a SafeTrip etiquette pack');
    }
    final f = await _file();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(j));
    return SacredPack(Map<String, dynamic>.from(j));
  }
}
