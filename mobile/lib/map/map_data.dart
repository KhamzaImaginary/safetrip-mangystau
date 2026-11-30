import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:latlong2/latlong.dart';

import '../core/dataset.dart';

/// What the offline map draws: road lines and KB places.
/// Source: the downloaded package (geo/roads_display.geojson, kb/places.jsonl) or,
/// when no package is on the phone yet, the engine's /graph/geojson + /graph/nodes.
class RoadLine {
  RoadLine(this.points, this.kind, this.surface);
  final List<LatLng> points;
  final String kind; // major | minor | track
  final String surface; // asphalt | grader | dirt | offroad
}

class MapPlace {
  MapPlace(this.id, this.point, this.type, this.name, this.node);
  final String id;
  final LatLng point;
  final String type;
  final String name;
  final String? node;
}

class MapData {
  MapData(this.roads, this.places, this.source, {this.areas = const {}});

  final List<RoadLine> roads;
  final List<MapPlace> places;
  final String source;

  /// Filled areas: sea, islands, water, town, industrial, salt, green (from the OSM import).
  final Map<String, List<List<LatLng>>> areas;

  static const _kinds = ['major', 'minor', 'track'];

  /// The map built into the app: everything comes from the engine's data file.
  /// [reuse]: a previous map of the same data - its roads and areas are kept (only place
  /// names change with the language).
  factory MapData.fromDataset(Dataset ds, String lang, {MapData? reuse}) {
    List<LatLng> pts(List<double> g) => [for (var i = 0; i + 1 < g.length; i += 2) LatLng(g[i + 1], g[i])];
    final keep = reuse != null && reuse.source == 'app';
    final roads = keep
        ? reuse!.roads
        : [
            for (final p in ds.pieces)
              if (p.geom.length >= 4) RoadLine(pts(p.geom), _kinds[p.kind.clamp(0, 2)], p.surface)
          ];
    final places = <MapPlace>[];
    for (final p in ds.places.values) {
      final c = p['coordinates'];
      List<double>? xy = (c is List && c.length >= 2) ? [(c[0] as num).toDouble(), (c[1] as num).toDouble()] : null;
      if (xy == null && p['node'] is String) xy = ds.nodeCoords(p['node'] as String);
      if (xy == null) continue;
      final names = (p['names'] as Map?) ?? const {};
      final list = (names[lang] ?? names['ru'] ?? names['en']) as List?;
      places.add(MapPlace('${p['id']}', LatLng(xy[1], xy[0]), '${p['type'] ?? 'place'}',
          (list != null && list.isNotEmpty) ? '${list.first}' : '${p['id']}', p['node'] as String?));
    }
    return MapData(roads, places, 'app',
        areas: keep
            ? reuse!.areas
            : {
                for (final e in ds.areas.entries) e.key: [for (final ring in e.value) if (ring.length >= 6) pts(ring)]
              });
  }

  bool get isEmpty => roads.isEmpty && places.isEmpty;

  /// Centre of everything drawn (fallback camera position).
  LatLng? get center {
    final pts = [for (final r in roads) ...r.points, for (final p in places) p.point];
    if (pts.isEmpty) return null;
    double minLat = 90, maxLat = -90, minLon = 180, maxLon = -180;
    for (final q in pts) {
      if (q.latitude < minLat) minLat = q.latitude;
      if (q.latitude > maxLat) maxLat = q.latitude;
      if (q.longitude < minLon) minLon = q.longitude;
      if (q.longitude > maxLon) maxLon = q.longitude;
    }
    return LatLng((minLat + maxLat) / 2, (minLon + maxLon) / 2);
  }

  static List<RoadLine> roadsFromGeoJson(Map<String, dynamic> geo) {
    final out = <RoadLine>[];
    for (final f in (geo['features'] as List? ?? const [])) {
      final g = (f as Map)['geometry'] as Map?;
      if (g == null || g['type'] != 'LineString') continue;
      final props = (f['properties'] as Map?) ?? const {};
      final pts = [
        for (final c in g['coordinates'] as List)
          LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())
      ];
      if (pts.length < 2) continue;
      out.add(RoadLine(pts, (props['kind'] as String?) ?? 'major', (props['surface'] as String?) ?? 'asphalt'));
    }
    return out;
  }

  static List<MapPlace> placesFromJsonl(String text, String lang) {
    final out = <MapPlace>[];
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final m = jsonDecode(line) as Map;
      final c = m['coordinates'] as List?;
      if (c == null || c.length < 2) continue;
      final names = (m['names'] as Map?) ?? const {};
      final list = (names[lang] ?? names['ru'] ?? names['en']) as List?;
      out.add(MapPlace(m['id'] as String, LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
          (m['type'] as String?) ?? 'place', (list != null && list.isNotEmpty) ? '${list.first}' : '${m['id']}',
          m['node'] as String?));
    }
    return out;
  }

  /// Parses the package files in a background isolate (big files would freeze the UI).
  static Future<MapData> fromFiles({String? roadsPath, String? placesPath, required String lang}) async {
    final roadsText = roadsPath != null ? await File(roadsPath).readAsString() : null;
    final placesText = placesPath != null ? await File(placesPath).readAsString() : null;
    return compute(_parse, [roadsText, placesText, lang]);
  }

  static MapData _parse(List<String?> a) {
    final roads = a[0] == null ? <RoadLine>[] : roadsFromGeoJson(Map<String, dynamic>.from(jsonDecode(a[0]!) as Map));
    final places = a[1] == null ? <MapPlace>[] : placesFromJsonl(a[1]!, a[2]!);
    return MapData(roads, places, 'package');
  }

  /// From the engine: road GeoJSON + listed nodes (named nodes become places).
  static MapData fromEngine(Map<String, dynamic> geo, List<Map<String, dynamic>> nodes, String lang) {
    final places = <MapPlace>[];
    for (final n in nodes) {
      final lat = (n['lat'] as num?)?.toDouble(), lon = (n['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final name = ((n['name'] as Map?)?[lang] as String?) ?? n['id'] as String;
      places.add(MapPlace(n['id'] as String, LatLng(lat, lon), (n['type'] as String?) ?? 'node', name, n['id'] as String));
    }
    return MapData(roadsFromGeoJson(geo), places, 'engine');
  }
}
