import 'dart:convert';

import 'package:http/http.dart' as http;

/// Optional weather forecast for the trip check, from Open-Meteo (https://open-meteo.com):
/// free, no API key, data CC BY 4.0 ("Weather data by Open-Meteo.com"); the free API is for
/// non-commercial use. Only used when the phone is online - offline the values are typed in.
class TripWeather {
  TripWeather({required this.tempC, required this.gustMs, required this.rain72hMm, required this.forDay});
  final double tempC; // highest temperature on the trip day
  final double gustMs; // strongest gust on the trip day
  final double rain72hMm; // precipitation in the 72 h before departure
  final DateTime forDay;
}

class ForecastError implements Exception {
  ForecastError(this.code);

  /// too_far | network | bad_response
  final String code;
  @override
  String toString() => code;
}

class Forecast {
  static const attribution = 'Weather data by Open-Meteo.com (CC BY 4.0)';

  /// [startUtc]: departure. Looks at the 24 h from departure and the 72 h before it.
  static Future<TripWeather> fetch(double lat, double lon, DateTime startUtc, {http.Client? client}) async {
    final now = DateTime.now().toUtc();
    if (startUtc.isAfter(now.add(const Duration(days: 15)))) throw ForecastError('too_far');
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': lat.toStringAsFixed(4),
      'longitude': lon.toStringAsFixed(4),
      'hourly': 'temperature_2m,wind_gusts_10m,precipitation',
      'wind_speed_unit': 'ms',
      'timezone': 'GMT',
      'past_days': '3',
      'forecast_days': '16',
    });
    http.Response r;
    try {
      r = await (client ?? http.Client()).get(uri).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw ForecastError('network');
    }
    if (r.statusCode != 200) throw ForecastError('bad_response');
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      final h = j['hourly'] as Map;
      final times = [for (final t in h['time'] as List) DateTime.parse('${t}Z')];
      final temp = h['temperature_2m'] as List, gust = h['wind_gusts_10m'] as List, rain = h['precipitation'] as List;
      final dayEnd = startUtc.add(const Duration(hours: 24)), rainFrom = startUtc.subtract(const Duration(hours: 72));
      double? tMax, gMax;
      var rainSum = 0.0;
      for (var i = 0; i < times.length; i++) {
        final t = times[i];
        if (!t.isBefore(startUtc) && t.isBefore(dayEnd)) {
          final tv = (temp[i] as num?)?.toDouble(), gv = (gust[i] as num?)?.toDouble();
          if (tv != null && (tMax == null || tv > tMax)) tMax = tv;
          if (gv != null && (gMax == null || gv > gMax)) gMax = gv;
        }
        if (!t.isBefore(rainFrom) && t.isBefore(startUtc)) rainSum += (rain[i] as num?)?.toDouble() ?? 0;
      }
      if (tMax == null || gMax == null) throw ForecastError('too_far');
      return TripWeather(
        tempC: (tMax * 10).round() / 10,
        gustMs: (gMax * 10).round() / 10,
        rain72hMm: (rainSum * 10).round() / 10,
        forDay: startUtc,
      );
    } on ForecastError {
      rethrow;
    } catch (_) {
      throw ForecastError('bad_response');
    }
  }
}
