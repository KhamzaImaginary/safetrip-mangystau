/// Everything the on-phone engine computes with: road graph, KB places, mitigations, cliffs,
/// plus road pieces and areas for drawing the map. Port of core/safetrip/data.py.
///
/// Two loaders:
///  * [Dataset.fromAsset]   - the app's compact file assets/engine/mangystau.json
///                            (written by tools/build_app_data.py; format documented there);
///  * [Dataset.fromFixture] - test fixtures written by tools/export_engine_fixtures.py.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'graph.dart';

class Mitigation {
  Mitigation({required this.code, required this.factor, required this.param, required this.condition, required this.text});

  factory Mitigation.fromJson(Map m) => Mitigation(
        code: '${m['code']}',
        factor: '${m['factor']}',
        param: '${m['param'] ?? ''}',
        condition: '${m['condition'] ?? 'always'}',
        text: {for (final e in ((m['text'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
      );

  final String code;
  final String factor;
  final String param;
  final String condition;
  final Map<String, String> text;
}

class Cliffs {
  Cliffs(this.lines);
  final List<List<List<double>>> lines;

  /// Distance in metres from a point to the nearest cliff edge, or null when no cliffs are known.
  double? distanceM(double lon, double lat) {
    if (lines.isEmpty) return null;
    final kx = 111320.0 * math.cos(lat * math.pi / 180), ky = 110540.0;
    var best = double.infinity;
    for (final line in lines) {
      final pts = [for (final p in line) [(p[0] - lon) * kx, (p[1] - lat) * ky]];
      for (var i = 0; i + 1 < pts.length; i++) {
        final x1 = pts[i][0], y1 = pts[i][1], x2 = pts[i + 1][0], y2 = pts[i + 1][1];
        final dx = x2 - x1, dy = y2 - y1;
        final l2 = dx * dx + dy * dy;
        final t = l2 == 0 ? 0.0 : (-(x1 * dx + y1 * dy) / l2).clamp(0.0, 1.0);
        best = math.min(best, math.sqrt(math.pow(x1 + t * dx, 2) + math.pow(y1 + t * dy, 2)));
      }
    }
    return best;
  }
}

/// A road line for the map (both directions of a road share one piece).
class RoadPiece {
  RoadPiece(this.kind, this.surface, this.name, this.geom);
  final int kind; // 0 major, 1 minor, 2 track
  final String surface;
  final String name;
  final Float64List geom; // lon, lat, lon, lat, ...
}

class Dataset {
  Dataset({
    required this.graph,
    required this.places,
    required this.mitigations,
    required this.cliffs,
    this.pieces = const [],
    this.areas = const {},
    this.meta = const {},
  }) {
    reindex();
  }

  final Graph graph;
  final Map<String, Map<String, dynamic>> places; // insertion order = file order (as in Python)
  final List<Mitigation> mitigations;
  final Cliffs cliffs;
  final List<RoadPiece> pieces;
  final Map<String, List<Float64List>> areas; // sea, islands, water, town, industrial, salt, green
  final Map<String, dynamic> meta;
  final Map<String, Map<String, dynamic>> trips = {};

  Map<String, List<Map<String, dynamic>>> _byNode = {};

  void reindex() {
    final idx = <String, List<Map<String, dynamic>>>{};
    for (final p in places.values) {
      final n = p['node'];
      if (n is String) idx.putIfAbsent(n, () => []).add(p);
    }
    _byNode = idx;
  }

  List<Map<String, dynamic>> placeByNode(String node) => _byNode[node] ?? const [];

  /// Place coordinates win over the road graph's (as in data.py).
  List<double>? nodeCoords(String node) {
    for (final p in placeByNode(node)) {
      final c = p['coordinates'];
      if (c is List && c.length >= 2) return [(c[0] as num).toDouble(), (c[1] as num).toDouble()];
    }
    return graph.nodeCoords[node];
  }

  // ------------------------------------------------------------------ loaders
  static const _surfaces = ['asphalt', 'grader', 'dirt', 'offroad'];

  static Float64List _undelta(List seq, double scale, [int start = 0]) {
    final n = (seq.length - start) ~/ 2;
    final out = Float64List(n * 2);
    var x = 0, y = 0;
    for (var i = 0; i < n; i++) {
      x += (seq[start + 2 * i] as num).toInt();
      y += (seq[start + 2 * i + 1] as num).toInt();
      out[2 * i] = x / scale;
      out[2 * i + 1] = y / scale;
    }
    return out;
  }

  static Map<String, Map<String, dynamic>> _placeMap(List? list) {
    final m = <String, Map<String, dynamic>>{};
    for (final p in list ?? const []) {
      final rec = Map<String, dynamic>.from(p as Map);
      m['${rec['id']}'] = rec;
    }
    return m;
  }

  /// The app's compact data file (tools/build_app_data.py).
  factory Dataset.fromAsset(Map<String, dynamic> d) {
    final nodes = [for (final n in d['nodes'] as List) '$n'];
    final strs = [for (final s in d['strs'] as List) '$s'];
    final nxy = _undelta(d['nxy'] as List, 1e6);
    final pieces = <RoadPiece>[];
    for (final p in d['pieces'] as List) {
      final row = p as List;
      pieces.add(RoadPiece((row[0] as num).toInt(), _surfaces[(row[1] as num).toInt()], strs[(row[2] as num).toInt()],
          _undelta(row, 1e5, 3)));
    }
    final eids = d['eids'] as List;
    final rows = d['edges'] as List;
    final edges = <Edge>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i] as List;
      final flags = (r[4] as num).toInt();
      final zone = strs[(r[9] as num).toInt()];
      edges.add(Edge(
        id: '${eids[i]}',
        src: nodes[(r[0] as num).toInt()],
        dst: nodes[(r[1] as num).toInt()],
        lengthKm: (r[2] as num).toDouble(),
        surface: _surfaces[(r[3] as num).toInt()],
        offroad: flags & 1 != 0,
        requires4wd: flags & 2 != 0,
        noCoverage: flags & 4 != 0,
        sor: flags & 8 != 0,
        openTerrain: flags & 16 != 0,
        restricted: flags & 32 != 0,
        zone: zone.isEmpty ? null : zone,
        geom: pieces[(r[5] as num).toInt()].geom,
        reversed: (r[6] as num).toInt() == 1,
        name: strs[(r[7] as num).toInt()],
        highway: strs[(r[8] as num).toInt()],
      ));
    }
    final graph = Graph(edges);
    // node coordinates from the file (more exact than the 1e-5 road geometry)
    for (var i = 0; i < nodes.length; i++) {
      graph.nodeCoords[nodes[i]] = [nxy[2 * i], nxy[2 * i + 1]];
    }
    final areas = <String, List<Float64List>>{};
    final a = (d['areas'] as Map?) ?? const {};
    for (final e in a.entries) {
      areas['${e.key}'] = [for (final ring in e.value as List) _undelta(ring as List, 1e5)];
    }
    return Dataset(
      graph: graph,
      places: _placeMap(d['places'] as List?),
      mitigations: [for (final m in (d['mitigations'] as List? ?? const [])) Mitigation.fromJson(m as Map)],
      cliffs: Cliffs(const []),
      pieces: pieces,
      areas: areas,
      meta: Map<String, dynamic>.from((d['meta'] as Map?) ?? const {}),
    );
  }

  /// Test fixtures (tools/export_engine_fixtures.py): edges as plain property maps.
  factory Dataset.fromFixture(Map<String, dynamic> d) {
    final edges = <Edge>[];
    for (final e in d['edges'] as List) {
      final p = e as Map;
      final coords = (p['coords'] as List?) ?? const [];
      Float64List? geom;
      if (coords.isNotEmpty) {
        geom = Float64List(coords.length * 2);
        for (var i = 0; i < coords.length; i++) {
          final c = coords[i] as List;
          geom[2 * i] = (c[0] as num).toDouble();
          geom[2 * i + 1] = (c[1] as num).toDouble();
        }
      }
      edges.add(Edge(
        id: '${p['id']}',
        src: '${p['from']}',
        dst: '${p['to']}',
        lengthKm: (p['length_km'] as num).toDouble(),
        surface: '${p['surface']}',
        offroad: p['offroad'] == true,
        requires4wd: p['requires_4wd'] == true,
        noCoverage: p['no_coverage'] == true,
        sor: p['sor'] == true,
        openTerrain: p['open_terrain'] == true,
        restricted: p['restricted'] == true,
        zone: p['zone'] as String?,
        geom: geom,
        name: '${p['name'] ?? ''}',
        highway: '${p['highway'] ?? ''}',
      ));
    }
    return Dataset(
      graph: Graph(edges),
      places: _placeMap(d['places'] as List?),
      mitigations: [for (final m in (d['mitigations'] as List? ?? const [])) Mitigation.fromJson(m as Map)],
      cliffs: Cliffs([
        for (final line in (d['cliffs'] as List? ?? const []))
          [for (final pt in line as List) [((pt as List)[0] as num).toDouble(), (pt[1] as num).toDouble()]]
      ]),
    );
  }

  // ------------------------------------------------------------------ content packs
  /// Merges a downloaded content pack (sacred-site etiquette) - port of content.py merge_pack:
  /// adds the pack's places, copies each site's rules onto OSM sacred places within 2 km,
  /// and links pack sites to the nearest road node within 2 km.
  Map<String, dynamic> mergePack(Map<String, dynamic> pack) {
    final list = pack['places'];
    if (list is! List) throw const FormatException("not a SafeTrip content pack (needs a 'places' list)");
    final added = <String>[], linked = <String>[];
    for (final raw in list) {
      final rec = Map<String, dynamic>.from(raw as Map);
      final id = rec['id'];
      if (id is! String || rec['names'] == null) continue;
      places[id] = rec;
      added.add(id);
      final c = rec['coordinates'];
      final rules = (rec['fields'] as Map?)?['rules'];
      if (c is! List || rules == null) continue;
      final cx = (c[0] as num).toDouble(), cy = (c[1] as num).toDouble();
      for (final p in places.values.toList()) {
        if (identical(p, rec) || p['type'] != 'sacred' || '${p['id']}'.startsWith('sacred:')) continue;
        final pc = p['coordinates'];
        List<double>? xy;
        if (pc is List && pc.length >= 2) {
          xy = [(pc[0] as num).toDouble(), (pc[1] as num).toDouble()];
        } else if (p['node'] is String) {
          xy = graph.nodeCoords[p['node']];
        }
        if (xy != null && lonLatKm(cx, cy, xy[0], xy[1]) <= 2.0) {
          final fields = (p['fields'] as Map?) ?? <String, dynamic>{};
          if (fields['rules'] == null) {
            p['fields'] = {...fields, 'rules': rules};
            p['rules_source'] = id;
            linked.add('${p['id']}');
          }
        }
      }
      if (rec['node'] == null) {
        String? best;
        var bestD = double.infinity;
        graph.nodeCoords.forEach((n, xy) {
          final dd = lonLatKm(cx, cy, xy[0], xy[1]);
          if (dd < bestD) {
            bestD = dd;
            best = n;
          }
        });
        if (best != null && bestD <= 2.0) rec['node'] = best;
      }
    }
    reindex();
    return {'pack': pack['pack'], 'version': pack['version'], 'added': added, 'linked': linked};
  }
}

/// Great-circle distance in km between (lon1, lat1) and (lon2, lat2) - as osm/importer.py.
double lonLatKm(double lon1, double lat1, double lon2, double lat2) {
  const r = 6371.0088, rad = math.pi / 180;
  final p1 = lat1 * rad, p2 = lat2 * rad;
  final h = math.pow(math.sin((p2 - p1) / 2), 2) +
      math.cos(p1) * math.cos(p2) * math.pow(math.sin((lon2 - lon1) * rad / 2), 2);
  return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
}
