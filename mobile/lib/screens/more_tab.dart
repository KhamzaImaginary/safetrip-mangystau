import 'package:flutter/material.dart';

import '../app_state.dart';
import '../main.dart';
import '../theme.dart';

/// Everything else: trip parameters, risk results, offline package, sacred-site etiquette pack,
/// settings and about.
class MoreTab extends StatelessWidget {
  const MoreTab({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final pack = s.sacredPack;
    Widget tile(IconData icon, String title, String sub, VoidCallback onTap, {Color? color}) => Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            leading: TintIcon(icon, color: color ?? SafeTripTheme.green),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(sub, style: const TextStyle(color: SafeTripTheme.muted)),
            trailing: const Icon(Icons.chevron_right_rounded, color: SafeTripTheme.muted),
            onTap: onTap,
          ),
        );
    String riskName(String? r) => switch (r) {
          'red' => s.t('Высокий риск', 'Жоғары қауіп', 'High risk'),
          'yellow' => s.t('Осторожно', 'Абай болыңыз', 'Caution'),
          'green' => s.t('Риск низкий', 'Қауіп төмен', 'Low risk'),
          _ => s.t('Мало данных', 'Дерек жеткіліксіз', 'Not enough data'),
        };
    return Scaffold(
      appBar: AppBar(title: Text(s.t('Ещё', 'Тағы', 'More'))),
      body: ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.asset('assets/logo.png', width: 64, height: 64)),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('SafeTrip Mangystau', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  Text(
                    s.engineOnline
                        ? s.t('Работает без интернета', 'Интернетсіз жұмыс істейді', 'Works without internet')
                        : (s.engineStarting
                            ? s.t('Загружаем данные…', 'Деректер жүктелуде…', 'Loading data…')
                            : s.t('Данные не загрузились', 'Деректер жүктелмеді', 'Data failed to load')),
                    style: TextStyle(color: s.engineOnline ? SafeTripTheme.greenDark : SafeTripTheme.danger),
                  ),
                ]),
              ),
            ]),
          ),
        ),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'kk', label: Text('Қазақша')),
            ButtonSegment(value: 'ru', label: Text('Русский')),
            ButtonSegment(value: 'en', label: Text('English')),
          ],
          selected: {s.lang},
          onSelectionChanged: (v) => s.setLang(v.first),
        ),
        const SizedBox(height: 8),
        tile(Icons.tune, s.t('Параметры поездки', 'Сапар параметрлері', 'Trip parameters'),
            s.t('Машина, топливо, группа, вода, погода', 'Көлік, жанармай, топ, су, ауа райы', 'Vehicle, fuel, group, water, weather'),
            () => Navigator.pushNamed(context, Routes.setup)),
        tile(Icons.health_and_safety_outlined, s.t('Оценка рисков', 'Тәуекелді бағалау', 'Risk results'),
            s.assessment == null
                ? s.t('Поездка ещё не проверена', 'Сапар әлі тексерілмеген', 'No trip checked yet')
                : riskName(s.assessment!['risk'] as String?),
            () => Navigator.pushNamed(context, Routes.results), color: SafeTripTheme.riskColor(s.assessment?['risk'] as String?)),
        tile(
          Icons.mosque,
          s.t('Правила в святых местах', 'Киелі орындардағы ережелер', 'Sacred-site etiquette'),
          pack == null
              ? s.t('Не загружены - нужен интернет один раз', 'Жүктелмеген - бір рет интернет керек', 'Not downloaded - needs internet once')
              : '${pack.places.length} ${s.t('мест', 'орын', 'sites')} · ${pack.sourceDate}',
          () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EtiquetteScreen())),
          color: const Color(0xFF7B1FA2),
        ),
        tile(Icons.download_for_offline_outlined, s.t('Офлайн-данные', 'Офлайн деректер', 'Offline data'),
            s.t('Карта, дороги, места', 'Карта, жолдар, орындар', 'Map, roads, places'),
            () => Navigator.pushNamed(context, Routes.package)),
        tile(Icons.settings_outlined, s.t('Настройки', 'Баптаулар', 'Settings'),
            s.t('Язык, Telegram SOS, сервер', 'Тіл, Telegram SOS, сервер', 'Language, Telegram SOS, server'),
            () => Navigator.pushNamed(context, Routes.settings)),
      ]),
    );
  }
}

/// The downloaded etiquette pack: general rules, per-site rules and the sources they came from.
class EtiquetteScreen extends StatelessWidget {
  const EtiquetteScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final pack = s.sacredPack;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('Правила в святых местах', 'Киелі орындардағы ережелер', 'Sacred-site etiquette'))),
      body: pack == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_download_outlined, size: 56, color: Colors.black26),
                  const SizedBox(height: 12),
                  Text(
                    s.t('Подключитесь к интернету и загрузите правила — потом они работают офлайн, и Гид ИИ сможет отвечать по ним.',
                        'Интернетке қосылып, ережелерді жүктеңіз — кейін олар офлайн жұмыс істейді, Гид ЖИ солар бойынша жауап береді.',
                        'Connect to the internet and download the rules - then they work offline and Guide AI can answer from them.'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () async {
                      final err = await s.downloadPack();
                      if (context.mounted && err != null) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                      }
                    },
                    icon: const Icon(Icons.download),
                    label: Text(s.t('Загрузить', 'Жүктеу', 'Download')),
                  ),
                ]),
              ),
            )
          : ListView(padding: const EdgeInsets.all(12), children: [
              Text(pack.note(s.lang), style: const TextStyle(fontStyle: FontStyle.italic)),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.t('Везде', 'Барлық жерде', 'Everywhere'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    for (final g in pack.general)
                      Padding(padding: const EdgeInsets.only(top: 8), child: Text('• ${g[s.lang]}')),
                  ]),
                ),
              ),
              for (final p in pack.places)
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.mosque, color: Color(0xFF7B1FA2)),
                    title: Text('${((p['names'] as Map)[s.lang] as List).first}'),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [Text('${((p['fields'] as Map)['rules'] as Map)[s.lang]}')],
                  ),
                ),
              const SizedBox(height: 8),
              Text(s.t('Источники', 'Дереккөздер', 'Sources'), style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final src in pack.sources) Text('${src['title']} - ${src['url']}', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => s.downloadPack(),
                icon: const Icon(Icons.refresh),
                label: Text(s.t('Обновить (нужен интернет)', 'Жаңарту (интернет керек)', 'Update (needs internet)')),
              ),
            ]),
    );
  }
}
