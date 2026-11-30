import 'dart:async';

import 'package:http/http.dart' as http;

/// "Is the internet really reachable?" - a short HTTPS request, not just "Wi-Fi is on".
/// Any HTTP answer (even 404/302) counts as online; timeouts and socket errors count as offline.
/// [OnlineTracker] requires [needed] successes in a row before reporting online, so one
/// lucky packet in a weak-signal area does not disarm an armed SOS timer.
class OnlineProbe {
  OnlineProbe({http.Client? client, this.timeout = const Duration(seconds: 5)}) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  Future<bool> check(Uri target) async {
    try {
      await _client.head(target).timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }
}

class OnlineTracker {
  OnlineTracker({this.needed = 2});

  final int needed;
  int _streak = 0;
  bool? online; // null = not checked yet
  DateTime? lastCheck;

  /// Returns true when the state just became "online".
  bool record(bool reachable, DateTime now) {
    lastCheck = now;
    final was = online == true;
    if (reachable) {
      _streak++;
      if (_streak >= needed) online = true;
    } else {
      _streak = 0;
      online = false;
    }
    return !was && online == true;
  }
}
