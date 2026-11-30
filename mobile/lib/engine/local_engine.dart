import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;

import '../core/dataset.dart';
import '../core/guide_ai.dart';
import '../core/risk_engine.dart' as risk;
import '../core/router.dart' as router;
import '../core/texts.dart';
import 'engine.dart';
import 'http_engine.dart' show RouteError;

/// The SafeTrip engine running entirely on the phone (pure Dart, no server, no network):
/// risk assessment, routing, navigation steps and Guide AI's offline answers, computed from
/// assets/engine/mangystau.json (OpenStreetMap roads + knowledge base, built by
/// tools/build_app_data.py). Same results as the Python core - see test/core_engine_test.dart.
class LocalEngine implements SafeTripEngine {
  LocalEngine(this.ds) : guide = GuideAI(ds);

  static const asset = 'assets/engine/mangystau.json';

  final Dataset ds;
  final GuideAI guide;

  /// Last assessment (with factor/mitigation texts) and all calculation records for citations.
  risk.Assessment? lastAssessment;
  final List<Map<String, dynamic>> calc = [];

  /// Loads and decodes the data file in a background isolate (keeps the UI smooth).
  static Future<LocalEngine> load() async {
    final text = await rootBundle.loadString(asset);
    final ds = await compute(_decode, text);
    return LocalEngine(ds);
  }

  static Dataset _decode(String text) => Dataset.fromAsset(Map<String, dynamic>.from(jsonDecode(text) as Map));

  @override
  Future<bool> health() async => true;

  Map<String, dynamic> info() => {
        'ok': true,
        'edges': ds.graph.edges.length,
        'nodes': ds.graph.nodes.length,
        'places': ds.places.length,
        'source': ds.meta['source'],
        'source_date': ds.meta['source_date'],
      };

  @override
  Future<Map<String, dynamic>> assess(Map<String, dynamic> trip) async {
    final a = risk.assess(trip, ds);
    lastAssessment = a;
    calc
      ..removeWhere((c) => '${c['ref']}'.startsWith('calc:${trip['trip_id']}#'))
      ..addAll(a.calc);
    final route = <List<double>>[];
    for (final e in a.pathEdges) {
      final pts = router.edgePoints(ds, e);
      route.addAll(route.isEmpty ? pts : pts.skip(1));
    }
    return {
      'result': a.result,
      'calc': a.calc,
      'route': route,
      'display': {
        'factors': [
          for (final f in a.factors)
            {
              'code': f['code'],
              'segment': f['segment'],
              'day': f['day'],
              'text': {for (final l in langs) l: factorSentence(f, l)},
            }
        ],
        'mitigations': [
          for (final m in a.mitigations) {'code': m['code'], 'param': m['param'], 'factor': m['factor'], 'text': m['text']}
        ],
        'disclaimer': disclaimer,
      },
    };
  }

  /// Typed questions need the language model on a server; offline, Guide AI answers the
  /// suggested questions (see [guide]).
  @override
  Future<Map<String, dynamic>> ask(Map<String, dynamic> question) async {
    final lang = '${question['lang'] ?? 'ru'}';
    const text = {
      'ru': 'Свободные вопросы работают при подключении к серверу. Офлайн выберите вопрос из подсказок.',
      'kk': 'Еркін сұрақтар серверге қосылғанда жұмыс істейді. Офлайн режимде ұсынылған сұрақты таңдаңыз.',
      'en': 'Typed questions work when connected to the server. Offline, pick one of the suggested questions.',
    };
    return {
      'qid': question['qid'],
      'answer': text[lang] ?? text['en'],
      'citations': <String>[],
      'abstained': true,
      'lang': lang,
      'missing': <String>[],
    };
  }

  /// Guide AI answer to a suggested question, in the brief's answer shape.
  Map<String, dynamic> answerChip(GuideChip chip, GuideContext ctx, String lang) {
    final a = guide.answer(chip, ctx, lang);
    calc.addAll(a.calc);
    return {
      'answer': a.text,
      'citations': a.citations,
      'abstained': a.abstained,
      'lang': lang,
      'missing': a.missing,
    };
  }

  @override
  Future<Map<String, dynamic>?> ref(String citation) async {
    if (citation.startsWith('kb:place:')) {
      final rest = citation.substring('kb:place:'.length);
      final i = rest.indexOf('#');
      final pid = i < 0 ? rest : rest.substring(0, i);
      final field = i < 0 ? '' : rest.substring(i + 1);
      final p = ds.places[pid];
      if (p == null) return null;
      final value = field == 'names' ? p['names'] : ((p['fields'] as Map?) ?? const {})[field];
      if (value == null) return null;
      return {
        'ref': citation,
        'place_id': pid,
        'field': field,
        'value': value,
        'source': p['source'],
        'source_date': p['source_date'],
        'synthetic': p['synthetic'] ?? false,
      };
    }
    for (final c in calc.reversed) {
      if (c['ref'] == citation) return c;
    }
    return null;
  }

  String _name(Map<String, dynamic> p, String lang) {
    final l = (p['names'] as Map?)?[lang];
    return (l is List && l.isNotEmpty) ? '${l.first}' : '${p['id']}';
  }

  @override
  Future<List<Map<String, dynamic>>> nodes() async {
    final placeOf = <String, Map<String, dynamic>>{};
    for (final p in ds.places.values) {
      final n = p['node'];
      if (n is String && (!placeOf.containsKey(n) || p['type'] == 'settlement')) placeOf[n] = p;
    }
    final out = <Map<String, dynamic>>[];
    for (final n in placeOf.keys.toList()..sort()) {
      if (!ds.graph.nodes.contains(n)) continue;
      final c = ds.nodeCoords(n);
      final p = placeOf[n]!;
      out.add({
        'id': n,
        'lon': c?[0],
        'lat': c?[1],
        'type': p['type'],
        'place': p['id'],
        'name': {for (final l in langs) l: _name(p, l)},
      });
    }
    return out;
  }

  @override
  Future<Map<String, dynamic>?> nearest(double lat, double lon) async {
    try {
      final (n, d) = router.snap(ds, lat, lon);
      final c = ds.graph.nodeCoords[n]!;
      return {'id': n, 'distance_km': d, 'lon': c[0], 'lat': c[1]};
    } on router.NavError {
      return null;
    }
  }

  @override
  Future<Map<String, dynamic>> roadsGeoJson() async => {'type': 'FeatureCollection', 'features': <Object>[]};

  @override
  Future<Map<String, dynamic>> route(List<Map<String, dynamic>> points, {String drive = '4WD'}) async {
    try {
      return router.planRoute(ds, points, drive: drive);
    } on router.NavError catch (e) {
      throw RouteError(e.message);
    }
  }

  @override
  Future<Map<String, dynamic>> loadPack(Map<String, dynamic> pack) async => ds.mergePack(pack);

  @override
  Future<Map<String, dynamic>> packageManifest() async =>
      throw EngineUnavailable('the offline data is built into the app; updates come from a server');
}
