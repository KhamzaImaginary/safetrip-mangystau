/// Guide AI offline: answers to SUGGESTED questions only, computed on the phone.
///
/// Offline the traveller picks a question chip; free typing needs a server (the LLM side).
/// Every answer is built from the knowledge base and the engine's numbers with the same
/// wording as the Python assistant (core/safetrip/assistant/templates.py), carries citations
/// (kb:place:<id>#<field> or calc:<trip>#<part>), and abstains - naming what is missing -
/// when the data is not there. Nothing is generated.
library;

import 'dataset.dart';
import 'fmt.dart';
import 'risk_engine.dart';
import 'sun.dart';
import 'texts.dart';

/// What Guide AI knows about the current situation.
class GuideContext {
  GuideContext({
    required this.tripId,
    this.trip,
    this.assessment,
    this.fromNode,
    this.targetNode,
    required this.departAt,
    this.routeNodes = const [],
  });

  final String tripId;
  final Map<String, dynamic>? trip;
  final Assessment? assessment;

  /// Where the traveller is now (snapped position) or the trip start.
  final String? fromNode;

  /// The trip's destination (last planned point).
  final String? targetNode;

  /// Now (on the road) or the planned start time (while planning).
  final DateTime departAt;

  /// Graph nodes the route passes through (for place questions).
  final List<String> routeNodes;
}

class GuideChip {
  GuideChip(this.id, this.label, {this.arg});
  final String id;
  final String? arg;
  final Map<String, String> label;
}

class GuideAnswer {
  GuideAnswer(this.text, this.citations, {this.abstained = false, this.missing = const [], this.calc = const []});
  final String text;
  final List<String> citations;
  final bool abstained;
  final List<String> missing;
  final List<Map<String, dynamic>> calc;
}

const Map<String, Map<String, String>> _t = {
  'sunset_yes': {
    'ru': 'Да. Расчётное прибытие в {arr}, закат в {sunset}. Запас времени — {margin}.',
    'kk': 'Иә, сағат {arr}-де жетесіз. Күн {sunset}-де батады.',
    'en': 'Yes. Arrival is at {arr}, {margin} before sunset.',
  },
  'sunset_no': {
    'ru': 'Нет. Расчётное прибытие в {arr}, а закат в {sunset}: вы опоздаете на {late}.',
    'kk': 'Жоқ, сағат {arr}-де жетесіз, ал күн {sunset}-де батады: {late} кешігесіз.',
    'en': 'No. Arrival is at {arr}, {late} after sunset ({sunset}).',
  },
  'fuel_yes': {
    'ru': 'Да. До «{target}» {dist} км, запас хода {range} км (с резервом 20% — {safe} км).',
    'kk': 'Иә. «{target}» дейін {dist} км, жүріс қоры {range} км (20% резервпен — {safe} км).',
    'en': 'Yes. {target} is {dist} km away and your range is {range} km ({safe} km keeping a 20% reserve).',
  },
  'fuel_no': {
    'ru': 'Нет. До «{target}» {dist} км, а запас хода {range} км с резервом 20% — только {safe} км.',
    'kk': 'Жоқ. «{target}» дейін {dist} км, ал 20% резервпен жүріс қоры тек {safe} км ({range} км-ден).',
    'en': 'No. {target} is {dist} km away, but keeping a 20% reserve your {range} km range covers only {safe} km.',
  },
  'nearest_fuel': {
    'ru': 'Ближайшая доступная заправка — {name}, {dist} км по дорогам.',
    'kk': 'Ең жақын жанармай бекеті — {name}, жолмен {dist} км.',
    'en': 'The nearest available fuel station is {name}, {dist} km by road.',
  },
  'nearest_water': {
    'ru': 'Ближайший источник воды в базе — {name}, {dist} км по дорогам.',
    'kk': 'Базадағы ең жақын су көзі — {name}, жолмен {dist} км.',
    'en': 'The nearest water source in the database is {name}, {dist} km by road.',
  },
  'nearest_overnight': {
    'ru': 'Ближайшее место для ночёвки в базе — {name}, {dist} км по дорогам.',
    'kk': 'Базадағы ең жақын түнейтін орын — {name}, жолмен {dist} км.',
    'en': 'The nearest overnight place in the database is {name}, {dist} km by road.',
  },
  'water_need': {
    'ru': 'Нужно не меньше {need} л воды: 5 л × {people} чел. × {days} дн. Сейчас у вас {have} л.',
    'kk': 'Кемінде {need} л су керек: 5 л × {people} адам × {days} күн. Қазір сізде {have} л.',
    'en': 'You need at least {need} L of water: 5 L × {people} people × {days} days. You have {have} L.',
  },
  'water_short': {
    'ru': 'Не хватает {short} л.',
    'kk': '{short} л жетіспейді.',
    'en': 'That is {short} L short.',
  },
  'drive': {
    'ru': 'Маршрут — {dist} км, за рулём около {dur}.',
    'kk': 'Маршрут — {dist} км, рульде шамамен {dur}.',
    'en': 'The route is {dist} km, about {dur} of driving.',
  },
  'coverage_gap': {
    'ru': 'На маршруте {dist} км без мобильной связи (по данным базы).',
    'kk': 'Маршрутта ұялы байланыссыз {dist} км бар (база деректері бойынша).',
    'en': 'The route has {dist} km without mobile signal (according to the database).',
  },
  'coverage_ok': {
    'ru': 'В базе нет участков этого маршрута без связи. Данные о покрытии могут быть неполными — держите SOS наготове.',
    'kk': 'Базада бұл маршруттың байланыссыз учаскелері жоқ. Қамту деректері толық болмауы мүмкін — SOS дайын тұрсын.',
    'en': 'The database has no stretches of this route without signal. Coverage data may be incomplete — keep SOS ready.',
  },
  'risk_level': {
    'ru': 'Уровень риска: {level}.',
    'kk': 'Қауіп деңгейі: {level}.',
    'en': 'Risk level: {level}.',
  },
  'prepare_none': {
    'ru': 'Особых мер не требуется. Возьмите воду, аптечку, заряженный телефон и сообщите маршрут близким.',
    'kk': 'Арнайы шара қажет емес. Су, дәрі қобдишасын, зарядталған телефон алыңыз және маршрутты жақындарыңызға айтыңыз.',
    'en': 'No special measures needed. Take water, a first-aid kit and a charged phone, and tell someone your route.',
  },
  'field_rules': {'ru': 'Правила посещения ({name}): {text}', 'kk': '{name} — бару ережелері: {text}', 'en': 'Visiting rules for {name}: {text}'},
  'field_hours': {'ru': 'Часы работы ({name}): {text}', 'kk': '{name} — жұмыс уақыты: {text}', 'en': 'Opening hours for {name}: {text}'},
  'field_phone': {'ru': 'Официальные контакты ({name}): {text}', 'kk': '{name} — ресми байланыс: {text}', 'en': 'Official contacts for {name}: {text}'},
  'field_description': {'ru': '{name}: {text}', 'kk': '{name}: {text}', 'en': '{name}: {text}'},
  'no_info': {
    'ru': 'В локальной базе нет сведений, чтобы ответить на этот вопрос.',
    'kk': 'Жергілікті базада бұл сұраққа жауап беретін мәлімет жоқ.',
    'en': 'The local database has no information to answer this.',
  },
  'missing': {'ru': 'Не хватает: {items}.', 'kk': 'Жетіспейді: {items}.', 'en': 'Missing: {items}.'},
};

const Map<String, List<String>> _levels = {
  'green': ['зелёный — существенных рисков нет', 'жасыл — елеулі қауіп жоқ', 'green — no significant risks'],
  'yellow': ['жёлтый — нужна осторожность', 'сары — сақ болу керек', 'yellow — take care'],
  'red': ['красный — опасно без изменений плана', 'қызыл — жоспарды өзгертпесе қауіпті', 'red — dangerous unless the plan changes'],
};

const Map<String, List<String>> _missingLabels = {
  'trip_details': [
    'детали поездки (маршрут, машина, группа) для проверки рисков',
    'тәуекелді тексеру үшін сапар мәліметтері (маршрут, көлік, топ)',
    'trip details (route, vehicle, group) for a risk check'
  ],
  'context.node': ['текущее местоположение', 'қазіргі орналасқан жер', 'current location'],
  'context.target': ['пункт назначения', 'баратын жер', 'destination'],
  'vehicle_fuel': ['запас хода и уровень топлива машины', 'көліктің жүріс қоры мен жанармай деңгейі', "the vehicle's range and fuel level"],
  'fuel_stations': ['доступные заправки, привязанные к графу дорог', 'жол графына байланған қолжетімді жанармай бекеттері', 'available fuel stations linked to the road graph'],
  'water_sources': ['источники воды, привязанные к дорогам', 'жолдарға байланған су көздері', 'water sources linked to the roads'],
  'overnight_places': ['места ночёвки, привязанные к дорогам', 'жолдарға байланған түнейтін орындар', 'overnight places linked to the roads'],
  'group': ['число людей и запас воды', 'адам саны мен су қоры', 'number of people and water supply'],
};

int _li(String lang) => lang == 'ru' ? 0 : (lang == 'kk' ? 1 : 2);

String _fill(String key, String lang, Map<String, Object> kw) {
  var s = _t[key]![lang]!;
  kw.forEach((k, v) => s = s.replaceAll('{$k}', v is num ? numText(v, lang) : '$v'));
  return s;
}

String durationText(int minutes, String lang) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (lang == 'ru') {
    if (m == 0) {
      if (h == 1) return 'один час';
      return ([2, 3, 4].contains(h % 10) && ![12, 13, 14].contains(h % 100)) ? '$h часа' : '$h часов';
    }
    return h == 0 ? '$m мин' : '$h ч $m мин';
  }
  if (lang == 'kk') {
    if (m == 0) return h == 1 ? 'бір сағат' : '$h сағат';
    return h == 0 ? '$m минут' : '$h сағат $m минут';
  }
  if (m == 0) return h == 1 ? 'one hour' : '$h hours';
  return h == 0 ? '$m min' : '$h h $m min';
}

String _when(DateTime dt, DateTime ref) {
  final s = hhmm(dt);
  final a = aktauDate(dt), b = aktauDate(ref);
  if (a == b) return s;
  return '$s (${a.$3.toString().padLeft(2, '0')}.${a.$2.toString().padLeft(2, '0')})';
}

class GuideAI {
  GuideAI(this.ds);
  final Dataset ds;

  static const Map<String, String> name = {'en': 'Guide AI', 'ru': 'Гид ИИ', 'kk': 'Гид ЖИ'};

  String placeName(String nodeOrPid, String lang) {
    final p = ds.places[nodeOrPid] ?? (ds.placeByNode(nodeOrPid).isEmpty ? null : ds.placeByNode(nodeOrPid).first);
    if (p == null) return nodeOrPid;
    final l = (p['names'] as Map?)?[lang];
    return (l is List && l.isNotEmpty) ? '${l.first}' : nodeOrPid;
  }

  GuideAnswer _abstain(String lang, List<String> missing, [String? lead]) {
    final head = lead ?? _t['no_info']![lang]!;
    if (missing.isEmpty) return GuideAnswer(head, const [], abstained: true);
    final items = missing.map((m) => _missingLabels[m]?[_li(lang)] ?? m).join('; ');
    return GuideAnswer('$head ${_t['missing']![lang]!.replaceAll('{items}', items)}', const [],
        abstained: true, missing: missing);
  }

  /// Places on the route (in travel order, once each) that have a KB record.
  List<Map<String, dynamic>> _routePlaces(GuideContext c) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final n in c.routeNodes) {
      for (final p in ds.placeByNode(n)) {
        if (p['synthetic'] == true && p['type'] == 'waypoint') continue;
        if (seen.add('${p['id']}')) out.add(p);
      }
    }
    return out;
  }

  // ------------------------------------------------------------------ chips
  List<GuideChip> suggestions(GuideContext c) {
    final target = c.targetNode;
    final tn = {for (final l in langs) l: target == null ? '' : placeName(target, l)};
    final chips = <GuideChip>[
      GuideChip('risks', const {'ru': 'Какие риски у поездки?', 'kk': 'Сапардың қандай қауіптері бар?', 'en': 'What are the risks of this trip?'}),
      GuideChip('prepare', const {'ru': 'Что подготовить?', 'kk': 'Не дайындау керек?', 'en': 'What should we prepare?'}),
      if (target != null)
        GuideChip('sunset', {
          'ru': 'Успеем в «${tn['ru']}» до заката?',
          'kk': '«${tn['kk']}» нүктесіне күн батқанша жетеміз бе?',
          'en': 'Will we reach ${tn['en']} before sunset?'
        }),
      if (target != null)
        GuideChip('fuel_enough', {
          'ru': 'Хватит топлива до «${tn['ru']}»?',
          'kk': '«${tn['kk']}» дейін жанармай жете ме?',
          'en': 'Is the fuel enough to reach ${tn['en']}?'
        }),
      GuideChip('drive', const {'ru': 'Сколько ехать?', 'kk': 'Қанша жүру керек?', 'en': 'How long is the drive?'}),
      GuideChip('water_need', const {'ru': 'Сколько нужно воды?', 'kk': 'Қанша су керек?', 'en': 'How much water do we need?'}),
      GuideChip('nearest_fuel', const {'ru': 'Где ближайшая заправка?', 'kk': 'Ең жақын жанармай бекеті қайда?', 'en': 'Where is the nearest fuel?'}),
      GuideChip('nearest_water', const {'ru': 'Где ближайшая вода?', 'kk': 'Ең жақын су қайда?', 'en': 'Where is the nearest water?'}),
      GuideChip('nearest_overnight', const {'ru': 'Где переночевать рядом?', 'kk': 'Жақын жерде қайда түнеуге болады?', 'en': 'Where can we stay overnight nearby?'}),
      GuideChip('coverage', const {'ru': 'Есть ли связь на маршруте?', 'kk': 'Маршрутта байланыс бар ма?', 'en': 'Is there mobile signal on the route?'}),
    ];
    for (final p in _routePlaces(c)) {
      final pid = '${p['id']}';
      final names = {for (final l in langs) l: placeName(pid, l)};
      final fields = (p['fields'] as Map?) ?? const {};
      if (p['type'] == 'sacred') {
        chips.add(GuideChip('rules', {
          'ru': 'Правила посещения: ${names['ru']}',
          'kk': '${names['kk']} — бару ережелері',
          'en': 'Visiting rules: ${names['en']}'
        }, arg: pid));
      }
      if (fields['description'] != null) {
        chips.add(GuideChip('description', {
          'ru': 'Что такое «${names['ru']}»?',
          'kk': '«${names['kk']}» деген не?',
          'en': 'What is ${names['en']}?'
        }, arg: pid));
      }
      if (fields['hours'] != null) {
        chips.add(GuideChip('hours', {
          'ru': 'Часы работы: ${names['ru']}',
          'kk': '${names['kk']} — жұмыс уақыты',
          'en': 'Opening hours: ${names['en']}'
        }, arg: pid));
      }
      if (fields['phone'] != null) {
        chips.add(GuideChip('phone', {
          'ru': 'Контакты: ${names['ru']}',
          'kk': '${names['kk']} — байланыс',
          'en': 'Contacts: ${names['en']}'
        }, arg: pid));
      }
    }
    return chips;
  }

  // ------------------------------------------------------------------ answers
  GuideAnswer answer(GuideChip chip, GuideContext c, String lang) {
    switch (chip.id) {
      case 'risks':
        return _risks(c, lang);
      case 'prepare':
        return _prepare(c, lang);
      case 'sunset':
        return _sunset(c, lang);
      case 'fuel_enough':
        return _fuelEnough(c, lang);
      case 'drive':
        return _drive(c, lang);
      case 'water_need':
        return _waterNeed(c, lang);
      case 'nearest_fuel':
        return _nearest(c, lang, const {'fuel', 'fuel_station'}, 'nearest_fuel', 'fuel_stations', useTripFuel: true);
      case 'nearest_water':
        return _nearest(c, lang, const {'water'}, 'nearest_water', 'water_sources');
      case 'nearest_overnight':
        return _nearest(c, lang, const {'overnight'}, 'nearest_overnight', 'overnight_places');
      case 'coverage':
        return _coverage(c, lang);
      case 'rules':
      case 'description':
      case 'hours':
      case 'phone':
        return _field(chip.arg ?? '', chip.id, lang);
    }
    return _abstain(lang, const []);
  }

  GuideAnswer _risks(GuideContext c, String lang) {
    final a = c.assessment;
    if (a == null) return _abstain(lang, const ['trip_details']);
    final r = a.result;
    final risk = '${r['risk']}';
    if (risk == 'insufficient_data') {
      return GuideAnswer('${r['summary_$lang']}', ['calc:${c.tripId}#route'], abstained: true,
          missing: [for (final m in r['missing'] as List) '$m']);
    }
    final level = _fill('risk_level', lang, {'level': _levels[risk]![_li(lang)]});
    final sentences = {for (final f in a.factors) factorSentence(f, lang)}.join(' ');
    final body = sentences.isEmpty ? greenText[lang]! : sentences;
    return GuideAnswer('$level $body', [
      for (final f in a.factors) 'calc:${c.tripId}#factor:${f['code']}:${f['segment']}:${f['day']}',
      if (a.factors.isEmpty) 'calc:${c.tripId}#route',
    ]);
  }

  GuideAnswer _prepare(GuideContext c, String lang) {
    final a = c.assessment;
    if (a == null) return _abstain(lang, const ['trip_details']);
    if ('${a.result['risk']}' == 'insufficient_data') return _risks(c, lang);
    if (a.mitigations.isEmpty) return GuideAnswer(_t['prepare_none']![lang]!, ['calc:${c.tripId}#route']);
    final lines = {for (final m in a.mitigations) '• ${(m['text'] as Map)[lang]}'}.join('\n');
    return GuideAnswer(lines, [
      for (final f in a.factors) 'calc:${c.tripId}#factor:${f['code']}:${f['segment']}:${f['day']}',
    ]);
  }

  GuideAnswer _sunset(GuideContext c, String lang) {
    final missing = [if (c.fromNode == null) 'context.node', if (c.targetNode == null) 'context.target'];
    if (missing.isNotEmpty) return _abstain(lang, missing);
    final from = c.fromNode!, to = c.targetNode!;
    final path = ds.graph.nodes.contains(from) && ds.graph.nodes.contains(to) ? ds.graph.shortestPath(from, to) : null;
    if (path == null) return _abstain(lang, ['route $from→$to']);
    var drive = 0.0, dist = 0.0;
    for (final e in path) {
      drive += e.driveMin;
      dist += e.lengthKm;
    }
    final now = c.departAt;
    final arr = addMinutes(now, drive);
    final ref = 'calc:${c.tripId}#route';
    final record = <String, dynamic>{
      'ref': ref, 'from': from, 'to': to, 'edges': [for (final e in path) e.id],
      'distance_km': km(dist), 'drive_min': minutes(drive), 'depart_at': iso(now), 'arrive_at': iso(arr),
    };
    // night window: given by the trip, else astronomical
    final wins = <(DateTime, DateTime)>[];
    final trip = c.trip;
    if (trip != null) {
      for (final d in (trip['days'] as List? ?? const [])) {
        for (final w in ((d as Map)['night_windows'] as List? ?? const [])) {
          if ((w as Map)['node'] == to) wins.add((parseDt('${w['sunset_at']}'), parseDt('${w['next_sunrise_at']}')));
        }
      }
      for (final w in (trip['night_windows'] as List? ?? const [])) {
        if ((w as Map)['node'] == to) wins.add((parseDt('${w['sunset_at']}'), parseDt('${w['next_sunrise_at']}')));
      }
    }
    if (wins.isEmpty) {
      final xy = ds.nodeCoords(to);
      if (xy == null) return _abstain(lang, const ['context.target']);
      wins.addAll(nightWindowsAround(arr, xy[0], xy[1]));
    }
    final upcoming = wins.where((w) => w.$2.isAfter(arr)).toList()..sort((a, b) => a.$2.compareTo(b.$2));
    if (upcoming.isEmpty) return _abstain(lang, const ['context.target']);
    final (sunset, sunrise) = upcoming.first;
    record['sunset_at'] = iso(sunset);
    record['next_sunrise_at'] = iso(sunrise);
    String text;
    if (!arr.isAfter(sunset)) {
      final margin = minutes(sunset.difference(arr).inMicroseconds / 60000000.0);
      record['margin_min'] = margin;
      text = _fill('sunset_yes', lang,
          {'arr': _when(arr, now), 'sunset': _when(sunset, now), 'margin': durationText(margin, lang)});
    } else {
      final lateMin = minutes(arr.difference(sunset).inMicroseconds / 60000000.0);
      record['late_min'] = lateMin;
      text = _fill('sunset_no', lang,
          {'arr': _when(arr, now), 'sunset': _when(sunset, now), 'late': durationText(lateMin, lang)});
    }
    return GuideAnswer(text, [ref], calc: [record]);
  }

  GuideAnswer _fuelEnough(GuideContext c, String lang) {
    final missing = [if (c.fromNode == null) 'context.node', if (c.targetNode == null) 'context.target'];
    final veh = (c.trip?['vehicle'] as Map?) ?? const {};
    if (veh['full_range_km'] == null || veh['fuel_fraction'] == null) missing.add('vehicle_fuel');
    if (missing.isNotEmpty) return _abstain(lang, missing);
    final from = c.fromNode!, to = c.targetNode!;
    final path = ds.graph.nodes.contains(from) ? ds.graph.shortestPath(from, to) : null;
    if (path == null) return _abstain(lang, ['route $from→$to']);
    final dist = path.fold(0.0, (s, e) => s + e.lengthKm);
    final rng = toDouble(veh['full_range_km']) * toDouble(veh['fuel_fraction']);
    final safe = fuelShare * rng;
    final ref = 'calc:${c.tripId}#fuel_check';
    final text = _fill(gt(dist, safe) ? 'fuel_no' : 'fuel_yes', lang,
        {'target': placeName(to, lang), 'dist': km(dist), 'range': km(rng), 'safe': km(safe)});
    return GuideAnswer(text, [ref], calc: [
      {'ref': ref, 'from': from, 'to': to, 'distance_km': km(dist), 'available_range_km': km(rng), 'usable_km': km(safe)}
    ]);
  }

  GuideAnswer _drive(GuideContext c, String lang) {
    final a = c.assessment;
    if (a == null || a.pathEdges.isEmpty) return _abstain(lang, const ['trip_details']);
    var dist = 0.0, mins = 0.0;
    for (final e in a.pathEdges) {
      dist += e.lengthKm;
      mins += e.driveMin;
    }
    return GuideAnswer(_fill('drive', lang, {'dist': km(dist), 'dur': durationText(minutes(mins), lang)}),
        ['calc:${c.tripId}#route']);
  }

  GuideAnswer _waterNeed(GuideContext c, String lang) {
    final t = c.trip;
    if (t == null || t['people'] == null || t['water_l'] == null) return _abstain(lang, const ['group']);
    final people = toInt(t['people']);
    if (people < 1) return _abstain(lang, const ['group']);
    final days = ((t['days'] as List?)?.length ?? 1).clamp(1, 365);
    final have = toDouble(t['water_l']);
    final need = waterLPerPersonDay * people * days;
    var text = _fill('water_need', lang, {'need': numOut(need), 'people': people, 'days': days, 'have': numOut(have)});
    if (lt(have, need)) text += ' ${_fill('water_short', lang, {'short': numOut(need - have)})}';
    return GuideAnswer(text, ['calc:${c.tripId}#water']);
  }

  GuideAnswer _nearest(GuideContext c, String lang, Set<String> types, String tpl, String missingKey,
      {bool useTripFuel = false}) {
    final from = c.fromNode;
    if (from == null) return _abstain(lang, const ['context.node']);
    final cands = <String, String?>{}; // node -> place id
    final fuel = c.trip?['fuel_available'];
    if (useTripFuel && fuel is List && fuel.isNotEmpty) {
      for (final ident in fuel) {
        final p = ds.places['$ident'];
        cands[(p != null && p['node'] is String) ? p['node'] as String : '$ident'] = p == null ? null : '${p['id']}';
      }
    } else {
      for (final p in ds.places.values) {
        if (types.contains(p['type']) && p['node'] is String) cands[p['node'] as String] = '${p['id']}';
      }
    }
    if (cands.isEmpty || !ds.graph.nodes.contains(from)) return _abstain(lang, [missingKey]);
    final dist = ds.graph.distancesFrom(from);
    (double, String, String)? best;
    cands.forEach((n, pid) {
      final d = dist[n];
      if (d == null) return;
      final id = pid ?? n;
      final r = (halfUp(d, 9).toDouble(), id, n);
      if (best == null || r.$1 < best!.$1 || (r.$1 == best!.$1 && r.$2.compareTo(best!.$2) < 0)) best = r;
    });
    if (best == null) return _abstain(lang, [missingKey]);
    final (_, ident, node) = best!;
    final d = dist[node]!;
    final ref = 'calc:${c.tripId}#$tpl';
    return GuideAnswer(_fill(tpl, lang, {'name': placeName(ident, lang), 'dist': km(d)}),
        [if (ds.places.containsKey(ident)) 'kb:place:$ident#names', ref],
        calc: [
          {'ref': ref, 'from': from, 'station': ident, 'station_node': node, 'distance_km': km(d)}
        ]);
  }

  GuideAnswer _coverage(GuideContext c, String lang) {
    final a = c.assessment;
    if (a == null || a.pathEdges.isEmpty) return _abstain(lang, const ['trip_details']);
    final gap = a.pathEdges.where((e) => e.noCoverage).fold(0.0, (s, e) => s + e.lengthKm);
    if (gap > 0) return GuideAnswer(_fill('coverage_gap', lang, {'dist': km(gap)}), ['calc:${c.tripId}#route']);
    return GuideAnswer(_t['coverage_ok']![lang]!, ['calc:${c.tripId}#route']);
  }

  GuideAnswer _field(String pid, String field, String lang) {
    final p = ds.places[pid];
    if (p == null) return _abstain(lang, const []);
    final name = placeName(pid, lang);
    final v = ((p['fields'] as Map?) ?? const {})[field];
    final text = v is Map ? v[lang] : null;
    if (text == null || '$text'.isEmpty) {
      final fname = const {
        'rules': ['правила посещения', 'бару ережелері', 'visiting rules'],
        'hours': ['часы работы', 'жұмыс уақыты', 'opening hours'],
        'phone': ['официальные контакты', 'ресми байланыс', 'official contacts'],
        'description': ['описание', 'сипаттама', 'description'],
      }[field]![_li(lang)];
      final label = ['$fname для «$name»', '«$name» үшін $fname', '$fname for $name'][_li(lang)];
      return _abstain(lang, [label]);
    }
    return GuideAnswer(_fill('field_$field', lang, {'name': name, 'text': '$text'}), ['kb:place:$pid#$field']);
  }
}
