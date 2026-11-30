import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../app_state.dart';
import '../main.dart';
import '../map/offline_map.dart';
import '../nav/route_plan.dart';
import '../theme.dart';
import '../time_util.dart';

/// Trip / navigation mode: turn-by-turn guidance on the offline map (green maneuver banner,
/// remaining distance, ETA), automatic re-routing when off the route, sacred-site reminders,
/// control time and check-in.
class TripModeScreen extends StatelessWidget {
  const TripModeScreen({super.key});

  static IconData maneuverIcon(String type, String? mod) {
    if (type == 'arrive') return Icons.flag;
    if (type == 'depart') return Icons.navigation;
    if (type == 'surface') return Icons.terrain;
    return switch (mod) {
      'left' => Icons.turn_left,
      'right' => Icons.turn_right,
      'slight left' => Icons.turn_slight_left,
      'slight right' => Icons.turn_slight_right,
      'sharp left' => Icons.turn_sharp_left,
      'sharp right' => Icons.turn_sharp_right,
      'uturn' => Icons.u_turn_left,
      _ => Icons.straight,
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final nav = s.nav;
    final step = nav?.nextStep;
    final top = MediaQuery.of(context).padding.top;
    final sos = s.sos.s;
    final eta = nav == null ? null : nowAktau().add(Duration(minutes: nav.remainingMin.round()));
    return Scaffold(
      body: Stack(children: [
        OfflineMap(
          data: s.mapData,
          route: s.route,
          fix: s.fix,
          mbtilesPath: s.mbtilesPath,
          stops: [for (final st in s.stops) LatLng(st.lat, st.lon)],
          follow: nav != null,
          controlsTop: top + 130,
        ),
        // maneuver banner
        Positioned(
          left: 12,
          right: 12,
          top: top + 8,
          child: Material(
            color: nav == null ? SafeTripTheme.ink : SafeTripTheme.green,
            borderRadius: BorderRadius.circular(20),
            elevation: 6,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              child: Row(children: [
                Icon(step == null ? Icons.route : maneuverIcon(step.type, step.modifier), color: Colors.white, size: 44),
                const SizedBox(width: 14),
                Expanded(
                  child: nav == null
                      ? Text(s.t('Маршрут не запущен', 'Бағыт басталмаған', 'Navigation not started'),
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))
                      : nav.arrived
                          ? Text(s.t('Вы прибыли', 'Сіз келдіңіз', 'You have arrived'),
                              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(formatKm(nav.metersToNextStep / 1000, s.lang),
                                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
                              Text(step?.text(s.lang) ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 16)),
                            ]),
                ),
                if (s.rerouting)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                  ),
              ]),
            ),
          ),
        ),
        // bottom panel
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (s.nearbySacred != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FloatingCard(
                    child: Row(children: [
                      const Icon(Icons.mosque, color: Color(0xFF7B1FA2)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('${((s.nearbySacred!['fields'] as Map)['rules'] as Map)[s.lang]}',
                            maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                      ),
                    ]),
                  ),
                ),
              FloatingCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (nav != null)
                    Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(formatMin(nav.remainingMin, s.lang),
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SafeTripTheme.greenDark)),
                          Text('${formatKm(nav.remainingKm, s.lang)} · ${s.t('прибытие', 'келу', 'arrive')} '
                              '${eta == null ? '' : hhmm(eta)}', style: const TextStyle(color: Colors.black54)),
                        ]),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: SafeTripTheme.danger),
                        onPressed: () {
                          s.stopNavigation();
                          Navigator.maybePop(context);
                        },
                        child: Text(s.t('Завершить', 'Аяқтау', 'End')),
                      ),
                    ])
                  else
                    FilledButton.icon(
                      onPressed: s.stops.length < 2
                          ? null
                          : () async {
                              final err = await s.startNavigation();
                              if (err != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                              }
                            },
                      icon: const Icon(Icons.navigation),
                      label: Text(s.t('Начать навигацию', 'Навигацияны бастау', 'Start navigation')),
                    ),
                  if (s.fix == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(s.gpsError ?? s.t('Ждём сигнал GPS…', 'GPS сигналы күтілуде…', 'Waiting for GPS…'),
                          style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    ),
                  const Divider(height: 20),
                  Row(children: [
                    Icon(Icons.timer_outlined, color: sos.state == 'armed' ? SafeTripTheme.danger : Colors.black45),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        sos.state == 'armed' && sos.returnBy != null
                            ? '${s.t('Контрольное время', 'Бақылау уақыты', 'Control time')} ${ddmmHhmm(parseAktau(sos.returnBy!))}'
                            : s.t('Контрольное время не задано', 'Бақылау уақыты қойылмаған', 'No control time set'),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    if (sos.state == 'armed' || sos.state == 'prepared')
                      TextButton(
                        onPressed: () async {
                          final err = await s.checkIn();
                          if (err != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                          }
                        },
                        child: Text(s.t('Я в порядке', 'Менде бәрі жақсы', "I'm OK")),
                      )
                    else
                      TextButton(
                        onPressed: () => Navigator.pushNamed(context, Routes.sos),
                        child: const Text('SOS'),
                      ),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
        Positioned(
          left: 4,
          top: top + 110,
          child: IconButton.filledTonal(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.arrow_back)),
        ),
      ]),
    );
  }
}
