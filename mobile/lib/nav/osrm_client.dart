import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'route_plan.dart';

/// Optional ONLINE routing through any OSRM-compatible server (OSRM is open source, BSD-2-Clause):
/// your own OSRM instance, or a public one whose usage policy allows your use (identify the app
/// with a User-Agent, keep volumes low, credit OSRM and OpenStreetMap).
/// The app falls back to its offline router whenever this fails.
class OsrmClient {
  OsrmClient(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  Future<RoutePlan> route(List<LatLng> points) async {
    final coords = points.map((p) => '${p.longitude},${p.latitude}').join(';');
    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/route/v1/driving/$coords'
        '?overview=full&geometries=geojson&steps=true');
    final r = await _client.get(uri, headers: {'User-Agent': 'SafeTripMangystau/1.0'}).timeout(const Duration(seconds: 15));
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    if (r.statusCode != 200 || j['code'] != 'Ok' || (j['routes'] as List).isEmpty) {
      throw StateError('OSRM: ${j['message'] ?? j['code'] ?? r.statusCode}');
    }
    final route = (j['routes'] as List).first as Map;
    final steps = <NavStep>[];
    final legs = <Map<String, dynamic>>[];
    for (final leg in route['legs'] as List) {
      legs.add({'distance_km': ((leg as Map)['distance'] as num) / 1000, 'drive_min': (leg['duration'] as num) / 60});
      for (final s in leg['steps'] as List) {
        final m = (s as Map)['maneuver'] as Map;
        final type = '${m['type']}';
        final mod = m['modifier'] as String?;
        final kind = type == 'depart' ? 'depart' : type == 'arrive' ? 'arrive' : (mod == null || mod == 'straight' ? 'continue' : 'turn');
        if (kind == 'continue' && steps.isNotEmpty) continue;
        final loc = m['location'] as List;
        steps.add(NavStep(
          type: kind,
          modifier: kind == 'turn' ? mod : null,
          location: LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble()),
          distanceKm: (s['distance'] as num) / 1000,
          road: '${s['name'] ?? ''}',
          surface: '',
          instruction: _texts(kind, mod, '${s['name'] ?? ''}'),
        ));
      }
    }
    return RoutePlan(
      points: [
        for (final c in ((route['geometry'] as Map)['coordinates'] as List))
          LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())
      ],
      steps: steps,
      distanceKm: (route['distance'] as num) / 1000,
      driveMin: (route['duration'] as num) / 60,
      legs: legs,
      snappedNodes: List.filled(points.length, null),
      surfacesKm: const {},
      source: 'osrm',
    );
  }

  static Map<String, String> _texts(String kind, String? mod, String road) {
    const dir = {
      'left': ['налево', 'солға', 'left'], 'right': ['направо', 'оңға', 'right'],
      'slight left': ['плавно налево', 'сәл солға', 'slight left'], 'slight right': ['плавно направо', 'сәл оңға', 'slight right'],
      'sharp left': ['резко налево', 'күрт солға', 'sharp left'], 'sharp right': ['резко направо', 'күрт оңға', 'sharp right'],
      'uturn': ['развернитесь', 'кері бұрылыңыз', 'make a U-turn'],
    };
    final on = road.isEmpty ? '' : ' «$road»';
    switch (kind) {
      case 'depart':
        return {'ru': 'Начните движение$on', 'kk': 'Жолға шығыңыз$on', 'en': 'Head off${road.isEmpty ? '' : ' on $road'}'};
      case 'arrive':
        return {'ru': 'Вы прибыли', 'kk': 'Сіз келдіңіз', 'en': 'You have arrived'};
      case 'turn':
        final d = dir[mod] ?? dir['right']!;
        return {'ru': 'Поверните ${d[0]}$on', 'kk': '${d[1]} бұрылыңыз$on', 'en': 'Turn ${d[2]}${road.isEmpty ? '' : ' onto $road'}'};
      default:
        return {'ru': 'Продолжайте$on', 'kk': 'Жалғастырыңыз$on', 'en': 'Continue${road.isEmpty ? '' : ' on $road'}'};
    }
  }
}
