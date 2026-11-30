/// Values captured by the trip setup wizard; `toJson()` produces exactly one
/// line of trips_*.jsonl (schemas/trip.schema.json).
class TripForm {
  String tripId = 'T-001';
  List<String> nodes = ['A', 'C'];
  String startAt = '2026-11-28T14:00:00+05:00';
  String drive = '4WD';
  double fullRangeKm = 200;
  double fuelFraction = 0.5;
  int vehicles = 1;
  int people = 2;
  double waterL = 12;
  double tempC = 18;
  double gustMs = 3;
  double rain72hMm = 0;
  List<String> fuelAvailable = [];

  /// Kept from the preset (the wizard does not edit night windows yet).
  List<Map<String, dynamic>> nightWindows = [
    {'node': 'C', 'sunset_at': '2026-11-28T17:00:00+05:00', 'next_sunrise_at': '2026-11-29T08:00:00+05:00'},
  ];

  /// The brief's control example T-001 (section 5.1).
  static TripForm t001() => TripForm();

  Map<String, dynamic> toJson() => {
        'trip_id': tripId,
        'days': [
          {
            'day': 1,
            'nodes': nodes,
            'start_at': startAt,
            'stops': <Map<String, dynamic>>[],
            'night_windows': nightWindows,
          }
        ],
        'vehicle': {'drive': drive, 'full_range_km': fullRangeKm, 'fuel_fraction': fuelFraction},
        'vehicles': vehicles,
        'people': people,
        'water_l': waterL,
        'weather': {'temp_c': tempC, 'gust_m_s': gustMs, 'rain_72h_mm': rain72hMm},
        if (fuelAvailable.isNotEmpty) 'fuel_available': fuelAvailable,
      };
}
