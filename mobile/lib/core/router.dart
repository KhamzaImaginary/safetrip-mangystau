/// Offline routing and turn-by-turn instructions - port of core/safetrip/nav.py.
///
/// Our own A* over the OpenStreetMap road graph (data ODbL, (c) OpenStreetMap contributors).
/// Navigation uses the FASTEST path by the brief's surface speeds; 4WD-only edges (for a 2WD
/// vehicle) and restricted edges cost 10x, so they are avoided when possible but not forbidden.
/// The RISK ENGINE keeps the brief's shortest-by-length rule (graph.dart).
library;

import 'dart:math' as math;

import 'dataset.dart';
import 'graph.dart';

const double maxSpeedKmh = 60.0;
const double penalty = 10.0;
const double snapMaxKm = 25.0;

class NavError implements Exception {
  NavError(this.message);
  final String message;
  @override
  String toString() => message;
}

double _r(double x, int places) {
  final f = math.pow(10, places).toDouble();
  return (x * f).round() / f;
}

double _km(List<double> a, List<double> b) => lonLatKm(a[0], a[1], b[0], b[1]);

// ------------------------------------------------------------------ snapping
final Expando<Map<(int, int), List<(String, double, double)>>> _grids = Expando();

Map<(int, int), List<(String, double, double)>> _grid(Graph g) {
  var grid = _grids[g];
  if (grid == null) {
    grid = {};
    g.nodeCoords.forEach((n, c) {
      grid!.putIfAbsent(((c[0] / 0.05).floor(), (c[1] / 0.05).floor()), () => []).add((n, c[0], c[1]));
    });
    _grids[g] = grid;
  }
  return grid;
}

/// Nearest graph node to a position: (node id, distance km).
(String, double) snap(Dataset ds, double lat, double lon) {
  final g = _grid(ds.graph);
  final gx = (lon / 0.05).floor(), gy = (lat / 0.05).floor();
  (String, double)? best;
  for (var r = 0; r < 12; r++) {
    for (var i = gx - r; i <= gx + r; i++) {
      for (var j = gy - r; j <= gy + r; j++) {
        if (math.max((i - gx).abs(), (j - gy).abs()) != r) continue;
        for (final (n, x, y) in g[(i, j)] ?? const <(String, double, double)>[]) {
          final d = lonLatKm(lon, lat, x, y);
          if (best == null || d < best.$2) best = (n, d);
        }
      }
    }
    if (best != null && best.$2 < r * 0.05 * 80) break;
  }
  if (best == null || best.$2 > snapMaxKm) {
    throw NavError('no road within ${snapMaxKm.toStringAsFixed(0)} km of ${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}');
  }
  return best;
}

(String, double) resolvePoint(Dataset ds, Map p) {
  final node = p['node'];
  if (node is String && node.isNotEmpty) {
    if (!ds.graph.nodes.contains(node)) throw NavError('unknown node $node');
    return (node, 0.0);
  }
  final place = p['place'];
  if (place is String && place.isNotEmpty) {
    final rec = ds.places[place];
    if (rec == null) throw NavError('unknown place $place');
    final rn = rec['node'];
    if (rn is String && ds.graph.nodes.contains(rn)) return (rn, 0.0);
    final c = rec['coordinates'];
    if (c is! List || c.length < 2) throw NavError('place $place has no position');
    return snap(ds, (c[1] as num).toDouble(), (c[0] as num).toDouble());
  }
  if (p['lat'] != null && p['lon'] != null) {
    return snap(ds, (p['lat'] as num).toDouble(), (p['lon'] as num).toDouble());
  }
  throw NavError('a point needs node, place, or lat+lon');
}

// ------------------------------------------------------------------ search
/// A* on drive minutes; heuristic = straight-line distance at the top speed.
List<Edge>? fastestPath(Dataset ds, String src, String dst, {String drive = '4WD'}) {
  if (src == dst) return [];
  final coords = ds.graph.nodeCoords;
  final goal = coords[dst];
  double h(String n) {
    final c = coords[n];
    return (c != null && goal != null) ? 60.0 * _km(c, goal) / maxSpeedKmh : 0.0;
  }

  final best = <String, double>{src: 0.0};
  final prev = <String, Edge>{};
  final heap = MinHeap<(double, double, String)>((a, b) {
    var c = a.$1.compareTo(b.$1);
    if (c != 0) return c;
    c = a.$2.compareTo(b.$2);
    return c != 0 ? c : a.$3.compareTo(b.$3);
  })
    ..push((h(src), 0.0, src));
  final twoWd = drive.toUpperCase() != '4WD';
  while (heap.isNotEmpty) {
    final (_, g, u) = heap.pop();
    if (u == dst) break;
    if (g > (best[u] ?? double.infinity) + 1e-9) continue;
    for (final e in ds.graph.out[u] ?? const <Edge>[]) {
      var cost = e.driveMin;
      if ((e.requires4wd && twoWd) || e.restricted) cost *= penalty;
      final ng = g + cost;
      if (ng < (best[e.dst] ?? double.infinity) - 1e-9) {
        best[e.dst] = ng;
        prev[e.dst] = e;
        heap.push((ng + h(e.dst), ng, e.dst));
      }
    }
  }
  if (!prev.containsKey(dst)) return null;
  final path = <Edge>[];
  var n = dst;
  while (n != src) {
    final e = prev[n]!;
    path.add(e);
    n = e.src;
  }
  return path.reversed.toList();
}

// ------------------------------------------------------------------ instructions
List<List<double>> edgePoints(Dataset ds, Edge e) {
  if (e.pointCount >= 2) return e.points();
  return [
    for (final c in [ds.nodeCoords(e.src), ds.nodeCoords(e.dst)])
      if (c != null) c
  ];
}

double _bearing(List<double> a, List<double> b) {
  final dx = (b[0] - a[0]) * math.cos((a[1] + b[1]) / 2 * math.pi / 180);
  final dy = b[1] - a[1];
  final deg = math.atan2(dx, dy) * 180 / math.pi;
  return ((deg % 360) + 360) % 360;
}

double _pyMod(double a, double m) => ((a % m) + m) % m;

/// Signed turn angle (right positive) -> modifier, null when (nearly) straight.
String? turnModifier(double angle) {
  final a = angle.abs();
  if (a < 25) return null;
  final side = angle > 0 ? 'right' : 'left';
  if (a < 50) return 'slight $side';
  if (a < 135) return side;
  if (a < 170) return 'sharp $side';
  return 'uturn';
}

const Map<String, List<String>> _dir = {
  'left': ['налево', 'солға', 'left'],
  'right': ['направо', 'оңға', 'right'],
  'slight left': ['плавно налево', 'сәл солға', 'slight left'],
  'slight right': ['плавно направо', 'сәл оңға', 'slight right'],
  'sharp left': ['резко налево', 'күрт солға', 'sharp left'],
  'sharp right': ['резко направо', 'күрт оңға', 'sharp right'],
  'uturn': ['развернитесь', 'кері бұрылыңыз', 'make a U-turn'],
};
const Map<String, List<String>> _surf = {
  'asphalt': ['асфальт', 'асфальт', 'asphalt'],
  'grader': ['грейдер', 'грейдер', 'gravel road'],
  'dirt': ['грунтовку', 'топырақ жол', 'dirt road'],
  'offroad': ['бездорожье', 'жолсыз жер', 'off-road track'],
};

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();

String _road(String name, int lang) {
  if (name.isNotEmpty) return lang < 2 ? '«$name»' : name;
  return const ['дороге', 'жолмен', 'the road'][lang];
}

Map<String, String> instruction(String kind, String? modifier, String road, String surface) {
  final out = <String, String>{};
  const codes = ['ru', 'kk', 'en'];
  for (var i = 0; i < 3; i++) {
    final r = _road(road, i);
    String t;
    if (kind == 'depart') {
      t = ['Начните движение по $r', '$r бойынша жолға шығыңыз', 'Head off on $r'][i];
    } else if (kind == 'arrive') {
      t = const ['Вы прибыли', 'Сіз келдіңіз', 'You have arrived'][i];
    } else if (kind == 'surface') {
      final s = (_surf[surface] ?? _surf['dirt']!)[i];
      t = ['Дорога переходит в $s', 'Жол $s болып ауысады', 'The road turns into $s'][i];
    } else if (kind == 'continue') {
      t = ['Продолжайте по $r', '$r бойынша жалғастырыңыз', 'Continue on $r'][i];
    } else if (modifier == 'uturn') {
      t = i < 2 ? _cap(_dir['uturn']![i]) : 'Make a U-turn';
    } else {
      final d = _dir[modifier]![i];
      t = [
        'Поверните $d${road.isNotEmpty ? ' на $r' : ''}',
        '${_cap(d)} бұрылыңыз${road.isNotEmpty ? ', $r' : ''}',
        'Turn $d${road.isNotEmpty ? ' onto $r' : ''}',
      ][i];
    }
    out[codes[i]] = t;
  }
  return out;
}

List<Map<String, dynamic>> buildSteps(Dataset ds, List<Edge> path) {
  if (path.isEmpty) return [];
  final steps = <Map<String, dynamic>>[];
  void newStep(String kind, String? modifier, Edge e, List<double> at) {
    steps.add({
      'type': kind,
      'modifier': modifier,
      'location': [_r(at[0], 6), _r(at[1], 6)],
      'distance_km': 0.0,
      'road': e.name,
      'surface': e.surface,
      'instruction': instruction(kind, modifier, e.name, e.surface),
    });
  }

  newStep('depart', null, path.first, edgePoints(ds, path.first).first);
  for (var k = 0; k < path.length; k++) {
    final e = path[k];
    if (k > 0) {
      final prevE = path[k - 1];
      final a = edgePoints(ds, prevE), b = edgePoints(ds, e);
      final angle = (a.length > 1 && b.length > 1)
          ? _pyMod(_bearing(b[0], b[1]) - _bearing(a[a.length - 2], a.last) + 540, 360) - 180
          : 0.0;
      final mod = turnModifier(angle);
      final junction = (ds.graph.out[e.src]?.length ?? 0) > 2;
      if (mod != null && (junction || angle.abs() >= 50)) {
        newStep('turn', mod, e, b.first);
      } else if (e.name.isNotEmpty &&
          e.name.toLowerCase() != prevE.name.toLowerCase() &&
          '${steps.last['road']}'.toLowerCase() != e.name.toLowerCase()) {
        newStep('continue', null, e, b.first);
      } else if (prevE.surface == 'asphalt' &&
          (e.surface == 'dirt' || e.surface == 'offroad') &&
          steps.last['surface'] == 'asphalt') {
        newStep('surface', null, e, b.first);
      }
    }
    steps.last['distance_km'] = (steps.last['distance_km'] as double) + e.lengthKm;
  }
  final last = edgePoints(ds, path.last).last;
  steps.add({
    'type': 'arrive',
    'modifier': null,
    'location': [_r(last[0], 6), _r(last[1], 6)],
    'distance_km': 0.0,
    'road': path.last.name,
    'surface': path.last.surface,
    'instruction': instruction('arrive', null, '', ''),
  });
  for (final s in steps) {
    s['distance_km'] = _r(s['distance_km'] as double, 3);
  }
  return steps;
}

// ------------------------------------------------------------------ public
/// Same shape as Python plan_route(): {ok, distance_km, drive_min, coords, steps, legs, snapped,
/// edges, surfaces_km, attribution}. Throws [NavError].
Map<String, dynamic> planRoute(Dataset ds, List<Map> points, {String drive = '4WD'}) {
  if (points.length < 2) throw NavError('need at least two points');
  final nodes = <String>[];
  final snapped = <Map<String, dynamic>>[];
  for (final p in points) {
    final (n, d) = resolvePoint(ds, p);
    nodes.add(n);
    snapped.add({'node': n, 'distance_km': _r(d, 3)});
  }
  final path = <Edge>[];
  final legs = <Map<String, dynamic>>[];
  for (var i = 0; i + 1 < nodes.length; i++) {
    final a = nodes[i], b = nodes[i + 1];
    final part = fastestPath(ds, a, b, drive: drive);
    if (part == null) throw NavError('no road connection between $a and $b');
    legs.add({
      'from': a,
      'to': b,
      'distance_km': _r(part.fold(0.0, (s, e) => s + e.lengthKm), 3),
      'drive_min': _r(part.fold(0.0, (s, e) => s + e.driveMin), 1),
    });
    path.addAll(part);
  }
  final coords = <List<double>>[];
  for (final e in path) {
    final pts = edgePoints(ds, e);
    for (final p in coords.isEmpty ? pts : pts.skip(1)) {
      coords.add([_r(p[0], 6), _r(p[1], 6)]);
    }
  }
  final surfaces = ({for (final e in path) e.surface}.toList()..sort());
  return {
    'ok': true,
    'distance_km': _r(path.fold(0.0, (s, e) => s + e.lengthKm), 3),
    'drive_min': _r(path.fold(0.0, (s, e) => s + e.driveMin), 1),
    'coords': coords,
    'steps': buildSteps(ds, path),
    'legs': legs,
    'snapped': snapped,
    'edges': [for (final e in path) e.id],
    'surfaces_km': {
      for (final s in surfaces) s: _r(path.where((e) => e.surface == s).fold(0.0, (t, e) => t + e.lengthKm), 3)
    },
    'attribution': 'Route: SafeTrip offline router; map data (c) OpenStreetMap contributors, ODbL',
  };
}
