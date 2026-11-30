/// Trilingual sentences for risk summaries - port of core/safetrip/texts.py.
/// Every number comes from the engine's evidence; nothing is generated.
library;

import 'fmt.dart';

const List<String> langs = ['ru', 'kk', 'en'];

String _n(Object? x, String lang) => numText(x as num, lang);

String _pick(String lang, String ru, String kk, String en) => lang == 'ru' ? ru : (lang == 'kk' ? kk : en);

String factorSentence(Map<String, dynamic> f, String lang) {
  final code = f['code'] as String;
  final ev = Map<String, dynamic>.from(f['evidence'] as Map);
  final ctx = Map<String, dynamic>.from((f['_ctx'] as Map?) ?? const {});
  final seg = '${f['segment']}';
  final day = f['day'];
  switch (code) {
    case 'fuel_gap':
      final dist = _n(ev['distance_km'], lang), rng = _n(ev['available_range_km'], lang);
      if (ctx['starts_at_trip_start'] == true && ctx['ends_at_finish'] == true) {
        return _pick(lang, 'На старте доступно $rng км хода. До конца маршрута $dist км без заправки.',
            'Жолға шыққанда $rng км жүріс қоры бар. Маршрут соңына дейін жанармай құйылмайтын $dist км.',
            'The $dist km route exceeds 80% of the available $rng km range.');
      }
      return _pick(lang, 'Участок $seg: $dist км без заправки при запасе хода $rng км.',
          '$seg учаскесі: жүріс қоры $rng км болғанда жанармай құйылмайтын $dist км.',
          'Section $seg: $dist km without refuelling exceeds 80% of the available $rng km range.');
    case 'no_coverage_long':
      final d = _n(ev['distance_km'], lang), m = ev['drive_min'];
      return _pick(lang, 'Участок $seg: $d км ($m мин) без мобильной связи.',
          '$seg учаскесі: ұялы байланыссыз $d км ($m мин).', 'Section $seg: $d km ($m min) without mobile signal.');
    case 'sor_wet':
      final mm = _n(ev['rain_72h_mm'], lang);
      return _pick(lang, 'Ребро $seg (день $day) идёт по сору, осадки за 72 ч — $mm мм (порог 5 мм).',
          '$seg жолы ($day-күн) сор арқылы өтеді, 72 сағаттағы жауын-шашын — $mm мм (шегі 5 мм).',
          'Edge $seg (day $day) crosses a salt flat after $mm mm of rain in 72 h (threshold 5 mm).');
    case 'after_sunset':
      final arr = hhmm(parseDt('${ev['arrival_at']}')), sun = hhmm(parseDt('${ev['sunset_at']}'));
      return _pick(lang, 'Прибытие в $seg в $arr, после заката ($sun).',
          '$seg нүктесіне $arr-де жетесіз, күн батқаннан кейін ($sun).', 'Arrival at $seg at $arr, after sunset ($sun).');
    case 'heat_water':
      final t = _n(ev['temp_c'], lang), w = _n(ev['water_l_per_person_day'], lang);
      return _pick(lang, 'Жара $t °C, воды $w л на человека в сутки (нужно не меньше 5 л).',
          'Ыстық $t °C, адам басына тәулігіне $w л су (кемінде 5 л керек).',
          'Heat of $t °C with $w L of water per person per day (at least 5 L needed).');
    case 'single_vehicle_offroad':
      return _pick(lang, 'Одна машина на бездорожье без связи (ребро $seg).',
          'Байланыссыз жолсыз жерде бір ғана көлік ($seg жолы).', 'A single vehicle on an off-road edge without signal ($seg).');
    case 'vehicle_mismatch':
      final dr = ev['drive'];
      return _pick(lang, 'Ребро $seg требует полного привода, у машины $dr.', '$seg жолына толық жетек қажет, көлікте $dr.',
          'Edge $seg requires 4WD; the vehicle is $dr.');
    case 'long_drive':
      final m = ev['drive_min'];
      return _pick(lang, 'День $day: $m мин за рулём (порог 480).', '$day-күн: рульде $m мин (шегі 480).',
          'Day $day: $m min of driving (threshold 480).');
    case 'wind_dust':
      final g = _n(ev['gust_m_s'], lang);
      return _pick(lang, 'Порывы ветра $g м/с на открытом ребре $seg (порог 15 м/с).',
          '$seg ашық жолында жел екпіні $g м/с (шегі 15 м/с).', 'Wind gusts of $g m/s on open edge $seg (threshold 15 m/s).');
    case 'cliff_camp':
      final d = _n(ev['cliff_distance_m'], lang);
      return _pick(lang, 'Стоянка $seg в $d м от обрыва (нужно не меньше 30 м).',
          '$seg тұрағы жардан $d м қашықтықта (кемінде 30 м керек).',
          'Camp $seg is $d m from a cliff edge (at least 30 m needed).');
    case 'permit_required':
      return _pick(lang, 'Маршрут входит в зону $seg, для неё нужен пропуск.', 'Маршрут $seg аймағына кіреді, оған рұқсат қажет.',
          'The route enters zone $seg, which requires a permit.');
    case 'sacred_site_rules':
      final names = (ctx['names'] as Map?) ?? const {};
      final name = names[lang] ?? ev['place'] ?? seg;
      final base = _pick(lang, 'В маршруте сакральное место $name.', 'Маршрутта киелі орын бар: $name.',
          'The route includes the sacred site $name.');
      final rules = ((ctx['rules'] as Map?) ?? const {})[lang];
      if (rules != null && '$rules'.isNotEmpty) return '$base $rules';
      return '$base ${_pick(lang, 'Правил посещения в базе нет.', 'Бару ережелері базада жоқ.', 'The database has no visiting rules for it.')}';
  }
  throw ArgumentError('unknown factor $code');
}

const Map<String, String> greenText = {
  'ru': 'Факторов риска не выявлено.',
  'kk': 'Қауіп факторлары анықталмады.',
  'en': 'No risk factors found.',
};

Map<String, String> insufficientTexts(List<String> missing) {
  final items = missing.join('; ');
  return {
    'summary_ru': 'Недостаточно данных для оценки. Не хватает: $items.',
    'summary_kk': 'Бағалау үшін деректер жеткіліксіз. Жетіспейді: $items.',
    'summary_en': 'Not enough data to assess this trip. Missing: $items.',
  };
}

const Map<String, String> disclaimer = {
  'ru': 'Оценка основана на собранных данных; фактическая обстановка на маршруте может измениться.',
  'kk': 'Бағалау жиналған деректерге негізделген; маршруттағы нақты жағдай өзгеруі мүмкін.',
  'en': 'This assessment is based on collected data; actual conditions on the route may have changed.',
};
