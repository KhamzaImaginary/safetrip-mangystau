import 'package:flutter/material.dart';

import '../app_state.dart';
import '../settings/app_settings.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _c = <String, TextEditingController>{};
  String _mode = 'off';
  bool _autoSend = false, _autoDisarm = false, _serverWatch = true, _preferOnline = false;
  bool _loaded = false;
  String? _testResult;

  TextEditingController _ctl(String k) => _c.putIfAbsent(k, TextEditingController.new);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final st = AppScope.of(context).settings;
    _ctl('server').text = st.serverUrl;
    _ctl('relay').text = st.tgRelayUrl;
    _ctl('secret').text = st.tgSecret;
    _ctl('token').text = st.tgToken;
    _ctl('chat').text = st.tgChatId;
    _ctl('map').text = st.mapPath;
    _ctl('watch').text = st.watchUrl;
    _ctl('osrm').text = st.onlineRouterUrl;
    _ctl('content').text = st.contentUrl;
    _preferOnline = st.preferOnlineRouting;
    _mode = st.tgMode;
    _autoSend = st.autoSendTelegram;
    _autoDisarm = st.autoDisarmOnline;
    _serverWatch = st.useServerWatch;
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  AppSettings _collect(AppSettings old) => AppSettings(
        tgMode: _mode,
        tgRelayUrl: _ctl('relay').text.trim(),
        tgSecret: _ctl('secret').text.trim(),
        tgToken: _ctl('token').text.trim(),
        tgChatId: _ctl('chat').text.trim(),
        autoSendTelegram: _autoSend,
        autoDisarmOnline: _autoDisarm,
        mapPath: _ctl('map').text.trim(),
        useServerWatch: _serverWatch,
        watchUrl: _ctl('watch').text.trim(),
        engineMode: old.engineMode,
        onlineRouterUrl: _ctl('osrm').text.trim(),
        preferOnlineRouting: _preferOnline,
        contentUrl: _ctl('content').text.trim(),
        serverUrl: _ctl('server').text.trim(),
      );

  Widget _field(String key, String label, {String? help, bool obscure = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: _ctl(key),
          obscureText: obscure,
          decoration: InputDecoration(
            labelText: label,
            helperText: help,
            helperMaxLines: 4,
            fillColor: const Color(0xFFF2F2F7),
          ),
        ),
      );

  Widget _switch(String title, bool value, ValueChanged<bool> onChanged, {String? sub}) => SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        value: value,
        onChanged: onChanged,
        title: Text(title, style: const TextStyle(fontSize: 15)),
        subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 12)),
      );

  Future<void> _save(AppState s, {bool quiet = false}) async {
    await s.saveSettings(_collect(s.settings));
    if (!quiet && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('Сохранено', 'Сақталды', 'Saved'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final info = s.engineInfo;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('Настройки', 'Баптаулар', 'Settings'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Section(title: s.t('Язык', 'Тіл', 'Language'), children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'kk', label: Text('Қазақша')),
                ButtonSegment(value: 'ru', label: Text('Русский')),
                ButtonSegment(value: 'en', label: Text('English')),
              ],
              selected: {s.lang},
              onSelectionChanged: (v) => s.setLang(v.first),
            ),
          ]),
          Section(title: s.t('Движок в телефоне', 'Телефондағы қозғалтқыш', 'Engine on the phone'), children: [
            Row(children: [
              TintIcon(s.engineOnline ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
                  color: s.engineOnline ? SafeTripTheme.green : SafeTripTheme.amber),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  s.engineOnline
                      ? s.t('Работает без интернета: ${info?['edges']} участков дорог, ${info?['places']} мест.',
                          'Интернетсіз жұмыс істейді: ${info?['edges']} жол бөлігі, ${info?['places']} орын.',
                          'Works offline: ${info?['edges']} road segments, ${info?['places']} places.')
                      : (s.engineError ?? s.t('Загрузка данных…', 'Деректер жүктелуде…', 'Loading data…')),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text(
              s.t('Маршруты, риски, навигация и подсказки Гида ИИ считаются прямо на телефоне.',
                  'Бағыттар, тәуекелдер, навигация және Гид ЖИ кеңестері телефонның өзінде есептеледі.',
                  'Routes, risks, navigation and Guide AI suggestions are all computed on the phone.'),
              style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted),
            ),
          ]),
          Section(title: s.t('Сервер (необязательно)', 'Сервер (міндетті емес)', 'Server (optional)'), children: [
            _field('server', s.t('Адрес сервера SafeTrip', 'SafeTrip сервер мекенжайы', 'SafeTrip server address'),
                help: s.t('Нужен только для своих вопросов Гиду ИИ, обновления данных и серверного контроля SOS. Пример: http://192.168.1.20:8765',
                    'Тек Гид ЖИ-ге өз сұрақтарыңыз, деректерді жаңарту және SOS серверлік бақылауы үшін керек. Мысалы: http://192.168.1.20:8765',
                    'Only for your own questions to Guide AI, data updates and the server SOS watch. Example: http://192.168.1.20:8765')),
            Row(children: [
              FilledButton.tonal(
                onPressed: () async {
                  await _save(s, quiet: true);
                  await s.refreshServer();
                },
                child: Text(s.t('Сохранить и проверить', 'Сақтау және тексеру', 'Save & check')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  s.server == null
                      ? s.t('не указан', 'көрсетілмеген', 'not set')
                      : (s.serverOnline ? s.t('на связи', 'байланыста', 'connected') : s.t('недоступен', 'қолжетімсіз', 'not reachable')),
                  style: TextStyle(color: s.serverOnline ? SafeTripTheme.greenDark : SafeTripTheme.muted),
                ),
              ),
            ]),
          ]),
          Section(title: s.t('Маршруты', 'Бағыттар', 'Routing'), children: [
            Text(
              s.t('Встроенный офлайн-маршрутизатор: дороги OpenStreetMap, самый быстрый путь по скоростям покрытий из брифа.',
                  'Кірістірілген офлайн бағыттауыш: OpenStreetMap жолдары, бриф жылдамдықтары бойынша ең жылдам жол.',
                  'Built-in offline router: OpenStreetMap roads, fastest path by the brief\'s surface speeds.'),
              style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted),
            ),
            const SizedBox(height: 8),
            _field('osrm', s.t('Онлайн-маршрутизатор OSRM (необязательно)', 'OSRM онлайн бағыттауыш (міндетті емес)', 'Online OSRM router (optional)'),
                help: s.t('Свой сервер OSRM. Пусто — только офлайн.', 'Өз OSRM серверіңіз. Бос — тек офлайн.', 'Your own OSRM server. Empty = offline only.')),
            _switch(s.t('Использовать онлайн-маршрутизатор при наличии сети', 'Желі болса, онлайн бағыттауышты қолдану', 'Use the online router when connected'),
                _preferOnline, (v) => setState(() => _preferOnline = v)),
          ]),
          Section(title: s.t('Правила в святых местах', 'Киелі орындардағы ережелер', 'Sacred-site etiquette'), children: [
            _field('content', s.t('Адрес пакета правил', 'Ережелер пакетінің мекенжайы', 'Etiquette pack address'),
                help: '${s.t('Пусто', 'Бос', 'Empty')} = ${_contentDefault(s)}'),
          ]),
          Section(title: s.t('Telegram SOS (нужен интернет)', 'Telegram SOS (интернет керек)', 'Telegram SOS (needs internet)'), children: [
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'off', label: Text(s.t('Выкл', 'Өшір', 'Off'))),
                ButtonSegment(value: 'relay', label: Text(s.t('Через relay', 'Relay арқылы', 'Relay'))),
                ButtonSegment(value: 'direct', label: Text(s.t('Напрямую', 'Тікелей', 'Direct'))),
              ],
              selected: {_mode},
              onSelectionChanged: (v) => setState(() => _mode = v.first),
            ),
            const SizedBox(height: 10),
            if (_mode == 'relay') ...[
              _field('relay', s.t('Адрес relay', 'Relay мекенжайы', 'Relay URL'),
                  help: s.t('Ваш Cloudflare Worker (relay/telegram-relay-worker.js). Токен бота хранится там, не в приложении.',
                      'Сіздің Cloudflare Worker (relay/telegram-relay-worker.js). Бот токені қосымшада емес, сонда сақталады.',
                      'Your Cloudflare Worker (relay/telegram-relay-worker.js). The bot token stays there, not in the app.')),
              _field('secret', s.t('Секрет relay', 'Relay құпиясы', 'Relay secret'), obscure: true),
            ],
            if (_mode == 'direct') ...[
              _field('token', s.t('Токен бота от @BotFather', '@BotFather бот токені', 'Bot token from @BotFather'),
                  obscure: true,
                  help: s.t('Токен можно извлечь из приложения — используйте отдельного бота.',
                      'Токенді қосымшадан алуға болады — бөлек бот қолданыңыз.', 'Anyone with the app could extract it: use a throwaway bot.')),
              _field('chat', s.t('ID чата SOS-группы (например -1001234567890)', 'SOS тобының чат ID (мысалы -1001234567890)',
                  'Chat id of the SOS group (e.g. -1001234567890)')),
            ],
            _switch(s.t('Отправлять SOS сам, когда вышло контрольное время', 'Бақылау уақыты өткенде SOS-ты өзі жіберу',
                    'Send the SOS by itself when the control time passes'), _autoSend, (v) => setState(() => _autoSend = v),
                sub: s.t('Ждёт любой интернет и повторяет попытки.', 'Кез келген интернетті күтіп, қайталайды.',
                    'Waits for any internet and retries.')),
            _switch(s.t('Серверный контроль: сервер отправит SOS, если я не отмечусь', 'Серверлік бақылау: белгі бермесем, сервер SOS жібереді',
                    'Server watch: the server sends the SOS if I do not check in'), _serverWatch, (v) => setState(() => _serverWatch = v),
                sub: s.t('Включается при старте таймера (нужен интернет в этот момент).', 'Таймер қосылғанда іске қосылады (сол сәтте интернет керек).',
                    'Registered when you arm the timer (needs internet then).')),
            if (_serverWatch)
              _field('watch', s.t('Сервер для контроля', 'Бақылау сервері', 'Server for the watch'),
                  help: s.t('Пусто — relay (Cloudflare Worker) или сервер SafeTrip.', 'Бос — relay (Cloudflare Worker) немесе SafeTrip сервері.',
                      'Empty = the relay (Cloudflare Worker) or the SafeTrip server.')),
            _switch(s.t('Интернет появился = я вернулся (выключает таймер)', 'Интернет пайда болды = мен оралдым (таймерді өшіреді)',
                'Internet reachable counts as being back (disarms)'), _autoDisarm, (v) => setState(() => _autoDisarm = v)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(onPressed: () => _save(s), child: Text(s.t('Сохранить', 'Сақтау', 'Save'))),
              OutlinedButton(
                onPressed: () async {
                  await _save(s, quiet: true);
                  final r = await s.telegramTest();
                  if (mounted) setState(() => _testResult = r);
                },
                child: Text(s.t('Тестовое сообщение', 'Сынақ хабарлама', 'Send a test message')),
              ),
            ]),
            if (_testResult != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_testResult!)),
          ]),
          Section(title: s.t('Карта', 'Карта', 'Map'), children: [
            _field('map', s.t('Растровый файл .mbtiles (необязательно)', 'Растрлық .mbtiles файлы (міндетті емес)', 'Raster .mbtiles file (optional)'),
                help: '${s.t('Сейчас', 'Қазір', 'In use')}: ${s.mbtilesPath ?? s.t('встроенная карта', 'кірістірілген карта', 'built-in map')}'),
            FilledButton.tonal(onPressed: () => _save(s), child: Text(s.t('Сохранить', 'Сақтау', 'Save'))),
          ]),
          Section(title: s.t('О приложении', 'Қосымша туралы', 'About'), children: [
            Text(s.t(
                'SafeTrip Mangystau. Оценка основана на собранных данных; фактическая обстановка на маршруте может измениться. Покрытия дорог частично выведены; заправки и вода не проверены на месте. Пример T-001 — учебные данные.',
                'SafeTrip Mangystau. Бағалау жиналған деректерге негізделген; маршруттағы нақты жағдай өзгеруі мүмкін. Жол жабындары ішінара болжанған; ЖҚС пен су орнында тексерілмеген. T-001 мысалы — оқу деректері.',
                'SafeTrip Mangystau. Assessments are based on collected data; actual conditions on the route may have changed. Road surfaces are partly inferred; fuel and water points are not verified on site. Example T-001 is training data.')),
            const SizedBox(height: 10),
            Text(s.t('Данные и открытые компоненты', 'Деректер және ашық компоненттер', 'Data and open-source parts'),
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text(
              '• Map data © OpenStreetMap contributors, ODbL 1.0 (openstreetmap.org/copyright); extract by Geofabrik\n'
              '• Weather forecast: Open-Meteo.com, CC BY 4.0\n'
              '• Flutter, Dart (BSD-3-Clause); flutter_map (BSD-3-Clause); latlong2 (Apache-2.0); geolocator (MIT); '
              'sqflite (BSD-2-Clause); http, path, path_provider, crypto (BSD-3-Clause); flutter_launcher_icons (MIT)\n'
              '• Sunrise/sunset: NOAA solar calculator equations (public domain)',
              style: TextStyle(fontSize: 12, color: SafeTripTheme.muted),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => showLicensePage(context: context, applicationName: 'SafeTrip Mangystau'),
              child: Text(s.t('Лицензии', 'Лицензиялар', 'Licences')),
            ),
          ]),
        ],
      ),
    );
  }

  static String _contentDefault(AppState s) {
    final url = s.settings.contentSource(remoteEngineUrl: s.remoteEngineUrl);
    return url.isEmpty ? s.t('не задан — укажите адрес', 'көрсетілмеген — мекенжай енгізіңіз', 'none set - fill this in') : url;
  }
}
