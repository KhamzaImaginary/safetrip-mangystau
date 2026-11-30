import 'package:latlong2/latlong.dart';

/// One maneuver of a route (from the engine's POST /route, or converted from OSRM).
class NavStep {
  NavStep({
    required this.type,
    required this.modifier,
    required this.location,
    required this.distanceKm,
    required this.road,
    required this.surface,
    required this.instruction,
  });

  final String type; // depart | turn | continue | surface | arrive
  final String? modifier; // left | right | slight left | sharp right | uturn | ...
  final LatLng location;
  final double distanceKm; // stretch that FOLLOWS this maneuver
  final String road;
  final String surface;
  final Map<String, String> instruction; // ru / kk / en

  String text(String lang) => instruction[lang] ?? instruction['en'] ?? type;

  factory NavStep.fromJson(Map j) {
    final loc = j['location'] as List;
    return NavStep(
      type: '${j['type']}',
      modifier: j['modifier'] as String?,
      location: LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble()),
      distanceKm: (j['distance_km'] as num?)?.toDouble() ?? 0,
      road: '${j['road'] ?? ''}',
      surface: '${j['surface'] ?? ''}',
      instruction: {for (final e in ((j['instruction'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
    );
  }
}

class RoutePlan {
  RoutePlan({
    required this.points,
    required this.steps,
    required this.distanceKm,
    required this.driveMin,
    required this.legs,
    required this.snappedNodes,
    required this.surfacesKm,
    required this.source,
  });

  final List<LatLng> points;
  final List<NavStep> steps;
  final double distanceKm;
  final double driveMin;
  final List<Map<String, dynamic>> legs;
  final List<String?> snappedNodes; // graph node per requested point (offline router only)
  final Map<String, double> surfacesKm;
  final String source; // 'offline' | 'osrm'

  factory RoutePlan.fromEngine(Map<String, dynamic> j) => RoutePlan(
        points: [
          for (final c in (j['coords'] as List? ?? const []))
            LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())
        ],
        steps: [for (final s in (j['steps'] as List? ?? const [])) NavStep.fromJson(s as Map)],
        distanceKm: (j['distance_km'] as num?)?.toDouble() ?? 0,
        driveMin: (j['drive_min'] as num?)?.toDouble() ?? 0,
        legs: [for (final l in (j['legs'] as List? ?? const [])) Map<String, dynamic>.from(l as Map)],
        snappedNodes: [for (final s in (j['snapped'] as List? ?? const [])) (s as Map)['node'] as String?],
        surfacesKm: {
          for (final e in ((j['surfaces_km'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toDouble()
        },
        source: 'offline',
      );
}

String formatKm(double km, String lang) {
  if (km < 1) {
    final m = (km * 1000 / 10).round() * 10;
    return lang == 'en' ? '$m m' : '$m м';
  }
  final v = km < 10 ? km.toStringAsFixed(1) : km.round().toString();
  return lang == 'en' ? '$v km' : '${v.replaceAll('.', ',')} км';
}

String formatMin(double min, String lang) {
  final h = min ~/ 60, m = (min % 60).round();
  if (lang == 'en') return h > 0 ? '$h h $m min' : '$m min';
  if (lang == 'kk') return h > 0 ? '$h сағ $m мин' : '$m мин';
  return h > 0 ? '$h ч $m мин' : '$m мин';
}
