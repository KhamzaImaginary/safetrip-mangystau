/// Boundary between the UI and the SafeTrip core.
///
/// The skeleton ships one implementation, [HttpEngine], which talks to the
/// Python core running as `safetrip serve` (same code the jury runs as a CLI).
/// [OnDeviceEngine] is a stub for the team's later choice of how to run the
/// core inside the app (embedded Python, a Dart port, FFI, ...).
abstract class SafeTripEngine {
  Future<bool> health();

  /// Trip JSON (trips_*.jsonl line) -> {"result": assess output, "calc": [...], "route": [[lon, lat], ...]}.
  Future<Map<String, dynamic>> assess(Map<String, dynamic> trip);

  /// Question record (qa_*.jsonl line) -> verbose answer
  /// {qid, answer, citations, abstained, lang, intent, missing}.
  Future<Map<String, dynamic>> ask(Map<String, dynamic> question);

  /// Opens a citation (kb:place:<id>#<field> or calc:<id>#<part>).
  Future<Map<String, dynamic>?> ref(String citation);

  /// Graph nodes with coordinates and names. On a big imported graph only nodes that
  /// carry a KB place (settlements, fuel, water, sights) are listed.
  Future<List<Map<String, dynamic>>> nodes();

  /// Nearest graph node to a GPS position: {id, distance_km, lon, lat}, or null.
  Future<Map<String, dynamic>?> nearest(double lat, double lon);

  /// Roads to draw (GeoJSON FeatureCollection).
  Future<Map<String, dynamic>> roadsGeoJson();

  /// Offline route + turn-by-turn steps. points: [{lat, lon} | {node} | {place}].
  Future<Map<String, dynamic>> route(List<Map<String, dynamic>> points, {String drive = '4WD'});

  /// Load a downloaded content pack (sacred-site etiquette) into the engine's KB.
  Future<Map<String, dynamic>> loadPack(Map<String, dynamic> pack);

  /// Offline package manifest: files, sizes, SHA-256, data vintage, disclaimer.
  Future<Map<String, dynamic>> packageManifest();
}

class EngineUnavailable implements Exception {
  EngineUnavailable(this.message);
  final String message;
  @override
  String toString() => 'Engine unavailable: $message';
}
