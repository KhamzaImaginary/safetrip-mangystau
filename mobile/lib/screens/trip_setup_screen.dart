import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/fmt.dart' show parseDt;
import '../main.dart';
import '../models/trip_form.dart';
import '../theme.dart';
import '../weather/forecast.dart';

/// Trip settings in four tabs - Trip, Vehicle, Group, Weather - and one "Check trip" button.
/// Everything is computed on the phone; only the optional forecast button needs internet.
class TripSetupScreen extends StatefulWidget {
  const TripSetupScreen({super.key});

  @override
  State<TripSetupScreen> createState() => _TripSetupScreenState();
}

class _TripSetupScreenState extends State<TripSetupScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  bool _busy = false;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = AppScope.of(context);
    setState(() => _busy = true);
    final ok = await s.assess();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      Navigator.pushNamed(context, Routes.results);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.lastError ?? s.t('Проверка не удалась', 'Тексеру сәтсіз', 'Check failed'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final f = s.form;
    void changed(VoidCallback fn) => setState(fn);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('Параметры поездки', 'Сапар параметрлері', 'Trip settings')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: const Color(0xFFE5E5EA), borderRadius: BorderRadius.circular(14)),
            child: TabBar(
              controller: _tabs,
              tabs: [
                Tab(height: 36, text: s.t('Поездка', 'Сапар', 'Trip')),
                Tab(height: 36, text: s.t('Машина', 'Көлік', 'Vehicle')),
                Tab(height: 36, text: s.t('Группа', 'Топ', 'Group')),
                Tab(height: 36, text: s.t('Погода', 'Ауа райы', 'Weather')),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(controller: _tabs, children: [
        _TripPane(s: s, f: f, changed: changed),
        _VehiclePane(s: s, f: f, changed: changed),
        _GroupPane(s: s, f: f, changed: changed),
        _WeatherPane(s: s, f: f, changed: changed),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            if (_tabs.index < 3)
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() => _tabs.animateTo(_tabs.index + 1)),
                  child: Text(s.t('Далее', 'Әрі қарай', 'Next')),
                ),
              ),
            if (_tabs.index < 3) const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _busy ? null : _submit,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.health_and_safety_rounded),
                label: Text(s.t('Проверить поездку', 'Сапарды тексеру', 'Check trip')),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
  }
}

// ---------------------------------------------------------------- shared pieces
typedef _Changed = void Function(VoidCallback fn);

/// A labelled slider with the value shown on the right.
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.text,
    required this.onChanged,
    this.icon,
    this.color = SafeTripTheme.green,
  });
  final String label;
  final double value, min, max;
  final int divisions;
  final String text;
  final ValueChanged<double> onChanged;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (icon != null) ...[TintIcon(icon!, color: color, size: 32), const SizedBox(width: 10)],
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
          Text(text, style: TextStyle(fontWeight: FontWeight.w700, color: color, fontSize: 16)),
        ]),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          activeColor: color,
          onChanged: onChanged,
        ),
      ]);
}

/// − value + counter (iOS stepper style).
class _Counter extends StatelessWidget {
  const _Counter({required this.label, required this.value, required this.onChanged, this.min = 0, this.max = 999, this.step = 1, this.unit = '', this.icon, this.color = SafeTripTheme.green});
  final String label;
  final num value;
  final ValueChanged<num> onChanged;
  final num min, max, step;
  final String unit;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData i, num? to) => IconButton.filledTonal(
          onPressed: to == null ? null : () => onChanged(to),
          icon: Icon(i),
          style: IconButton.styleFrom(backgroundColor: const Color(0xFFF2F2F7)),
        );
    final v = value is double && value == value.roundToDouble() ? value.toInt() : value;
    return Row(children: [
      if (icon != null) ...[TintIcon(icon!, color: color, size: 32), const SizedBox(width: 10)],
      Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
      btn(Icons.remove_rounded, value - step >= min ? value - step : null),
      SizedBox(
        width: 64,
        child: Text('$v$unit', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      btn(Icons.add_rounded, value + step <= max ? value + step : null),
    ]);
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Aktau local time (UTC+5) of an ISO string.
DateTime _aktauLocal(String iso) {
  try {
    final u = parseDt(iso).toUtc().add(const Duration(hours: 5));
    return DateTime(u.year, u.month, u.day, u.hour, u.minute);
  } catch (_) {
    final n = DateTime.now().toUtc().add(const Duration(hours: 5));
    return DateTime(n.year, n.month, n.day, n.hour, n.minute);
  }
}

String _isoAktau(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-${_two(local.day)}T${_two(local.hour)}:${_two(local.minute)}:00+05:00';

String _nodeName(AppState s, String id) {
  final n = s.nodeInfo(id);
  return ((n?['name'] as Map?)?[s.lang] as String?) ?? id;
}

// ---------------------------------------------------------------- Trip
class _TripPane extends StatelessWidget {
  const _TripPane({required this.s, required this.f, required this.changed});
  final AppState s;
  final TripForm f;
  final _Changed changed;

  Future<void> _pickDate(BuildContext context) async {
    final cur = _aktauLocal(f.startAt);
    final d = await showDatePicker(
      context: context,
      initialDate: cur,
      firstDate: DateTime(2024),
      lastDate: DateTime(2035),
      helpText: s.t('Дата выезда', 'Шығу күні', 'Departure date'),
    );
    if (d == null) return;
    changed(() => f.startAt = _isoAktau(DateTime(d.year, d.month, d.day, cur.hour, cur.minute)));
  }

  Future<void> _pickTime(BuildContext context) async {
    final cur = _aktauLocal(f.startAt);
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur.hour, minute: cur.minute),
      helpText: s.t('Время выезда', 'Шығу уақыты', 'Departure time'),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    changed(() => f.startAt = _isoAktau(DateTime(cur.year, cur.month, cur.day, t.hour, t.minute)));
  }

  Future<void> _addFuel(BuildContext context) async {
    final options = [for (final n in s.nodes) if (n['type'] == 'fuel' && !f.fuelAvailable.contains(n['id'])) n];
    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.t('Заправки ещё не загружены', 'ЖҚС әлі жүктелмеген', 'Fuel stations are not loaded yet'))));
      return;
    }
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _NodePicker(s: s, nodes: options),
    );
    if (id != null) changed(() => f.fuelAvailable = [...f.fuelAvailable, id]);
  }

  @override
  Widget build(BuildContext context) {
    final start = _aktauLocal(f.startAt);
    final points = s.stops.isNotEmpty ? [for (final st in s.stops) st.name] : [for (final n in f.nodes) _nodeName(s, n)];
    final date = '${_two(start.day)}.${_two(start.month)}.${start.year}';
    final time = '${_two(start.hour)}:${_two(start.minute)}';
    return ListView(padding: const EdgeInsets.all(16), children: [
      Section(title: s.t('Маршрут', 'Маршрут', 'Route'), children: [
        if (points.isEmpty)
          Text(s.t('Добавьте точки во вкладке «Поездка» или на карте.', '«Сапар» бөлімінде немесе картада нүктелер қосыңыз.',
              'Add stops on the Trip tab or on the map.'))
        else
          for (var i = 0; i < points.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: i == 0 ? SafeTripTheme.green : (i == points.length - 1 ? SafeTripTheme.danger : SafeTripTheme.blue),
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(points[i], maxLines: 1, overflow: TextOverflow.ellipsis)),
              ]),
            ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ActionChip(
            avatar: const Icon(Icons.science_outlined, size: 18),
            label: Text(s.t('Пример T-001', 'T-001 мысалы', 'Example T-001')),
            onPressed: () => changed(s.loadDemoT001),
          ),
        ]),
      ]),
      Section(title: s.t('Выезд (время Актау)', 'Шығу (Ақтау уақыты)', 'Departure (Aktau time)'), children: [
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pickDate(context),
              icon: const Icon(Icons.calendar_month_rounded),
              label: Text(date),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pickTime(context),
              icon: const Icon(Icons.schedule_rounded),
              label: Text(time),
            ),
          ),
        ]),
      ]),
      Section(title: s.t('Где можно заправиться', 'Қай жерде жанармай құюға болады', 'Where you can refuel'), children: [
        Text(
          s.t('Заправки по пути, на которых вы точно заправитесь. Пусто — считаем, что заправок по пути нет.',
              'Жолдағы сенімді ЖҚС. Бос болса — жолда ЖҚС жоқ деп есептейміз.',
              'Stations on the way where you will surely refuel. Empty = no refuelling on the way.'),
          style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final id in f.fuelAvailable)
            InputChip(
              avatar: const Icon(Icons.local_gas_station_rounded, size: 18, color: Color(0xFFFF8A00)),
              label: Text(_nodeName(s, id)),
              onDeleted: () => changed(() => f.fuelAvailable = [for (final x in f.fuelAvailable) if (x != id) x]),
            ),
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: Text(s.t('Добавить заправку', 'ЖҚС қосу', 'Add fuel station')),
            onPressed: () => _addFuel(context),
          ),
        ]),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- Vehicle
class _VehiclePane extends StatelessWidget {
  const _VehiclePane({required this.s, required this.f, required this.changed});
  final AppState s;
  final TripForm f;
  final _Changed changed;

  @override
  Widget build(BuildContext context) {
    final km = s.t('км', 'км', 'km');
    return ListView(padding: const EdgeInsets.all(16), children: [
      Section(title: s.t('Привод', 'Жетек', 'Drive'), children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: '4WD', label: Text('4WD')),
            ButtonSegment(value: 'AWD', label: Text('AWD')),
            ButtonSegment(value: '2WD', label: Text('2WD')),
          ],
          selected: {f.drive},
          onSelectionChanged: (v) => changed(() => f.drive = v.first),
        ),
        const SizedBox(height: 8),
        Text(
          s.t('Для 2WD и AWD маршруты, требующие полного привода, отмечаются как риск.',
              '2WD және AWD үшін толық жетек қажет жолдар қауіп ретінде белгіленеді.',
              'With 2WD or AWD, roads that need 4WD are flagged as a risk.'),
          style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13),
        ),
      ]),
      Section(title: s.t('Топливо', 'Жанармай', 'Fuel'), children: [
        _SliderRow(
          icon: Icons.speed_rounded,
          color: const Color(0xFFFF8A00),
          label: s.t('Запас хода на полном баке', 'Толық бактағы жүріс қоры', 'Range on a full tank'),
          value: f.fullRangeKm,
          min: 50,
          max: 1500,
          divisions: 145,
          text: '${f.fullRangeKm.round()} $km',
          onChanged: (v) => changed(() => f.fullRangeKm = v.roundToDouble()),
        ),
        _SliderRow(
          icon: Icons.local_gas_station_rounded,
          color: const Color(0xFFFF8A00),
          label: s.t('Топлива в баке сейчас', 'Бактағы жанармай', 'Fuel in the tank now'),
          value: f.fuelFraction * 100,
          min: 0,
          max: 100,
          divisions: 20,
          text: '${(f.fuelFraction * 100).round()}%',
          onChanged: (v) => changed(() => f.fuelFraction = (v / 5).round() * 5 / 100),
        ),
        Text(
          '${s.t('Доступно', 'Қолжетімді', 'Available')}: ${(f.fullRangeKm * f.fuelFraction).round()} $km',
          style: const TextStyle(color: SafeTripTheme.muted),
        ),
      ]),
      Section(title: s.t('Машины', 'Көліктер', 'Vehicles'), children: [
        _Counter(
          icon: Icons.directions_car_rounded,
          color: SafeTripTheme.blue,
          label: s.t('Машин в группе', 'Топтағы көліктер', 'Vehicles in the group'),
          value: f.vehicles,
          min: 1,
          max: 20,
          onChanged: (v) => changed(() => f.vehicles = v.toInt()),
        ),
        const SizedBox(height: 6),
        Text(
          s.t('Одна машина на бездорожье без связи — фактор риска.', 'Байланыссыз жолсыз жердегі бір көлік — қауіп факторы.',
              'A single vehicle off-road without signal is a risk factor.'),
          style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13),
        ),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- Group
class _GroupPane extends StatelessWidget {
  const _GroupPane({required this.s, required this.f, required this.changed});
  final AppState s;
  final TripForm f;
  final _Changed changed;

  @override
  Widget build(BuildContext context) {
    const days = 1;
    final need = 5.0 * f.people * days;
    final short = f.waterL < need;
    final l = s.t('л', 'л', 'L');
    return ListView(padding: const EdgeInsets.all(16), children: [
      Section(title: s.t('Люди', 'Адамдар', 'People'), children: [
        _Counter(
          icon: Icons.people_alt_rounded,
          color: SafeTripTheme.blue,
          label: s.t('Человек в поездке', 'Сапардағы адамдар', 'People on the trip'),
          value: f.people,
          min: 1,
          max: 60,
          onChanged: (v) => changed(() => f.people = v.toInt()),
        ),
      ]),
      Section(title: s.t('Вода', 'Су', 'Water'), children: [
        _Counter(
          icon: Icons.water_drop_rounded,
          color: SafeTripTheme.blue,
          label: s.t('Всего воды', 'Барлық су', 'Water in total'),
          value: f.waterL,
          min: 0,
          max: 1000,
          unit: ' $l',
          onChanged: (v) => changed(() => f.waterL = v.toDouble()),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: (short ? SafeTripTheme.amber : SafeTripTheme.green).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            Icon(short ? Icons.info_outline_rounded : Icons.check_circle_rounded,
                color: short ? const Color(0xFFB7791F) : SafeTripTheme.greenDark),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.t(
                  'Рекомендуется не меньше ${need.round()} $l (5 $l на человека в день). В жару (>38 °C) нехватка воды — риск.',
                  'Кемінде ${need.round()} $l ұсынылады (адам басына күніне 5 $l). Ыстықта (>38 °C) су жетіспеуі — қауіп.',
                  'At least ${need.round()} $l recommended (5 $l per person per day). In heat (>38 °C) too little water is a risk.')),
            ),
          ]),
        ),
        if (short)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => changed(() => f.waterL = need),
              icon: const Icon(Icons.auto_fix_high_rounded),
              label: Text(s.t('Взять ${need.round()} $l', '${need.round()} $l алу', 'Take ${need.round()} $l')),
            ),
          ),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- Weather
class _WeatherPane extends StatefulWidget {
  const _WeatherPane({required this.s, required this.f, required this.changed});
  final AppState s;
  final TripForm f;
  final _Changed changed;

  @override
  State<_WeatherPane> createState() => _WeatherPaneState();
}

class _WeatherPaneState extends State<_WeatherPane> {
  bool _loading = false;
  String? _note;

  (double, double)? _destination() {
    final s = widget.s;
    if (s.stops.isNotEmpty) return (s.stops.last.lat, s.stops.last.lon);
    if (widget.f.nodes.isEmpty) return null;
    final n = s.nodeInfo(widget.f.nodes.last);
    final lat = (n?['lat'] as num?)?.toDouble(), lon = (n?['lon'] as num?)?.toDouble();
    return lat == null || lon == null ? null : (lat, lon);
  }

  Future<void> _fetch() async {
    final s = widget.s, f = widget.f;
    final dest = _destination();
    if (dest == null) {
      setState(() => _note = s.t('Сначала добавьте точки маршрута.', 'Алдымен маршрут нүктелерін қосыңыз.', 'Add route stops first.'));
      return;
    }
    setState(() {
      _loading = true;
      _note = null;
    });
    try {
      final w = await Forecast.fetch(dest.$1, dest.$2, parseDt(f.startAt));
      widget.changed(() {
        f.tempC = w.tempC;
        f.gustMs = w.gustMs;
        f.rain72hMm = w.rain72hMm;
      });
      _note = s.t('Прогноз загружен. ', 'Болжам жүктелді. ', 'Forecast loaded. ') + Forecast.attribution;
    } on ForecastError catch (e) {
      _note = switch (e.code) {
        'too_far' => s.t('Прогноз доступен только на ближайшие ~15 дней.', 'Болжам тек алдағы ~15 күнге қолжетімді.',
            'A forecast is only available for the next ~15 days.'),
        'network' => s.t('Нет интернета — введите погоду вручную.', 'Интернет жоқ — ауа райын қолмен енгізіңіз.',
            'No internet - enter the weather by hand.'),
        _ => s.t('Сервис прогноза ответил с ошибкой.', 'Болжам қызметі қатемен жауап берді.', 'The forecast service returned an error.'),
      };
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s, f = widget.f, changed = widget.changed;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Section(children: [
        Row(children: [
          const TintIcon(Icons.cloud_download_rounded, color: SafeTripTheme.blue),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              s.t('Есть интернет? Загрузите прогноз для конечной точки на день выезда.',
                  'Интернет бар ма? Шығу күніне соңғы нүкте үшін болжамды жүктеңіз.',
                  'Online? Load the forecast for the destination on the departure day.'),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _loading ? null : _fetch,
          icon: _loading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wb_sunny_rounded),
          label: Text(s.t('Загрузить прогноз', 'Болжамды жүктеу', 'Get forecast')),
        ),
        if (_note != null) ...[
          const SizedBox(height: 8),
          Text(_note!, style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13)),
        ],
      ]),
      Section(title: s.t('Условия', 'Жағдай', 'Conditions'), children: [
        _SliderRow(
          icon: Icons.thermostat_rounded,
          color: f.tempC > 38 ? SafeTripTheme.danger : const Color(0xFFFF8A00),
          label: s.t('Температура (макс.)', 'Температура (макс.)', 'Temperature (max)'),
          value: f.tempC,
          min: -35,
          max: 50,
          divisions: 85,
          text: '${f.tempC.round()} °C',
          onChanged: (v) => changed(() => f.tempC = v.roundToDouble()),
        ),
        _SliderRow(
          icon: Icons.air_rounded,
          color: f.gustMs > 15 ? SafeTripTheme.danger : SafeTripTheme.blue,
          label: s.t('Порывы ветра', 'Жел екпіні', 'Wind gusts'),
          value: f.gustMs,
          min: 0,
          max: 40,
          divisions: 40,
          text: '${f.gustMs.round()} ${s.t('м/с', 'м/с', 'm/s')}',
          onChanged: (v) => changed(() => f.gustMs = v.roundToDouble()),
        ),
        _SliderRow(
          icon: Icons.water_rounded,
          color: f.rain72hMm > 5 ? SafeTripTheme.danger : SafeTripTheme.blue,
          label: s.t('Осадки за 72 ч до выезда', 'Шығар алдындағы 72 сағ жауын', 'Rain in the 72 h before'),
          value: f.rain72hMm,
          min: 0,
          max: 100,
          divisions: 100,
          text: '${f.rain72hMm.round()} ${s.t('мм', 'мм', 'mm')}',
          onChanged: (v) => changed(() => f.rain72hMm = v.roundToDouble()),
        ),
        Text(
          s.t('Пороги: жара >38 °C, ветер >15 м/с, сор после дождя >5 мм.',
              'Шектер: ыстық >38 °C, жел >15 м/с, жаңбырдан кейін сор >5 мм.',
              'Thresholds: heat >38 °C, wind >15 m/s, salt flats after >5 mm of rain.'),
          style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13),
        ),
      ]),
    ]);
  }
}

/// Search sheet over named road points (fuel stations here).
class _NodePicker extends StatefulWidget {
  const _NodePicker({required this.s, required this.nodes});
  final AppState s;
  final List<Map<String, dynamic>> nodes;

  @override
  State<_NodePicker> createState() => _NodePickerState();
}

class _NodePickerState extends State<_NodePicker> {
  String _q = '';

  String _name(Map<String, dynamic> n) => ((n['name'] as Map?)?[widget.s.lang] as String?) ?? n['id'] as String;

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final q = _q.toLowerCase();
    final hits = [
      for (final n in widget.nodes)
        if (q.isEmpty || _name(n).toLowerCase().contains(q)) n
    ].take(150).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: s.t('Название заправки или посёлка', 'ЖҚС немесе елді мекен атауы', 'Station or settlement name'),
                fillColor: const Color(0xFFF2F2F7),
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final n in hits)
                ListTile(
                  leading: const TintIcon(Icons.local_gas_station_rounded, color: Color(0xFFFF8A00), size: 36),
                  title: Text(_name(n)),
                  onTap: () => Navigator.pop(context, n['id'] as String),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
