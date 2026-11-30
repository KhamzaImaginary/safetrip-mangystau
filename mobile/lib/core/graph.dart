/// Directed road graph - a port of core/safetrip/graph.py.
///
/// Shortest path by length on directed edges; among equal-length paths the
/// lexicographically first sequence of edge IDs wins (exact: Dijkstra from the source and
/// to the target, then a greedy walk taking the smallest edge ID that stays on a shortest path).
library;

import 'dart:math' as math;
import 'dart:typed_data';

const Map<String, double> speedKmh = {'asphalt': 60.0, 'grader': 40.0, 'dirt': 30.0, 'offroad': 15.0};
const double _eps = 1e-9;

bool _close(double a, double b) => (a - b).abs() <= math.max(1e-12 * math.max(a.abs(), b.abs()), _eps);

class GraphError implements Exception {
  GraphError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Edge {
  Edge({
    required this.id,
    required this.src,
    required this.dst,
    required this.lengthKm,
    required this.surface,
    this.offroad = false,
    this.requires4wd = false,
    this.noCoverage = false,
    this.sor = false,
    this.openTerrain = false,
    this.restricted = false,
    this.zone,
    this.geom,
    this.reversed = false,
    this.name = '',
    this.highway = '',
  });

  final String id;
  final String src;
  final String dst;
  final double lengthKm;
  final String surface;
  final bool offroad;
  final bool requires4wd;
  final bool noCoverage;
  final bool sor;
  final bool openTerrain;
  final bool restricted;
  final String? zone;

  /// Geometry as flat [lon, lat, lon, lat, ...], possibly shared with the opposite
  /// direction of the same road ([reversed] = read it backwards).
  final Float64List? geom;
  final bool reversed;
  final String name;
  final String highway;

  double get speed => speedKmh[surface]!;
  double get driveMin => 60.0 * lengthKm / speed;
  bool get isOffroad => offroad || surface == 'offroad';

  int get pointCount => (geom?.length ?? 0) ~/ 2;

  /// i-th point (lon, lat) in travel direction.
  List<double> point(int i) {
    final g = geom!;
    final k = reversed ? pointCount - 1 - i : i;
    return [g[2 * k], g[2 * k + 1]];
  }

  List<List<double>> points() => [for (var i = 0; i < pointCount; i++) point(i)];
}

/// Small binary min-heap of (priority, tie-breakers..., value).
class MinHeap<T> {
  MinHeap(this._compare);
  final int Function(T a, T b) _compare;
  final List<T> _items = [];

  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  void push(T v) {
    _items.add(v);
    var i = _items.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_compare(_items[i], _items[p]) >= 0) break;
      final t = _items[i];
      _items[i] = _items[p];
      _items[p] = t;
      i = p;
    }
  }

  T pop() {
    final top = _items.first;
    final last = _items.removeLast();
    if (_items.isNotEmpty) {
      _items[0] = last;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _items.length && _compare(_items[l], _items[m]) < 0) m = l;
        if (r < _items.length && _compare(_items[r], _items[m]) < 0) m = r;
        if (m == i) break;
        final t = _items[i];
        _items[i] = _items[m];
        _items[m] = t;
        i = m;
      }
    }
    return top;
  }
}

class Graph {
  Graph(List<Edge> edges) {
    for (final e in edges) {
      if (this.edges.containsKey(e.id)) throw GraphError('duplicate edge id ${e.id}');
      if (!speedKmh.containsKey(e.surface)) throw GraphError('edge ${e.id}: unknown surface ${e.surface}');
      if (!(e.lengthKm > 0)) throw GraphError('edge ${e.id}: length_km must be > 0');
      this.edges[e.id] = e;
      out.putIfAbsent(e.src, () => []).add(e);
      inc.putIfAbsent(e.dst, () => []).add(e);
      if (e.pointCount > 0) {
        nodeCoords.putIfAbsent(e.src, () => e.point(0));
        nodeCoords.putIfAbsent(e.dst, () => e.point(e.pointCount - 1));
      }
    }
    for (final lst in out.values) {
      lst.sort((a, b) => a.id.compareTo(b.id));
    }
    nodes = {...out.keys, ...inc.keys};
  }

  final Map<String, Edge> edges = {};
  final Map<String, List<Edge>> out = {};
  final Map<String, List<Edge>> inc = {};
  final Map<String, List<double>> nodeCoords = {};
  late final Set<String> nodes;

  Map<String, double> _dijkstra(String start, {bool reverse = false}) {
    final adj = reverse ? inc : out;
    final dist = <String, double>{start: 0.0};
    final heap = MinHeap<(double, String)>((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    heap.push((0.0, start));
    while (heap.isNotEmpty) {
      final (d, u) = heap.pop();
      if (d > (dist[u] ?? double.infinity) + _eps) continue;
      for (final e in adj[u] ?? const <Edge>[]) {
        final v = reverse ? e.src : e.dst;
        final nd = d + e.lengthKm;
        if (nd < (dist[v] ?? double.infinity) - _eps) {
          dist[v] = nd;
          heap.push((nd, v));
        }
      }
    }
    return dist;
  }

  Map<String, double> distancesFrom(String src) => _dijkstra(src);

  /// Edges of the shortest path src->dst; [] if src == dst; null if unreachable.
  List<Edge>? shortestPath(String src, String dst) {
    if (src == dst) return [];
    final from = _dijkstra(src);
    if (!from.containsKey(dst)) return null;
    final to = _dijkstra(dst, reverse: true);
    final total = from[dst]!;
    final path = <Edge>[];
    var u = src;
    var done = 0.0;
    for (var guard = 0; guard <= edges.length; guard++) {
      if (u == dst) return path;
      Edge? step;
      for (final e in out[u] ?? const <Edge>[]) {
        final rest = to[e.dst];
        if (rest != null && _close(done + e.lengthKm + rest, total)) {
          step = e;
          break;
        }
      }
      if (step == null) return null;
      path.add(step);
      done += step.lengthKm;
      u = step.dst;
    }
    return null;
  }
}
