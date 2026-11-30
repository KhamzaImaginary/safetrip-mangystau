import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../theme.dart';
import '../time_util.dart';

/// SOS composer + dead-man's switch + delivery.
///
/// Delivery channels:
///  * copy the 160-character text into SMS / call 112 yourself (always available);
///  * Telegram (temporary channel, needs some internet): "Send via Telegram", or by itself
///    when the control time passes if "auto-send" is on in Settings. Without a connection
///    the SOS is queued and re-sent as soon as the internet check succeeds;
///  * server watch: when arming, the control time is also registered on the server,
///    which sends the SOS to Telegram itself if you do not check in (works with no signal).
/// The SOS text itself stays in Latin letters (SMS-safe, 160 characters) in every language.
class SosScreen extends StatefulWidget {
  const SosScreen({super.key});

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> {
  final _desc = TextEditingController();
  final _water = TextEditingController();
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  DateTime _returnBy = nowAktau().add(const Duration(hours: 8)).copyWith(second: 0, millisecond: 0, microsecond: 0);
  Map<String, dynamic>? _draft;
  bool _sending = false;

  @override
  void dispose() {
    for (final c in [_desc, _water, _lat, _lon]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _num(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.'));

  /// Watchdog / composer messages in the app language.
  String _tr(AppState s, String m) => switch (m) {
        'already armed' => s.t('Контроль уже включён', 'Бақылау қосулы тұр', 'Already armed'),
        'control time must be in the future' => s.t('Контрольное время должно быть в будущем',
            'Бақылау уақыты болашақта болуы керек', 'The control time must be in the future'),
        'nothing to check in' => s.t('Нечего отменять — контроль не включён', 'Тоқтататын ештеңе жоқ — бақылау қосылмаған',
            'Nothing to check in - the timer is not armed'),
        'compose the SOS text first' => s.t('Сначала составьте текст SOS', 'Алдымен SOS мәтінін құрыңыз', 'Compose the SOS text first'),
        'only a prepared SOS can be marked as sent' => s.t('Отметить отправленным можно только подготовленный SOS',
            'Тек дайындалған SOS-ты жіберілді деп белгілеуге болады', 'Only a prepared SOS can be marked as sent'),
        'nothing to cancel' => s.t('Нечего отменять', 'Тоқтататын ештеңе жоқ', 'Nothing to cancel'),
        'coordinates' => s.t('координаты', 'координаттар', 'coordinates'),
        'people' => s.t('число людей', 'адам саны', 'number of people'),
        'vehicles' => s.t('число машин', 'көлік саны', 'number of vehicles'),
        'water_left_l' => s.t('остаток воды', 'қалған су', 'water left'),
        'description' => s.t('что случилось', 'не болды', 'what happened'),
        _ => m,
      };

  void _say(AppState s, String? msg) {
    if (msg != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_tr(s, msg))));
  }

  String _stateLabel(AppState s, String state, String? reason) => switch (state) {
        'armed' => s.t('Контроль включён', 'Бақылау қосулы', 'Timer armed'),
        'prepared' => reason == 'control_time_passed'
            ? s.t('Время вышло — SOS подготовлен', 'Уақыт өтті — SOS дайын', 'Time is up - SOS prepared')
            : s.t('SOS подготовлен', 'SOS дайын', 'SOS prepared'),
        'sent' => s.t('SOS отправлен', 'SOS жіберілді', 'SOS sent'),
        'cancelled' => s.t('Всё в порядке', 'Бәрі жақсы', 'All clear'),
        _ => s.t('Контроль не включён', 'Бақылау қосылмаған', 'Timer not armed'),
      };

  Future<void> _pickReturn(AppState s) async {
    final d = await showDatePicker(
      context: context,
      initialDate: _returnBy,
      firstDate: DateTime(_returnBy.year - 1),
      lastDate: DateTime(_returnBy.year + 1),
      helpText: s.t('Дата возвращения', 'Оралу күні', 'Return date'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _returnBy.hour, minute: _returnBy.minute),
      helpText: s.t('Время возвращения', 'Оралу уақыты', 'Return time'),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    setState(() => _returnBy = DateTime.utc(d.year, d.month, d.day, t.hour, t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final st = s.sos.s;
    final prepared = st.state == 'prepared' ? st.text : null;
    final fix = s.freshFix;
    final d = s.lastDelivery;
    final hot = st.state == 'armed' || st.state == 'prepared';
    final stateColor = st.state == 'prepared' ? SafeTripTheme.danger : (st.state == 'armed' ? SafeTripTheme.amber : SafeTripTheme.green);
    return Scaffold(
      appBar: AppBar(title: const Text('SOS')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          // status
          Section(children: [
            Row(children: [
              TintIcon(hot ? Icons.timer_rounded : Icons.verified_user_rounded, color: stateColor, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_stateLabel(s, st.state, st.reason), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (st.returnBy != null && hot)
                    Text('${s.t('Контрольное время', 'Бақылау уақыты', 'Control time')}: ${ddmmHhmm(parseAktau(st.returnBy!))}',
                        style: const TextStyle(color: SafeTripTheme.muted)),
                ]),
              ),
            ]),
            if (s.serverWatchStatus != null) ...[
              const SizedBox(height: 8),
              Text(s.serverWatchStatus!, style: const TextStyle(fontSize: 13, color: SafeTripTheme.muted)),
            ],
            if (s.outbox != null) ...[
              const SizedBox(height: 8),
              Text(
                s.t('Ждём связь: SOS в очереди с ${s.outbox!['queued_at']}, отправим автоматически.',
                    'Байланыс күтілуде: SOS ${s.outbox!['queued_at']} бастап кезекте, автоматты түрде жіберіледі.',
                    'Waiting for a connection: SOS queued at ${s.outbox!['queued_at']}, sent automatically.'),
                style: const TextStyle(color: SafeTripTheme.danger),
              ),
            ],
            if (d != null) ...[
              const SizedBox(height: 8),
              Text(
                d.ok
                    ? '${s.t('Telegram: доставлено', 'Telegram: жеткізілді', 'Telegram: delivered')} (${d.mode}'
                        '${d.locationSent ? ', ${s.t('с геометкой', 'геобелгімен', 'with location pin')}' : ''})'
                    : '${s.t('Telegram: не доставлено', 'Telegram: жеткізілмеді', 'Telegram: not delivered')} - ${d.error}',
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ]),
          if (prepared != null)
            Section(title: s.t('Готово к отправке', 'Жіберуге дайын', 'Ready to send'), children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFFFF0EF), borderRadius: BorderRadius.circular(14)),
                child: SelectableText(prepared, style: const TextStyle(fontFamily: 'monospace')),
              ),
              const SizedBox(height: 4),
              Text('${prepared.length}/160 ${s.t('символов', 'таңба', 'characters')}',
                  style: const TextStyle(color: SafeTripTheme.muted, fontSize: 12)),
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: SafeTripTheme.danger),
                onPressed: _sending || s.telegram == null
                    ? null
                    : () async {
                        setState(() => _sending = true);
                        final msg = await s.sendPreparedViaTelegram();
                        if (mounted) setState(() => _sending = false);
                        _say(s, msg);
                      },
                icon: const Icon(Icons.send_rounded),
                label: Text(_sending ? s.t('Отправляем…', 'Жіберілуде…', 'Sending…') : s.t('Отправить в Telegram', 'Telegram-ға жіберу', 'Send via Telegram')),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: prepared));
                      _say(s, s.t('Скопировано. Вставьте в SMS, когда будет сеть.', 'Көшірілді. Желі болғанда SMS-ке қойыңыз.',
                          'Copied. Paste it into an SMS when you have signal.'));
                    },
                    icon: const Icon(Icons.sms_rounded),
                    label: Text(s.t('Для SMS', 'SMS үшін', 'Copy for SMS')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async => _say(s, await s.markSent()),
                    child: Text(s.t('Отправил сам', 'Өзім жібердім', 'I sent it')),
                  ),
                ),
              ]),
              TextButton(
                onPressed: () async => _say(s, await s.cancelSos()),
                child: Text(s.t('Ложная тревога', 'Жалған дабыл', 'False alarm')),
              ),
              if (s.telegram == null)
                Text(s.t('Telegram не настроен: Ещё → Настройки → Telegram.', 'Telegram бапталмаған: Тағы → Баптаулар → Telegram.',
                    'Telegram is not set up: More → Settings → Telegram.'),
                    style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted)),
            ]),
          // dead-man's switch
          Section(title: s.t('1. Контрольное время', '1. Бақылау уақыты', '1. Control time'), children: [
            Text(
              s.t('Если вы не отметитесь до этого времени, приложение подготовит SOS и отправит его (если включено).',
                  'Осы уақытқа дейін белгі бермесеңіз, қосымша SOS дайындап, жібереді (қосулы болса).',
                  'If you do not check in by this time, the app prepares the SOS and sends it (if enabled).'),
              style: const TextStyle(color: SafeTripTheme.muted, fontSize: 13),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: st.state == 'armed' ? null : () => _pickReturn(s),
              icon: const Icon(Icons.event_rounded),
              label: Text(ddmmHhmm(_returnBy)),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final h in const [4, 8, 12, 24])
                ActionChip(
                  backgroundColor: const Color(0xFFF2F2F7),
                  label: Text('+$h ${s.t('ч', 'сағ', 'h')}'),
                  onPressed: st.state == 'armed'
                      ? null
                      : () => setState(() =>
                          _returnBy = nowAktau().add(Duration(hours: h)).copyWith(second: 0, millisecond: 0, microsecond: 0)),
                ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: st.state == 'armed' ? null : () async => _say(s, await s.armSos(isoAktau(_returnBy))),
                  child: Text(s.t('Включить', 'Қосу', 'Arm')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: hot ? () async => _say(s, await s.checkIn()) : null,
                  child: Text(s.t('Я в порядке', 'Менде бәрі жақсы', "I'm OK")),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text(
              s.settings.useServerWatch
                  ? s.t('Включайте, пока есть интернет: тогда время отслеживает и сервер.',
                      'Интернет барда қосыңыз: сонда уақытты сервер де қадағалайды.',
                      'Arm while you still have internet: the server then watches the time too.')
                  : s.t('Время отслеживает только телефон (серверный контроль выключен в настройках).',
                      'Уақытты тек телефон қадағалайды (серверлік бақылау баптауларда өшірулі).',
                      'Only this phone watches the time (server watch is off in Settings).'),
              style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted),
            ),
          ]),
          // compose
          Section(title: s.t('2. Составить SOS', '2. SOS құру', '2. Compose SOS'), children: [
            TextField(
              controller: _desc,
              decoration: InputDecoration(
                labelText: s.t('Что случилось (латиницей или как удобно)', 'Не болды', 'What happened'),
                fillColor: const Color(0xFFF2F2F7),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _water,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: s.t('Осталось воды, л', 'Қалған су, л', 'Water left, L'),
                fillColor: const Color(0xFFF2F2F7),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Icon(fix != null ? Icons.gps_fixed_rounded : Icons.gps_not_fixed_rounded,
                  size: 18, color: fix != null ? SafeTripTheme.green : SafeTripTheme.amber),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  fix != null
                      ? 'GPS ${fix.lat.toStringAsFixed(5)}, ${fix.lon.toStringAsFixed(5)} (±${fix.accuracyM.round()} ${s.t('м', 'м', 'm')})'
                      : s.t('Примерно: около ${s.nodeLabel(s.currentNode)}. Включите GPS для точных координат.',
                          'Шамамен: ${s.nodeLabel(s.currentNode)} маңы. Дәл координат үшін GPS қосыңыз.',
                          'Approximate: near ${s.nodeLabel(s.currentNode)}. Turn on GPS for exact coordinates.'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ]),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(s.t('Ввести координаты вручную', 'Координаттарды қолмен енгізу', 'Enter coordinates by hand'),
                  style: const TextStyle(fontSize: 14)),
              children: [
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _lat,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      decoration: InputDecoration(labelText: s.t('Широта', 'Ендік', 'Latitude'), fillColor: const Color(0xFFF2F2F7)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _lon,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      decoration: InputDecoration(labelText: s.t('Долгота', 'Бойлық', 'Longitude'), fillColor: const Color(0xFFF2F2F7)),
                    ),
                  ),
                ]),
              ],
            ),
            FilledButton.tonal(
              onPressed: () => setState(() {
                _draft = s.draftSos(
                  description: _desc.text,
                  waterLeftL: _num(_water),
                  lat: _num(_lat),
                  lon: _num(_lon),
                );
              }),
              child: Text(s.t('Составить', 'Құру', 'Compose')),
            ),
            if (_draft != null && _draft!['status'] == 'needs_input')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    '${s.t('Нужно указать', 'Көрсету керек', 'Needed')}: ${(_draft!['missing'] as List).map((m) => _tr(s, '$m')).join(', ')}',
                    style: const TextStyle(color: SafeTripTheme.danger)),
              ),
            if (_draft != null && _draft!['status'] == 'prepared') ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFF2F2F7), borderRadius: BorderRadius.circular(14)),
                child: SelectableText('${_draft!['text']}', style: const TextStyle(fontFamily: 'monospace')),
              ),
              Text('${_draft!['length']}/160 ${s.t('символов', 'таңба', 'characters')}',
                  style: const TextStyle(color: SafeTripTheme.muted, fontSize: 12)),
              const SizedBox(height: 8),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: SafeTripTheme.danger),
                onPressed: () async => _say(s, await s.prepareSos(_draft!['text'] as String)),
                child: Text(s.t('Подготовить к отправке', 'Жіберуге дайындау', 'Prepare for sending')),
              ),
            ],
          ]),
          Text(
            s.t('Telegram — временный канал и требует интернета. Он не заменяет 112: звоните 112 (бесплатно, работает в любой сети), когда есть сигнал.',
                'Telegram — уақытша арна, интернет керек. Ол 112-ні алмастырмайды: сигнал болса, 112-ге қоңырау шалыңыз (тегін, кез келген желіде).',
                'Telegram is a temporary channel and needs internet. It does not replace 112: call 112 (free, any network) whenever you have signal.'),
            style: const TextStyle(fontStyle: FontStyle.italic, color: SafeTripTheme.muted, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
