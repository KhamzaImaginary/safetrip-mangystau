import '../time_util.dart';

/// Dead-man's switch, same states and transitions as core/safetrip/sos.py:
///
///   armed --(control time passed, no check-in, not back online)--> prepared
///   armed --check-in / back online before control time-----------> cancelled
///   prepared --user sent it themselves--> sent ; prepared --false alarm--> cancelled
///
/// The state is persisted (sos_state table) so a lapsed control time is still
/// detected after the app was closed. Background execution while the app is
/// killed is NOT implemented in the skeleton (see README).
class SosState {
  SosState({this.state = 'idle', this.tripId, this.returnBy, this.text, this.reason, this.updatedAt});

  String state; // idle | armed | prepared | sent | cancelled
  String? tripId;
  String? returnBy; // ISO 8601 +05:00
  String? text;
  String? reason;
  String? updatedAt;

  Map<String, dynamic> toJson() => {
        'state': state, 'trip_id': tripId, 'return_by': returnBy, 'text': text,
        'reason': reason, 'updated_at': updatedAt,
      };

  factory SosState.fromJson(Map<String, dynamic> j) => SosState(
        state: (j['state'] as String?) ?? 'idle', tripId: j['trip_id'] as String?,
        returnBy: j['return_by'] as String?, text: j['text'] as String?,
        reason: j['reason'] as String?, updatedAt: j['updated_at'] as String?,
      );
}

class SosWatchdog {
  SosWatchdog([SosState? s]) : s = s ?? SosState();

  SosState s;

  SosState _set(String state, DateTime now, String reason) {
    s
      ..state = state
      ..reason = reason
      ..updatedAt = isoAktau(now);
    return s;
  }

  SosState arm(String returnBy, DateTime now, {String? tripId}) {
    if (s.state == 'armed') throw StateError('already armed');
    if (!parseAktau(returnBy).isAfter(now)) throw StateError('control time must be in the future');
    s
      ..returnBy = isoAktau(parseAktau(returnBy))
      ..tripId = tripId
      ..text = null;
    return _set('armed', now, 'armed');
  }

  /// Call periodically and on app resume. Returns true if the alarm just fired.
  bool tick(DateTime now, {String? draftText}) {
    if (s.state == 'armed' && now.isAfter(parseAktau(s.returnBy!))) {
      s.text = draftText;
      _set('prepared', now, 'control_time_passed');
      return true;
    }
    return false;
  }

  SosState checkIn(DateTime now) {
    if (s.state != 'armed' && s.state != 'prepared') throw StateError('nothing to check in');
    return _set('cancelled', now, 'checked_in');
  }

  /// Back in coverage before the control time disarms; after the alarm, only the user decides.
  SosState reportOnline(DateTime now) {
    if (s.state == 'armed' && !now.isAfter(parseAktau(s.returnBy!))) {
      return _set('cancelled', now, 'back_online');
    }
    return s;
  }

  SosState prepareManual(String text, DateTime now) {
    if (text.isEmpty) throw StateError('compose the SOS text first');
    s.text = text;
    return _set('prepared', now, 'manual');
  }

  SosState markSent(DateTime now) {
    if (s.state != 'prepared') throw StateError('only a prepared SOS can be marked as sent');
    return _set('sent', now, 'user_sent');
  }

  SosState cancel(DateTime now) {
    if (s.state != 'armed' && s.state != 'prepared') throw StateError('nothing to cancel');
    return _set('cancelled', now, 'user_cancelled');
  }
}
