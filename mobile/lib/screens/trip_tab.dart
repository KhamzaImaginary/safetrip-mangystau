import 'package:flutter/material.dart';

import '../app_state.dart';
import '../main.dart';
import '../nav/route_plan.dart';
import '../theme.dart';
import 'shell.dart';

/// Trip planner (Roadtrippers-style): header with trip stats, numbered timeline of stops with
/// the leg distance/time between them, then trip parameters, risk check and navigation.
class TripTab extends StatelessWidget {
  const TripTab({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final plan = s.plan;
    final risk = s.assessment?['risk'] as String?;
    void say(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(child: _Header(s: s, plan: plan, risk: risk)),
        if (s.stops.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(children: [
                const Icon(Icons.route, size: 56, color: Colors.black26),
                const SizedBox(height: 8),
                Text(
                  s.t('Добавьте точки на карте или своё местоположение.',
                      'Картадан нүктелер немесе өз орныңызды қосыңыз.', 'Add stops from the map or your location.'),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: s.loadDemoT001,
                  icon: const Icon(Icons.science_outlined),
                  label: Text(s.t('Пример T-001 (учебные данные)', 'T-001 мысалы (оқу деректері)', 'Example T-001 (training data)')),
                ),
              ]),
            ),
          )
        else
          SliverReorderableList(
            itemCount: s.stops.length,
            onReorder: s.moveStop,
            itemBuilder: (context, i) {
              final st = s.stops[i];
              final leg = (plan != null && i > 0 && i - 1 < plan.legs.length) ? plan.legs[i - 1] : null;
              return ReorderableDelayedDragStartListener(
                key: ValueKey('stop-$i-${st.lat}-${st.lon}'),
                index: i,
                child: _StopTile(s: s, index: i, stop: st, leg: leg, last: i == s.stops.length - 1),
              );
            },
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                ActionChip(
                  avatar: const Icon(Icons.my_location, size: 18),
                  label: Text(s.t('Моё местоположение', 'Менің орным', 'My location')),
                  onPressed: () async {
                    var me = s.myPositionStop();
                    if (me == null) {
                      final err = await s.startGps();
                      if (err != null) {
                        say(err);
                        return;
                      }
                      await Future<void>.delayed(const Duration(seconds: 2));
                      me = s.myPositionStop();
                    }
                    if (me == null) {
                      say(s.t('Ждём GPS…', 'GPS күтілуде…', 'Waiting for GPS…'));
                      return;
                    }
                    s.addStop(me, asStart: true);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.add_location_alt_outlined, size: 18),
                  label: Text(s.t('Точка на карте', 'Картадағы нүкте', 'Stop from map')),
                  onPressed: () => shellTab.value = 0,
                ),
                ActionChip(
                  avatar: const Icon(Icons.tune, size: 18),
                  label: Text(s.t('Параметры поездки', 'Сапар параметрлері', 'Trip settings')),
                  onPressed: () => Navigator.pushNamed(context, Routes.setup),
                ),
                if (s.stops.isNotEmpty)
                  ActionChip(
                    avatar: const Icon(Icons.delete_outline, size: 18),
                    label: Text(s.t('Очистить', 'Тазалау', 'Clear')),
                    onPressed: s.clearStops,
                  ),
              ]),
              const SizedBox(height: 16),
              if (s.planError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(s.planError!, style: const TextStyle(color: SafeTripTheme.danger)),
                ),
              FilledButton.icon(
                onPressed: s.stops.length < 2 && s.stops.isNotEmpty
                    ? null
                    : () async {
                        final ok = await s.assess();
                        if (!context.mounted) return;
                        if (ok) {
                          Navigator.pushNamed(context, Routes.results);
                        } else {
                          say(s.lastError ?? s.t('Ошибка', 'Қате', 'Error'));
                        }
                      },
                icon: const Icon(Icons.health_and_safety_outlined),
                label: Text(s.t('Проверить риски', 'Тәуекелдерді тексеру', 'Check risks')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: s.stops.length < 2
                    ? null
                    : () async {
                        final err = await s.startNavigation();
                        if (!context.mounted) return;
                        if (err != null) {
                          say(err);
                        } else {
                          Navigator.pushNamed(context, Routes.tripMode);
                        }
                      },
                icon: const Icon(Icons.navigation_outlined),
                label: Text(s.t('Начать навигацию', 'Навигацияны бастау', 'Start navigation')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.s, required this.plan, required this.risk});
  final AppState s;
  final RoutePlan? plan;
  final String? risk;

  @override
  Widget build(BuildContext context) {
    final p = plan;
    Widget stat(IconData icon, Color color, String v, String label) => Expanded(
          child: Column(children: [
            TintIcon(icon, color: color, size: 34),
            const SizedBox(height: 6),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15), maxLines: 1),
            Text(label, style: const TextStyle(color: SafeTripTheme.muted, fontSize: 11), maxLines: 1),
          ]),
        );
    final start = s.form.startAt.length >= 16 ? s.form.startAt.substring(0, 16).replaceAll('T', ' ') : s.form.startAt;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 12, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(s.t('Моя поездка', 'Менің сапарым', 'My trip'),
                style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          ),
          if (risk != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: SafeTripTheme.riskColor(risk).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(backgroundColor: SafeTripTheme.riskColor(risk), radius: 5),
                const SizedBox(width: 6),
                Text(
                  switch (risk) {
                    'red' => s.t('Высокий риск', 'Жоғары қауіп', 'High risk'),
                    'yellow' => s.t('Осторожно', 'Абай болыңыз', 'Caution'),
                    'green' => s.t('Норма', 'Қалыпты', 'OK'),
                    _ => s.t('Мало данных', 'Дерек аз', 'Not enough data'),
                  },
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ]),
            ),
        ]),
        const SizedBox(height: 2),
        Text('${s.form.drive} · ${s.form.people} ${s.t('чел.', 'адам', 'people')} · $start',
            style: const TextStyle(color: SafeTripTheme.muted)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
          child: Row(children: [
            stat(Icons.place_rounded, SafeTripTheme.blue, '${s.stops.length}', s.t('точки', 'нүкте', 'stops')),
            stat(Icons.straighten_rounded, SafeTripTheme.green, p == null ? '—' : formatKm(p.distanceKm, s.lang),
                s.t('в пути', 'жол', 'distance')),
            stat(Icons.schedule_rounded, const Color(0xFF8E5CD9), p == null ? '—' : formatMin(p.driveMin, s.lang),
                s.t('за рулём', 'рульде', 'driving')),
            stat(Icons.local_gas_station_rounded, const Color(0xFFFF8A00),
                formatKm(s.form.fullRangeKm * s.form.fuelFraction, s.lang), s.t('запас хода', 'жүріс қоры', 'range')),
          ]),
        ),
      ]),
    );
  }
}

class _StopTile extends StatelessWidget {
  const _StopTile({required this.s, required this.index, required this.stop, required this.leg, required this.last});
  final AppState s;
  final int index;
  final TripStop stop;
  final Map<String, dynamic>? leg;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final color = SafeTripTheme.placeColor(stop.type ?? '');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 40,
            child: Column(children: [
              Expanded(child: Container(width: 3, color: index == 0 ? Colors.transparent : SafeTripTheme.blue.withValues(alpha: 0.35))),
              CircleAvatar(
                radius: 16,
                backgroundColor: index == 0 ? SafeTripTheme.green : (last ? SafeTripTheme.danger : SafeTripTheme.blue),
                child: Text('${index + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              Expanded(child: Container(width: 3, color: last ? Colors.transparent : SafeTripTheme.blue.withValues(alpha: 0.35))),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (leg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${formatKm((leg!['distance_km'] as num).toDouble(), s.lang)} · '
                    '${formatMin((leg!['drive_min'] as num).toDouble(), s.lang)}',
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
              Card(
                child: ListTile(
                  leading: Icon(SafeTripTheme.placeIcon(stop.type ?? ''), color: color),
                  title: Text(stop.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${stop.lat.toStringAsFixed(4)}, ${stop.lon.toStringAsFixed(4)}',
                      style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted)),
                  trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => s.removeStop(index)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
