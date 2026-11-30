import 'package:flutter/material.dart';

import '../app_state.dart';
import '../main.dart';
import '../nav/route_plan.dart' show formatKm, formatMin;
import '../theme.dart';
import 'shell.dart';

/// The "30-second read": level, causes with their numbers, actions to tick off - all in the
/// app's language (ru / kk / en), computed on the phone.
class RiskResultsScreen extends StatefulWidget {
  const RiskResultsScreen({super.key});

  @override
  State<RiskResultsScreen> createState() => _RiskResultsScreenState();
}

class _RiskResultsScreenState extends State<RiskResultsScreen> {
  final Set<int> _done = {};

  static IconData factorIcon(String code) => switch (code) {
        'fuel_gap' => Icons.local_gas_station_rounded,
        'no_coverage_long' => Icons.signal_cellular_off_rounded,
        'sor_wet' => Icons.water_rounded,
        'after_sunset' => Icons.nights_stay_rounded,
        'heat_water' => Icons.thermostat_rounded,
        'single_vehicle_offroad' => Icons.directions_car_rounded,
        'vehicle_mismatch' => Icons.settings_input_component_rounded,
        'long_drive' => Icons.timer_rounded,
        'wind_dust' => Icons.air_rounded,
        'cliff_camp' => Icons.landscape_rounded,
        'permit_required' => Icons.badge_rounded,
        'sacred_site_rules' => Icons.mosque_rounded,
        _ => Icons.warning_amber_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final a = s.assessment;
    final title = s.t('Оценка рисков', 'Тәуекелді бағалау', 'Risk check');
    if (a == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              s.t('Поездка ещё не проверена. Откройте «Параметры поездки» и нажмите «Проверить поездку».',
                  'Сапар әлі тексерілмеген. «Сапар параметрлері» бөлімін ашып, «Сапарды тексеру» батырмасын басыңыз.',
                  'No trip checked yet. Open Trip settings and tap Check trip.'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final risk = a['risk'] as String;
    final display = s.assessmentDisplay ?? const {};
    final factors = ((display['factors'] as List?) ?? const []).cast<Map>();
    final mitigations = ((display['mitigations'] as List?) ?? const []).cast<Map>();
    final segments = ((a['segments'] as List?) ?? const []).cast<Map>();
    final missing = (a['missing'] as List?)?.cast<String>() ?? const [];
    final color = SafeTripTheme.riskColor(risk);
    final (level, sub, icon) = switch (risk) {
      'red' => (
          s.t('Высокий риск', 'Жоғары қауіп', 'High risk'),
          s.t('Не выезжайте, пока не устраните причины ниже.', 'Төмендегі себептерді жоймай жолға шықпаңыз.',
              'Do not set off until the causes below are fixed.'),
          Icons.gpp_bad_rounded
        ),
      'yellow' => (
          s.t('Осторожно', 'Абай болыңыз', 'Caution'),
          s.t('Поездка возможна, если выполнить рекомендации.', 'Ұсыныстарды орындасаңыз, сапар мүмкін.',
              'The trip is possible if you follow the advice.'),
          Icons.warning_rounded
        ),
      'green' => (
          s.t('Риск низкий', 'Қауіп төмен', 'Low risk'),
          s.t('Существенных рисков не найдено.', 'Елеулі қауіп табылмады.', 'No significant risks found.'),
          Icons.verified_user_rounded
        ),
      _ => (
          s.t('Мало данных', 'Дерек жеткіліксіз', 'Not enough data'),
          s.t('Заполните недостающее, чтобы оценить поездку.', 'Сапарды бағалау үшін жетіспейтінді толтырыңыз.',
              'Fill in what is missing to assess the trip.'),
          Icons.help_outline_rounded
        ),
    };
    var totalKm = 0.0, totalMin = 0.0;
    for (final seg in segments) {
      totalKm += (seg['distance_km'] as num).toDouble();
      totalMin += (seg['drive_min'] as num).toDouble();
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [color, Color.lerp(color, Colors.white, 0.25)!],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(26),
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 20, offset: const Offset(0, 8))],
            ),
            child: Row(children: [
              Icon(icon, color: Colors.white, size: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(level, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(sub, style: const TextStyle(color: Colors.white, fontSize: 14)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          if (segments.isNotEmpty)
            Section(children: [
              Row(children: [
                const TintIcon(Icons.route_rounded, color: SafeTripTheme.blue),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('${formatKm(totalKm, s.lang)} · ${formatMin(totalMin, s.lang)} ${s.t('за рулём', 'рульде', 'driving')}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
              ]),
              if (segments.length > 1)
                for (final seg in segments)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 52),
                    child: Text(
                        '${seg['id']}: ${formatKm((seg['distance_km'] as num).toDouble(), s.lang)}, '
                        '${formatMin((seg['drive_min'] as num).toDouble(), s.lang)}',
                        style: const TextStyle(color: SafeTripTheme.muted)),
                  ),
            ]),
          if (missing.isNotEmpty)
            Section(title: s.t('Не хватает данных', 'Деректер жетіспейді', 'Missing data'), children: [
              Text('${a['summary_${s.lang}'] ?? ''}'),
              const SizedBox(height: 8),
              for (final m in missing) Text('• $m', style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13)),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pushReplacementNamed(context, Routes.setup),
                child: Text(s.t('Открыть параметры', 'Параметрлерді ашу', 'Open settings')),
              ),
            ]),
          if (factors.isNotEmpty)
            Section(title: '${s.t('Причины', 'Себептер', 'Causes')} (${factors.length})', children: [
              for (var i = 0; i < factors.length; i++) ...[
                if (i > 0) const Divider(height: 18),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TintIcon(factorIcon('${factors[i]['code']}'),
                      color: factors[i]['code'] == 'sacred_site_rules' ? const Color(0xFF8E5CD9) : color, size: 36),
                  const SizedBox(width: 12),
                  Expanded(child: Text('${(factors[i]['text'] as Map)[s.lang]}', style: const TextStyle(height: 1.3))),
                ]),
              ],
            ]),
          if (mitigations.isNotEmpty)
            Section(title: s.t('Перед выездом', 'Жолға шығар алдында', 'Before you leave'), padding: const EdgeInsets.symmetric(vertical: 6), children: [
              for (var i = 0; i < mitigations.length; i++)
                CheckboxListTile(
                  value: _done.contains(i),
                  controlAffinity: ListTileControlAffinity.leading,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  onChanged: (v) => setState(() => v == true ? _done.add(i) : _done.remove(i)),
                  title: Text('${(mitigations[i]['text'] as Map)[s.lang]}',
                      style: TextStyle(
                          decoration: _done.contains(i) ? TextDecoration.lineThrough : null,
                          color: _done.contains(i) ? SafeTripTheme.muted : null)),
                ),
            ]),
          Text(
            '${(display['disclaimer'] as Map?)?[s.lang] ?? ''}',
            style: const TextStyle(fontStyle: FontStyle.italic, color: SafeTripTheme.muted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  shellTab.value = 2;
                  Navigator.popUntil(context, (r) => r.isFirst);
                },
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                label: Text(s.guideName),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => Navigator.pushNamed(context, Routes.tripMode),
                icon: const Icon(Icons.navigation_rounded),
                label: Text(s.t('В путь', 'Жолға', 'Go')),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
