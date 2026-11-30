import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

/// One GPS fix. Satellite positioning (high accuracy) works without any network.
class GpsFix {
  GpsFix(this.lat, this.lon, this.accuracyM, this.timeUtc);
  final double lat;
  final double lon;
  final double accuracyM;
  final DateTime timeUtc;

  Duration age(DateTime nowUtc) => nowUtc.difference(timeUtc);
}

/// Thin wrapper over geolocator: permission + a position stream while trip mode is on.
class LocationService {
  StreamSubscription<Position>? _sub;

  bool get running => _sub != null;

  static String _msg(String lang, String key) => const {
        'off': {
          'ru': 'Геолокация (GPS) выключена на телефоне',
          'kk': 'Телефонда геолокация (GPS) өшірулі',
          'en': 'Location (GPS) is turned off on this device',
        },
        'denied': {
          'ru': 'Нет доступа к геолокации (разрешите в настройках телефона)',
          'kk': 'Геолокацияға рұқсат жоқ (телефон баптауларында рұқсат беріңіз)',
          'en': 'Location permission denied (enable it in the phone settings)',
        },
        'error': {'ru': 'Ошибка GPS', 'kk': 'GPS қатесі', 'en': 'GPS error'},
      }[key]![lang] ??
      key;

  /// Returns an error message (in [lang]), or null when the stream started.
  Future<String?> start(void Function(GpsFix fix) onFix, {String lang = 'en'}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return _msg(lang, 'off');
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return _msg(lang, 'denied');
      }
      await _sub?.cancel();
      _sub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 20),
      ).listen(
        (p) => onFix(GpsFix(p.latitude, p.longitude, p.accuracy, p.timestamp.toUtc())),
        onError: (_) {},
      );
      return null;
    } catch (e) {
      return '${_msg(lang, 'error')}: $e';
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}

/// Great-circle distance in km.
double haversineKm(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// Nearest graph node to a fix: (node id, distance km), or null when no node has coordinates.
(String, double)? nearestNode(List<Map<String, dynamic>> nodes, double lat, double lon) {
  (String, double)? best;
  for (final n in nodes) {
    final nlat = (n['lat'] as num?)?.toDouble(), nlon = (n['lon'] as num?)?.toDouble();
    if (nlat == null || nlon == null) continue;
    final d = haversineKm(lat, lon, nlat, nlon);
    if (best == null || d < best.$2) best = (n['id'] as String, d);
  }
  return best;
}
