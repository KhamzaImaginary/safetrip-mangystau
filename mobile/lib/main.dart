import 'package:flutter/material.dart';

import 'app_state.dart';
import 'screens/assistant_screen.dart';
import 'screens/package_screen.dart';
import 'screens/risk_results_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/shell.dart';
import 'screens/sos_screen.dart';
import 'screens/trip_mode_screen.dart';
import 'screens/trip_setup_screen.dart';
import 'theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  runApp(AppScope(state: state, child: SafeTripApp(state: state)));
  state.init();
}

class Routes {
  static const home = '/';
  static const setup = '/setup';
  static const results = '/results';
  static const package = '/package';
  static const tripMode = '/trip';
  static const assistant = '/assistant';
  static const sos = '/sos';
  static const settings = '/settings';
}

class SafeTripApp extends StatefulWidget {
  const SafeTripApp({super.key, required this.state});
  final AppState state;

  @override
  State<SafeTripApp> createState() => _SafeTripAppState();
}

class _SafeTripAppState extends State<SafeTripApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      widget.state.tick(); // re-check the control time on resume
      widget.state.checkOnline();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SafeTrip Mangystau',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: SafeTripTheme.light(),
      routes: {
        Routes.home: (_) => const Shell(),
        Routes.setup: (_) => const TripSetupScreen(),
        Routes.results: (_) => const RiskResultsScreen(),
        Routes.package: (_) => const PackageScreen(),
        Routes.tripMode: (_) => const TripModeScreen(),
        Routes.assistant: (_) => const AssistantScreen(),
        Routes.sos: (_) => const SosScreen(),
        Routes.settings: (_) => const SettingsScreen(),
      },
      builder: (context, child) => _AlarmBanner(child: child!),
    );
  }
}

/// Shown on every screen when the dead-man's switch has fired.
class _AlarmBanner extends StatelessWidget {
  const _AlarmBanner({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.alarmActive) return child;
    return Column(
      children: [
        Material(
          color: SafeTripTheme.danger,
          child: SafeArea(
            bottom: false,
            child: ListTile(
              leading: const Icon(Icons.sos_rounded, color: Colors.white),
              title: Text(
                  state.t('Контрольное время вышло — SOS подготовлен', 'Бақылау уақыты өтті — SOS дайын',
                      'Control time passed - SOS prepared'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              subtitle: Text(
                  state.outbox != null
                      ? state.t('Telegram: ждём связь, отправим автоматически. Нажмите, чтобы открыть.',
                          'Telegram: байланыс күтілуде, автоматты жіберіледі. Ашу үшін басыңыз.',
                          'Telegram: waiting for a connection, retried automatically. Tap to review.')
                      : state.t('Нажмите, чтобы проверить и отправить', 'Тексеріп, жіберу үшін басыңыз', 'Tap to review and send it'),
                  style: const TextStyle(color: Colors.white)),
              onTap: () => navigatorKey.currentState?.pushNamed(Routes.sos),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
