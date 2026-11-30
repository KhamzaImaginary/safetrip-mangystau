import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/guide_ai.dart';
import '../theme.dart';
import '../widgets/guide_avatar.dart';

/// Guide AI / Гид ИИ / Гид ЖИ - the travel companion.
///
/// Offline (the normal case on the road) you pick from suggested questions; each answer is
/// computed on the phone from the trip, the engine's numbers and the local database, with
/// citations, and says what is missing instead of guessing. Typing a free question is enabled
/// only while a SafeTrip server is reachable.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
        }
      });

  void _chip(GuideChip c) {
    AppScope.of(context).askChip(c);
    _toBottom();
  }

  Future<void> _send() async {
    final q = _input.text.trim();
    if (q.isEmpty) return;
    _input.clear();
    final f = AppScope.of(context).ask(q);
    _toBottom();
    await f;
    _toBottom();
  }

  String _refTitle(AppState s, String ref) {
    if (ref.startsWith('kb:place:')) return s.t('Запись в базе', 'Базадағы жазба', 'Database record');
    return s.t('Расчёт приложения', 'Қосымша есебі', 'App calculation');
  }

  Future<void> _openRef(String citation) async {
    final s = AppScope.of(context);
    Map<String, dynamic>? found;
    try {
      found = await s.openRef(citation);
    } catch (_) {}
    if (!mounted) return;
    final r = found;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_refTitle(s, citation), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            Text(citation, style: const TextStyle(color: SafeTripTheme.muted, fontSize: 12)),
            const SizedBox(height: 12),
            if (r == null)
              Text(s.t('Не найдено', 'Табылмады', 'Not found'))
            else if (r['value'] is Map && (r['value'] as Map)[s.lang] != null)
              Text('${(r['value'] as Map)[s.lang] is List ? ((r['value'] as Map)[s.lang] as List).join(', ') : (r['value'] as Map)[s.lang]}')
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFF2F2F7), borderRadius: BorderRadius.circular(14)),
                child: Text(const JsonEncoder.withIndent('  ').convert(r),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
            if (r != null && r['source'] != null) ...[
              const SizedBox(height: 10),
              Text('${s.t('Источник', 'Дереккөз', 'Source')}: ${r['source']}${r['source_date'] != null ? ' (${r['source_date']})' : ''}',
                  style: const TextStyle(color: SafeTripTheme.muted, fontSize: 12)),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final chips = s.guideChips();
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(children: [
          const GuideAvatar(size: 38),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.guideName),
              Row(children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: s.canType ? SafeTripTheme.green : SafeTripTheme.amber,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    s.canType
                        ? s.t('онлайн · можно писать вопросы', 'онлайн · сұрақ жазуға болады', 'online · you can type questions')
                        : s.t('офлайн · выберите вопрос', 'офлайн · сұрақты таңдаңыз', 'offline · pick a question'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted, fontWeight: FontWeight.w400),
                  ),
                ),
              ]),
            ]),
          ),
        ]),
        actions: [
          if (s.chat.isNotEmpty)
            IconButton(
              tooltip: s.t('Очистить', 'Тазалау', 'Clear'),
              onPressed: () => setState(s.chat.clear),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            children: [
              _Bubble(
                mine: false,
                child: Text(s.t(
                    'Привет! Я Гид ИИ. Без интернета выберите вопрос ниже — я посчитаю ответ на телефоне по вашей поездке и базе и покажу источники. Если данных нет, я так и скажу.',
                    'Сәлем! Мен Гид ЖИ. Интернетсіз төмендегі сұрақты таңдаңыз — жауапты телефонда сапарыңыз бен база бойынша есептеп, дереккөздерді көрсетемін. Дерек болмаса, солай айтамын.',
                    "Hi! I'm Guide AI. Without internet, pick a question below - I work out the answer on your phone from your trip and the database, and show my sources. If the data is not there, I say so.")),
              ),
              for (final t in s.chat) ...[
                _Bubble(mine: true, child: Text(t.question, style: const TextStyle(color: Colors.white))),
                if (t.error != null) _Bubble(mine: false, warn: true, child: Text(t.error!)),
                if (t.answer == null && t.error == null)
                  const _Bubble(mine: false, child: SizedBox(width: 40, child: LinearProgressIndicator())),
                if (t.answer != null) _AnswerBubble(answer: t.answer!, onCitation: _openRef, s: s),
              ],
            ],
          ),
        ),
        // suggested questions + (online only) the text field
        Container(
          padding: EdgeInsets.only(bottom: bottomPad + 8, top: 8),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [BoxShadow(color: Color(0x12000000), blurRadius: 16, offset: Offset(0, -4))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (chips.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(s.t('Загружаем данные…', 'Деректер жүктелуде…', 'Loading data…'),
                    style: const TextStyle(color: SafeTripTheme.muted)),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 132),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final c in chips)
                      ActionChip(
                        backgroundColor: const Color(0xFFF2F2F7),
                        label: Text(c.label[s.lang] ?? c.label['en']!),
                        onPressed: () => _chip(c),
                      ),
                  ]),
                ),
              ),
            if (s.canType)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      onSubmitted: (_) => _send(),
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        fillColor: const Color(0xFFF2F2F7),
                        hintText: s.t('Свой вопрос (нужен интернет)', 'Өз сұрағыңыз (интернет керек)', 'Your own question (needs internet)'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(onPressed: _send, icon: const Icon(Icons.arrow_upward_rounded)),
                ]),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(children: [
                  const Icon(Icons.wifi_off_rounded, size: 16, color: SafeTripTheme.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.t('Свои вопросы — когда есть связь с сервером.', 'Өз сұрақтарыңыз — сервермен байланыс болғанда.',
                          'Your own questions - when the server is reachable.'),
                      style: const TextStyle(fontSize: 12, color: SafeTripTheme.muted),
                    ),
                  ),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.mine, required this.child, this.warn = false});
  final bool mine;
  final bool warn;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine) const Padding(padding: EdgeInsets.only(right: 6, bottom: 6), child: GuideAvatar(size: 26)),
          Flexible(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 5),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? SafeTripTheme.blue : (warn ? const Color(0xFFFFF6E5) : Colors.white),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(mine ? 20 : 6),
                  bottomRight: Radius.circular(mine ? 6 : 20),
                ),
                boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
              child: child,
            ),
          ),
          if (mine) const SizedBox(width: 4),
        ],
      );
}

class _AnswerBubble extends StatelessWidget {
  const _AnswerBubble({required this.answer, required this.onCitation, required this.s});
  final Map<String, dynamic> answer;
  final void Function(String) onCitation;
  final AppState s;

  String _label(String c) {
    if (c.startsWith('kb:place:')) return s.t('база', 'база', 'database');
    if (c.contains('#factor:')) return s.t('риск', 'қауіп', 'risk');
    if (c.endsWith('#route')) return s.t('маршрут', 'маршрут', 'route');
    if (c.endsWith('#water')) return s.t('вода', 'су', 'water');
    if (c.contains('fuel')) return s.t('топливо', 'жанармай', 'fuel');
    return s.t('расчёт', 'есеп', 'calculation');
  }

  @override
  Widget build(BuildContext context) {
    final abstained = answer['abstained'] == true;
    final citations = ((answer['citations'] as List?) ?? const []).cast<String>();
    return _Bubble(
      mine: false,
      warn: abstained,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${answer['answer']}', style: const TextStyle(height: 1.35)),
        if (citations.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final c in citations.toSet())
              ActionChip(
                visualDensity: VisualDensity.compact,
                backgroundColor: const Color(0xFFF2F2F7),
                avatar: const Icon(Icons.link_rounded, size: 14),
                label: Text(_label(c), style: const TextStyle(fontSize: 11)),
                onPressed: () => onCitation(c),
              ),
          ]),
        ],
        if (abstained)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(s.t('Нет данных в базе — я не угадываю.', 'Базада дерек жоқ — мен болжамаймын.', "No data in the database - I don't guess."),
                style: const TextStyle(fontSize: 11, color: SafeTripTheme.muted)),
          ),
      ]),
    );
  }
}
