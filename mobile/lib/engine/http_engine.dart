import 'dart:convert';

import 'package:http/http.dart' as http;

import 'engine.dart';

/// Calls the local engine (`safetrip serve`). No internet involved:
/// - desktop / iOS simulator: http://127.0.0.1:8765
/// - Android emulator:        http://10.0.2.2:8765
class HttpEngine implements SafeTripEngine {
  HttpEngine(this.baseUrl);

  String baseUrl;
  static const _timeout = Duration(seconds: 20);

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  dynamic _decode(http.Response r) {
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 400 && r.statusCode != 404) {
      throw EngineUnavailable('HTTP ${r.statusCode}: $body');
    }
    return body;
  }

  Future<dynamic> _get(String path) async {
    try {
      return _decode(await http.get(_u(path)).timeout(_timeout));
    } on EngineUnavailable {
      rethrow;
    } catch (e) {
      throw EngineUnavailable('$e');
    }
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    try {
      final r = await http
          .post(_u(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(_timeout);
      return _decode(r);
    } on EngineUnavailable {
      rethrow;
    } catch (e) {
      throw EngineUnavailable('$e');
    }
  }

  @override
  Future<bool> health() async {
    try {
      final r = await _get('/health');
      return r is Map && r['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> assess(Map<String, dynamic> trip) async =>
      Map<String, dynamic>.from(await _post('/assess', trip));

  @override
  Future<Map<String, dynamic>> ask(Map<String, dynamic> question) async =>
      Map<String, dynamic>.from(await _post('/ask', question));

  @override
  Future<Map<String, dynamic>?> ref(String citation) async {
    final r = await _get('/ref?id=${Uri.encodeQueryComponent(citation)}');
    if (r is Map && r['error'] == null) return Map<String, dynamic>.from(r);
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> nodes() async =>
      [for (final n in (await _get('/graph/nodes')) as List) Map<String, dynamic>.from(n as Map)];

  @override
  Future<Map<String, dynamic>> packageManifest() async =>
      Map<String, dynamic>.from(await _get('/package'));

  @override
  Future<Map<String, dynamic>?> nearest(double lat, double lon) async {
    final r = await _get('/graph/nearest?lat=$lat&lon=$lon');
    if (r is Map && r['id'] != null) return Map<String, dynamic>.from(r);
    return null;
  }

  @override
  Future<Map<String, dynamic>> roadsGeoJson() async => Map<String, dynamic>.from(await _get('/graph/geojson'));

  @override
  Future<Map<String, dynamic>> route(List<Map<String, dynamic>> points, {String drive = '4WD'}) async {
    http.Response r;
    try {
      r = await http
          .post(_u('/route'), headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'points': points, 'drive': drive}))
          .timeout(_timeout);
    } catch (e) {
      throw EngineUnavailable('$e');
    }
    final body = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode == 400 && body is Map) throw RouteError('${body['error']}');
    if (r.statusCode >= 400) throw EngineUnavailable('HTTP ${r.statusCode}: $body');
    return Map<String, dynamic>.from(body as Map);
  }

  @override
  Future<Map<String, dynamic>> loadPack(Map<String, dynamic> pack) async =>
      Map<String, dynamic>.from(await _post('/content/pack', pack));

  /// /health details (assistant availability, data size).
  Future<Map<String, dynamic>?> healthInfo() async {
    try {
      final r = await http.get(_u('/health')).timeout(const Duration(seconds: 3));
      return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
    } catch (_) {
      return null;
    }
  }
}

/// The router could not connect the points (e.g. no road near a point).
class RouteError implements Exception {
  RouteError(this.message);
  final String message;
  @override
  String toString() => message;
}
