/// Risk engine (brief sections 4.1-4.7) - a line-by-line port of core/safetrip/engine.py so the
/// phone computes exactly what `safetrip assess` computes, with no server. Parity is checked by
/// test/core_engine_test.dart against cases recorded from the Python engine.
///
/// Thresholds are compared on raw doubles BEFORE rounding; "strictly greater/less" treats
/// values within 1e-9 of the threshold as equal, so exact-threshold cases never trigger.
library;

import 'dataset.dart';
import 'fmt.dart';
import 'graph.dart';
import 'mitigations.dart';
import 'sun.dart';
import 'texts.dart';

const List<String> factorCodes = [
  'fuel_gap', 'no_coverage_long', 'sor_wet', 'after_sunset', 'heat_water', 'single_vehicle_offroad',
  'vehicle_mismatch', 'long_drive', 'wind_dust', 'cliff_camp', 'permit_required', 'sacred_site_rules',
];

const double fuelShare = 0.80;
const double noCoverageKm = 100.0;
const double noCoverageMin = 120.0;
const double sorRainMm = 5.0;
const double heatC = 38.0;
const double waterLPerPersonDay = 5.0;
const double longDriveMin = 480.0;
const double gustMs = 15.0;
const double cliffM = 30.0;
const String longDriveSegmentId = 'day';

const Set<String> _redAlone = {'fuel_gap', 'sor_wet', 'vehicle_mismatch'};
const Set<String> _redPair = {'no_coverage_long', 'single_vehicle_offroad'};
const Set<String> _fourWd = {'4WD', 'AWD', '4X4'};
const Set<String> _nightPointTypes = {'settlement', 'overnight'};
const double _eps = 1e-9;

bool gt(double x, double t) => x > t + _eps;
bool lt(double x, double t) => x < t - _eps;
bool is4wd(Object? drive) => _fourWd.contains('${drive ?? ''}'.trim().toUpperCase().replaceAll(' ', ''));

class Leg {
  Leg(this.day, this.dayIndex, this.segId, this.edge, this.depart, this.arrive);
  final int day;
  final int dayIndex;
  final String segId;
  final Edge edge;
  final DateTime depart;
  final DateTime arrive;
}

class Assessment {
  Assessment(this.result, this.calc, this.factors, this.mitigations, this.pathEdges);

  /// Exactly the brief's assess.jsonl record.
  final Map<String, dynamic> result;

  /// Calculation records for citations (calc:<trip_id>#route|fuel|water|sun|factor:...).
  final List<Map<String, dynamic>> calc;

  /// Internal factor records (with context) and chosen mitigations with their texts - for the UI.
  final List<Map<String, dynamic>> factors;
  final List<Map<String, dynamic>> mitigations;

  /// All route edges in travel order (for drawing).
  final List<Edge> pathEdges;
}

bool _blank(Object? v) => v == null || (v is String && v.isEmpty);

Map? _asMap(Object? v) => v is Map ? v : null;

List _asList(Object? v) => v is List ? v : const [];

double? _weather(Map trip, Map day, String segId, String edgeId, String key) {
  final sw = _asMap(day['segment_weather']) ?? const {};
  for (final src in [sw[edgeId], sw[segId], day['weather'], trip['weather']]) {
    if (src is Map && src.isNotEmpty && src[key] != null) return toDouble(src[key]);
  }
  return null;
}

(List<(DateTime, DateTime)>?, String?) _windowsFor(Dataset ds, Map trip, Map day, String node, DateTime arrive) {
  final given = [
    for (final w in [..._asList(day['night_windows']), ..._asList(trip['night_windows'])])
      if (w is Map && w['node'] == node) w
  ];
  if (given.isNotEmpty) {
    return ([for (final w in given) (parseDt('${w['sunset_at']}'), parseDt('${w['next_sunrise_at']}'))], 'input');
  }
  final c = ds.nodeCoords(node);
  if (c == null) return (null, null);
  return (nightWindowsAround(arrive, c[0], c[1]), 'astronomical');
}

Map<String, dynamic>? _placeFor(Dataset ds, String ident) {
  final p = ds.places[ident];
  if (p != null) return p;
  final hits = ds.placeByNode(ident);
  return hits.isEmpty ? null : hits.first;
}

String _resolve(Dataset ds, String ident) {
  final p = ds.places[ident];
  return (p != null && p['node'] is String) ? p['node'] as String : ident;
}

List<String> _dedupe(Iterable<String> xs) => {...xs}.toList();

Map<String, dynamic> _insufficient(String tid, List<String> missing) {
  final m = _dedupe(missing);
  return {
    'trip_id': tid,
    'risk': 'insufficient_data',
    'missing': m,
    'segments': <Object>[],
    'factors': <Object>[],
    'mitigations': <Object>[],
    ...insufficientTexts(m),
  };
}

Assessment assess(Map<String, dynamic> trip, Dataset ds) {
  final tid = '${trip['trip_id'] ?? '?'}';
  final missing = <String>[];

  Object? need(Object? value, String name) {
    if (_blank(value)) missing.add(name);
    return value;
  }

  need(trip['trip_id'], 'trip_id');
  var days = trip['days'];
  if (days is! List || days.isEmpty) {
    missing.add('days');
    days = <Object>[];
  }
  final veh = _asMap(trip['vehicle']) ?? const {};
  final drive = need(veh['drive'], 'vehicle.drive');
  final fullRangeV = need(veh['full_range_km'], 'vehicle.full_range_km');
  final fracV = need(veh['fuel_fraction'], 'vehicle.fuel_fraction');
  final vehiclesV = need(trip['vehicles'], 'vehicles');
  final peopleV = need(trip['people'], 'people');
  final waterV = need(trip['water_l'], 'water_l');
  if (peopleV is num && peopleV <= 0) missing.add('people (must be >= 1)');

  // ---- routes per day
  final plan = <_DayPlan>[];
  final graphNodes = ds.graph.nodes;
  final dayList = days as List;
  for (var i = 0; i < dayList.length; i++) {
    final d = _asMap(dayList[i]) ?? const {};
    final dn = d['day'] != null ? toInt(d['day']) : i + 1;
    DateTime? start;
    if (_blank(d['start_at'])) {
      missing.add('days[$i].start_at');
    } else {
      try {
        start = parseDt('${d['start_at']}');
      } on FormatException {
        missing.add('days[$i].start_at (invalid time)');
      }
    }
    final nodes = [for (final n in _asList(d['nodes'])) '$n'];
    if (nodes.isEmpty) missing.add('days[$i].nodes');
    final segs = <_Seg>[];
    for (final n in nodes) {
      final label = 'node $n (not in graph)';
      if (!graphNodes.contains(n) && !missing.contains(label)) missing.add(label);
    }
    for (var k = 0; k + 1 < nodes.length; k++) {
      final u = nodes[k], v = nodes[k + 1];
      List<Edge>? path = (graphNodes.contains(u) && graphNodes.contains(v)) ? ds.graph.shortestPath(u, v) : <Edge>[];
      if (path == null) {
        missing.add('route $u->$v (no path in graph)');
        path = <Edge>[];
      }
      segs.add(_Seg('$u-$v', u, v, path));
    }
    plan.add(_DayPlan(i, dn, d, start, nodes, segs));
  }

  if (missing.isNotEmpty) return Assessment(_insufficient(tid, missing), [], [], [], []);

  // ---- timeline
  final legs = <Leg>[];
  final dayDrive = <int, double>{};
  final arrivals = <(int, int, String, DateTime)>[];
  final segRows = <Map<String, dynamic>>[];
  final calcDays = <Map<String, dynamic>>[];
  for (final p in plan) {
    final stops = <String, double>{
      for (final s in _asList(p.d['stops']))
        if (s is Map) '${s['node']}': toDouble(s['duration_min'] ?? 0)
    };
    final stopped = <String>{};
    final seen = <String>{if (p.nodes.isNotEmpty) p.nodes.first};
    var t = p.start!;
    var driveTotal = 0.0;
    final calcSegs = <Map<String, dynamic>>[];
    for (final s in p.segs) {
      final segStart = t;
      var segKm = 0.0, segMin = 0.0;
      for (final e in s.path) {
        final dep = t;
        t = addMinutes(t, e.driveMin);
        legs.add(Leg(p.dn, p.i, s.id, e, dep, t));
        driveTotal += e.driveMin;
        segKm += e.lengthKm;
        segMin += e.driveMin;
        if (!seen.contains(e.dst)) {
          seen.add(e.dst);
          arrivals.add((p.dn, p.i, e.dst, t));
        }
        if (stops.containsKey(e.dst) && !stopped.contains(e.dst)) {
          stopped.add(e.dst);
          t = addMinutes(t, stops[e.dst]!);
        }
      }
      segRows.add({'id': s.id, 'distance_km': km(segKm), 'drive_min': minutes(segMin)});
      calcSegs.add({
        'id': s.id,
        'edges': [for (final e in s.path) e.id],
        'distance_km': km(segKm),
        'drive_min': minutes(segMin),
        'depart_at': iso(segStart),
        'arrive_at': iso(t),
      });
    }
    dayDrive[p.dn] = driveTotal;
    calcDays.add({'day': p.dn, 'start_at': iso(p.start!), 'drive_min': minutes(driveTotal), 'segments': calcSegs});
  }

  // ---- required weather values (only where a rule needs them)
  final dayByIndex = {for (final p in plan) p.i: p.d};
  for (final leg in legs) {
    final d = dayByIndex[leg.dayIndex]!;
    if (_weather(trip, d, leg.segId, leg.edge.id, 'temp_c') == null) missing.add('weather.temp_c (day ${leg.day})');
    if (leg.edge.sor && _weather(trip, d, leg.segId, leg.edge.id, 'rain_72h_mm') == null) {
      missing.add('weather.rain_72h_mm (edge ${leg.edge.id}, day ${leg.day})');
    }
    if (leg.edge.openTerrain && _weather(trip, d, leg.segId, leg.edge.id, 'gust_m_s') == null) {
      missing.add('weather.gust_m_s (edge ${leg.edge.id}, day ${leg.day})');
    }
  }
  if (missing.isNotEmpty) return Assessment(_insufficient(tid, missing), [], [], [], []);

  final found = <String, Map<String, dynamic>>{};
  var order = 0;
  void add(String code, String seg, int day, Map<String, dynamic> evidence, [Map<String, dynamic>? ctx]) {
    final key = '$code\u0000$seg\u0000$day';
    if (!found.containsKey(key)) {
      order += 1;
      found[key] = {'code': code, 'segment': seg, 'day': day, 'evidence': evidence, '_ctx': ctx ?? {}, '_order': order};
    }
  }

  final nDays = plan.length;
  final fullRange = toDouble(fullRangeV), frac = toDouble(fracV);
  final single = toInt(vehiclesV) == 1;

  // ---- per-edge rules
  final zones = _asList(trip['permit_zones']);
  for (final leg in legs) {
    final e = leg.edge, d = dayByIndex[leg.dayIndex]!;
    if (e.sor) {
      final rain = _weather(trip, d, leg.segId, e.id, 'rain_72h_mm')!;
      if (gt(rain, sorRainMm)) add('sor_wet', e.id, leg.day, {'rain_72h_mm': numOut(rain)});
    }
    if (single && e.isOffroad && e.noCoverage) add('single_vehicle_offroad', e.id, leg.day, {'vehicles': 1});
    if (e.requires4wd && !is4wd(drive)) add('vehicle_mismatch', e.id, leg.day, {'drive': '$drive'});
    if (e.openTerrain) {
      final gust = _weather(trip, d, leg.segId, e.id, 'gust_m_s')!;
      if (gt(gust, gustMs)) add('wind_dust', e.id, leg.day, {'gust_m_s': numOut(gust)});
    }
    final hitZones = <String>[];
    if (e.restricted) hitZones.add(e.zone ?? e.id);
    for (final z in zones) {
      if (z is! Map) continue;
      final zEdges = _asList(z['edges']), zNodes = _asList(z['nodes']);
      if (zEdges.contains(e.id) || zNodes.contains(e.src) || zNodes.contains(e.dst)) hitZones.add('${z['id']}');
    }
    for (final zid in hitZones) {
      add('permit_required', zid, leg.day, {'zone': zid}, {'zone': zid});
    }
  }

  // ---- fuel intervals (brief 4.3)
  final fuelNodes = <String>{};
  for (final ident in _asList(trip['fuel_available'])) {
    final p = ds.places['$ident'];
    fuelNodes.add((p != null && p['node'] is String) ? p['node'] as String : '$ident');
  }
  final calcFuel = <Map<String, dynamic>>[];
  if (legs.isNotEmpty) {
    var rng = fullRange * frac, len = 0.0, startNode = legs.first.edge.src, first = true;
    for (var idx = 0; idx < legs.length; idx++) {
      final leg = legs[idx];
      len += leg.edge.lengthKm;
      final at = leg.edge.dst, last = idx == legs.length - 1;
      if (fuelNodes.contains(at) || last) {
        final iid = '$startNode-$at';
        calcFuel.add({
          'interval': iid,
          'day': leg.day,
          'distance_km': km(len),
          'available_range_km': km(rng),
          'threshold_km': km(fuelShare * rng),
        });
        if (gt(len, fuelShare * rng)) {
          final short = len - fuelShare * fullRange;
          add('fuel_gap', iid, leg.day, {'distance_km': km(len), 'available_range_km': km(rng)}, {
            'starts_at_trip_start': first,
            'ends_at_finish': last,
            'fixable_by_full_tank': !gt(len, fuelShare * fullRange),
            'shortfall_km': short > 0 ? (ceilInt(short) < 1 ? 1 : ceilInt(short)) : 0,
          });
        }
        rng = fullRange;
        len = 0.0;
        startNode = at;
        first = false;
      }
    }
  }

  // ---- no-coverage runs (brief 4.3)
  final run = <Leg>[];
  void closeRun() {
    if (run.isEmpty) return;
    var rkm = 0.0, rmin = 0.0;
    for (final x in run) {
      rkm += x.edge.lengthKm;
      rmin += x.edge.driveMin;
    }
    if (gt(rkm, noCoverageKm) || gt(rmin, noCoverageMin)) {
      add('no_coverage_long', '${run.first.edge.src}-${run.last.edge.dst}', run.last.day,
          {'distance_km': km(rkm), 'drive_min': minutes(rmin)});
    }
    run.clear();
  }

  for (final leg in legs) {
    if (leg.edge.noCoverage && (run.isEmpty || run.last.edge.dst == leg.edge.src)) {
      run.add(leg);
    } else {
      closeRun();
      if (leg.edge.noCoverage) run.add(leg);
    }
  }
  closeRun();

  // ---- arrivals after sunset (brief 4.2): planned points, windowed points, settlement/overnight
  final nightNodes = <String>{
    for (final e in (_asMap(trip['point_types']) ?? const {}).entries)
      if (_nightPointTypes.contains(e.value)) '${e.key}'
  };
  final calcSun = <Map<String, dynamic>>[];
  for (final (dn, di, node, arr) in arrivals) {
    final d = dayByIndex[di]!;
    final windowed = [..._asList(d['night_windows']), ..._asList(trip['night_windows'])]
        .any((w) => w is Map && w['node'] == node);
    final planned = {for (final x in _asList(d['nodes'])) _resolve(ds, '$x')}.contains(node);
    if (!nightNodes.contains(node) && !windowed && !planned) continue;
    final (wins, method) = _windowsFor(ds, trip, d, node, arr);
    if (wins == null && planned && !nightNodes.contains(node) && !windowed) continue;
    if (wins == null) {
      missing.add('days[$di].night_windows for $node (or coordinates of $node)');
      continue;
    }
    (DateTime, DateTime)? hit;
    for (final w in wins) {
      if (w.$1.isBefore(arr) && arr.isBefore(w.$2)) {
        hit = w;
        break;
      }
    }
    calcSun.add({
      'node': node,
      'day': dn,
      'arrival_at': iso(arr),
      'method': method,
      'windows': [for (final w in wins) [iso(w.$1), iso(w.$2)]],
      'after_sunset': hit != null,
    });
    if (hit != null) {
      final lateMin = ceilInt(arr.difference(hit.$1).inMicroseconds / 60000000.0);
      add('after_sunset', node, dn, {
        'arrival_at': iso(arr),
        'sunset_at': iso(hit.$1),
        'next_sunrise_at': iso(hit.$2),
      }, {
        'late_min': lateMin < 1 ? 1 : lateMin,
        'method': method,
      });
    }
  }

  // ---- heat & water (per required-node segment)
  final people = toInt(peopleV), water = toDouble(waterV);
  final wpp = water / (people * nDays);
  final segTemp = <(String, int), double>{};
  for (final leg in legs) {
    final t = _weather(trip, dayByIndex[leg.dayIndex]!, leg.segId, leg.edge.id, 'temp_c')!;
    final k = (leg.segId, leg.day);
    final prev = segTemp[k];
    segTemp[k] = prev == null ? t : (prev > t ? prev : t);
  }
  segTemp.forEach((k, t) {
    if (gt(t, heatC) && lt(wpp, waterLPerPersonDay)) {
      final needL = ceilInt(waterLPerPersonDay * people * nDays - water);
      add('heat_water', k.$1, k.$2, {'temp_c': numOut(t), 'water_l_per_person_day': numOut(wpp)},
          {'need_l': needL < 1 ? 1 : needL});
    }
  });

  // ---- long drive
  dayDrive.forEach((dn, total) {
    if (gt(total, longDriveMin)) add('long_drive', longDriveSegmentId, dn, {'drive_min': minutes(total)});
  });

  // ---- camps near cliffs
  final camps = _asList(trip['camps']);
  for (var ci = 0; ci < camps.length; ci++) {
    final camp = _asMap(camps[ci]) ?? const {};
    Object? dist = camp['cliff_distance_m'];
    if (dist == null) {
      List<double>? c;
      final cc = camp['coordinates'];
      if (cc is List && cc.length >= 2) {
        c = [toDouble(cc[0]), toDouble(cc[1])];
      } else if (camp['node'] != null) {
        c = ds.nodeCoords('${camp['node']}');
      }
      dist = c == null ? null : ds.cliffs.distanceM(c[0], c[1]);
    }
    if (dist == null) {
      missing.add('camps[$ci].cliff_distance_m (or coordinates + geo/cliffs.geojson)');
      continue;
    }
    final dm = toDouble(dist);
    if (lt(dm, cliffM)) {
      add('cliff_camp', '${camp['id']}', toInt(camp['day']), {'cliff_distance_m': numOut(dm)}, {'camp': '${camp['id']}'});
    }
  }

  // ---- sacred sites
  final sacred = <String, String>{}; // node -> localisation id
  for (final ident in _asList(trip['sacred_points'])) {
    final p = _placeFor(ds, '$ident');
    final node = (p != null && p['node'] is String) ? p['node'] as String : '$ident';
    sacred[node] = p != null ? '${p['id']}' : '$ident';
  }
  for (final p in ds.places.values) {
    if (p['type'] == 'sacred' && p['node'] is String) sacred.putIfAbsent(p['node'] as String, () => '${p['id']}');
  }
  if (sacred.isNotEmpty) {
    final visited = <(int, String)>[
      for (final p in plan)
        if (p.nodes.isNotEmpty) (p.dn, p.nodes.first),
      for (final leg in legs) (leg.day, leg.edge.dst),
    ];
    for (final (dn, node) in visited) {
      final pid = sacred[node];
      if (pid == null) continue;
      final p = ds.places[pid];
      final fields = _asMap(p?['fields']) ?? const {};
      final rulesRaw = _asMap(fields['rules']) ?? const {};
      final rules = <String, dynamic>{
        for (final e in rulesRaw.entries)
          if (langs.contains(e.key)) '${e.key}': e.value
      };
      final names = <String, dynamic>{};
      if (p != null) {
        final nm = _asMap(p['names']) ?? const {};
        for (final lang in langs) {
          final l = nm[lang];
          names[lang] = (l is List && l.isNotEmpty) ? '${l.first}' : pid;
        }
      }
      final ev = <String, dynamic>{'place': pid};
      if (rules.isNotEmpty) ev['rules_ref'] = 'kb:place:$pid#rules';
      add('sacred_site_rules', pid, dn, ev, {'place': pid, 'rules': rules, 'names': names});
    }
  }

  if (missing.isNotEmpty) return Assessment(_insufficient(tid, missing), [], [], [], []);

  // ---- level, mitigations, summaries
  final factors = found.values.toList()
    ..sort((a, b) {
      final c = (a['day'] as int).compareTo(b['day'] as int);
      return c != 0 ? c : (a['_order'] as int).compareTo(b['_order'] as int);
    });
  final codes = {for (final f in factors) f['code'] as String};
  final String risk;
  if (codes.intersection(_redAlone).isNotEmpty || codes.containsAll(_redPair)) {
    risk = 'red';
  } else if (codes.difference({'sacred_site_rules'}).isNotEmpty) {
    risk = 'yellow';
  } else {
    risk = 'green';
  }

  final chosen = selectMitigations(factors, ds.mitigations);
  final summaries = <String, String>{};
  for (final lang in langs) {
    final parts = _dedupe([for (final f in factors) factorSentence(f, lang)]);
    parts.addAll(_dedupe([for (final m in chosen) (m['text'] as Map)[lang] as String]));
    summaries['summary_$lang'] = parts.isNotEmpty ? parts.join(' ') : greenText[lang]!;
  }

  final result = <String, dynamic>{
    'trip_id': tid,
    'risk': risk,
    'segments': segRows,
    'factors': [
      for (final f in factors) {'code': f['code'], 'segment': f['segment'], 'day': f['day'], 'evidence': f['evidence']}
    ],
    'mitigations': [
      for (final m in chosen) {'code': m['code'], if ((m['param'] as String).isNotEmpty) 'param': m['param']}
    ],
    ...summaries,
  };
  final calc = <Map<String, dynamic>>[
    {'ref': 'calc:$tid#route', 'days': calcDays},
    {
      'ref': 'calc:$tid#fuel',
      'full_range_km': km(fullRange),
      'fuel_fraction': frac,
      'fuel_available': (fuelNodes.toList()..sort()),
      'intervals': calcFuel,
    },
    {
      'ref': 'calc:$tid#water',
      'water_l': numOut(water),
      'people': people,
      'days': nDays,
      'l_per_person_day': numOut(wpp),
    },
    {'ref': 'calc:$tid#sun', 'checks': calcSun},
    for (final f in factors)
      {'ref': 'calc:$tid#factor:${f['code']}:${f['segment']}:${f['day']}', ...Map<String, dynamic>.from(f['evidence'] as Map)},
  ];
  return Assessment(result, calc, factors, chosen, [for (final l in legs) l.edge]);
}

class _Seg {
  _Seg(this.id, this.u, this.v, this.path);
  final String id;
  final String u;
  final String v;
  final List<Edge> path;
}

class _DayPlan {
  _DayPlan(this.i, this.dn, this.d, this.start, this.nodes, this.segs);
  final int i;
  final int dn;
  final Map d;
  final DateTime? start;
  final List<String> nodes;
  final List<_Seg> segs;
}
