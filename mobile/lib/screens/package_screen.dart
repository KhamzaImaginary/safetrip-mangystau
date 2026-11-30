import 'package:flutter/material.dart';

import '../app_state.dart';
import '../theme.dart';

/// Offline data. The map, roads, places and rules are built into the app and work offline from
/// the first start; when a SafeTrip server is set, a newer package can be downloaded from it
/// (SHA-256 checked).
class PackageScreen extends StatefulWidget {
  const PackageScreen({super.key});

  @override
  State<PackageScreen> createState() => _PackageScreenState();
}

class _PackageScreenState extends State<PackageScreen> {
  Future<Map<String, dynamic>>? _manifest;
  bool _busy = false;
  double? _progress;
  String _current = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sv = AppScope.of(context).server;
    _manifest ??= sv?.packageManifest();
  }

  String _mb(num b) => '${(b / 1e6).toStringAsFixed(1)} MB';

  Future<void> _download() async {
    final s = AppScope.of(context);
    setState(() {
      _busy = true;
      _progress = 0;
    });
    final err = await s.downloadPackage((done, total, path) {
      if (mounted) {
        setState(() {
          _progress = total == 0 ? null : done / total;
          _current = path;
        });
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err ?? s.t('Пакет загружен', 'Пакет жүктелді', 'Package downloaded'))));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final local = s.package;
    final info = s.engineInfo;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('Офлайн-данные', 'Офлайн деректер', 'Offline data'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Section(title: s.t('Встроено в приложение', 'Қосымшаға кірістірілген', 'Built into the app'), children: [
            Row(children: [
              const TintIcon(Icons.offline_pin_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(info == null
                    ? s.t('Загрузка…', 'Жүктелуде…', 'Loading…')
                    : s.t('${info['edges']} участков дорог, ${info['places']} мест. Данные на ${info['source_date']}.',
                        '${info['edges']} жол бөлігі, ${info['places']} орын. Деректер ${info['source_date']} бойынша.',
                        '${info['edges']} road segments, ${info['places']} places. Data as of ${info['source_date']}.')),
              ),
            ]),
            const SizedBox(height: 8),
            Text('${info?['source'] ?? ''}', style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted)),
          ]),
          Section(title: s.t('На телефоне', 'Телефонда', 'On this phone'), children: [
            Text(local == null
                ? s.t('Дополнительных пакетов нет.', 'Қосымша пакеттер жоқ.', 'No extra package downloaded.')
                : s.t('${local.files.length} файлов, ${_mb(local.totalBytes)}, данные на ${local.manifest['data_vintage'] ?? '?'}',
                    '${local.files.length} файл, ${_mb(local.totalBytes)}, деректер ${local.manifest['data_vintage'] ?? '?'}',
                    '${local.files.length} files, ${_mb(local.totalBytes)}, data date ${local.manifest['data_vintage'] ?? '?'}')),
            if (s.packageStatus != null) Text(s.packageStatus!, style: const TextStyle(color: SafeTripTheme.muted)),
          ]),
          Section(title: s.t('Обновление с сервера', 'Серверден жаңарту', 'Update from the server'), children: [
            if (_manifest == null)
              Text(s.t('Сервер не указан (Ещё → Настройки). Без него всё работает на встроенных данных.',
                  'Сервер көрсетілмеген (Тағы → Баптаулар). Онсыз бәрі кірістірілген деректермен жұмыс істейді.',
                  'No server set (More → Settings). Everything works on the built-in data without it.'))
            else
              FutureBuilder<Map<String, dynamic>>(
                future: _manifest,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()));
                  }
                  if (snap.hasError) {
                    return Text(s.t('Сервер недоступен: ${snap.error}', 'Сервер қолжетімсіз: ${snap.error}',
                        'Server not reachable: ${snap.error}'));
                  }
                  final m = snap.data!;
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('${s.t('Данные на сервере', 'Сервердегі деректер', 'Data on the server')}: ${m['data_vintage'] ?? '?'} · '
                        '${_mb(m['total_bytes'] as num)}'),
                    const SizedBox(height: 6),
                    Text('${(m['disclaimer'] as Map?)?[s.lang] ?? ''}',
                        style: const TextStyle(fontStyle: FontStyle.italic, color: SafeTripTheme.muted, fontSize: 13)),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: _busy ? null : _download,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(_busy ? s.t('Загружаем…', 'Жүктелуде…', 'Downloading…') : s.t('Загрузить', 'Жүктеу', 'Download')),
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: _progress),
                      Text(_current, style: const TextStyle(fontSize: 11, color: SafeTripTheme.muted)),
                    ],
                  ]);
                },
              ),
          ]),
        ],
      ),
    );
  }
}
