/// All SafeTrip times are UTC+5 (Aktau), written as ISO 8601 with "+05:00".
const Duration aktauOffset = Duration(hours: 5);

/// Current wall-clock time in Aktau, as a UTC DateTime shifted by +5 h
/// (its fields read as Aktau local time).
DateTime nowAktau() => DateTime.now().toUtc().add(aktauOffset);

String _two(int n) => n.toString().padLeft(2, '0');

/// ISO string with +05:00 for a DateTime produced by [nowAktau] / [parseAktau].
String isoAktau(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)}T${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}+05:00';

/// Parses any ISO 8601 string and returns Aktau wall-clock fields (see [nowAktau]).
DateTime parseAktau(String iso) => DateTime.parse(iso).toUtc().add(aktauOffset);

String hhmm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

String ddmmHhmm(DateTime t) => '${_two(t.day)}.${_two(t.month)} ${hhmm(t)}';
