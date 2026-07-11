import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/app_store.dart';
import 'core/database_service.dart';
import 'core/device_compatibility_service.dart';
import 'core/practice_audio_controller.dart';
import 'core/premium_controller.dart';
import 'core/settings_controller.dart';
import 'core/tuner_controller.dart';
import 'firebase_options.dart';
import 'screens/home_shell.dart';

Future<void> main() async {
  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        debugPrint('Flutter startup/runtime error: ${details.exception}');
        debugPrintStack(stackTrace: details.stack);
      };

      ErrorWidget.builder = (FlutterErrorDetails details) {
        return Material(
          color: const Color(0xFF17122B),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.white,
                        size: 42,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Worship App recovered from a screen error.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        kDebugMode
                            ? details.exceptionAsString()
                            : 'Please reopen this screen. Lite Mode keeps the app safe on low-memory phones.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      };

      final profile = DeviceCompatibilityService.detectStartupProfile();
      final settings = SettingsController(autoLoad: false);
      final store = AppStore(DatabaseService());
      final premium = PremiumController();

      runApp(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: store),
            ChangeNotifierProvider.value(value: premium),
            ChangeNotifierProvider(create: (_) => TunerController()),
            ChangeNotifierProvider(create: (_) => MetronomeController()),
            ChangeNotifierProvider(create: (_) => AccompanimentController()),
          ],
          child: const WorshipTeamApp(),
        ),
      );

      unawaited(
        _initializeStartupServices(
          settings: settings,
          store: store,
          premium: premium,
          profile: profile,
        ),
      );
    },
    (error, stackTrace) {
      debugPrint('Uncaught Worship App error: $error');
      debugPrintStack(stackTrace: stackTrace);
    },
  );
}

Future<void> _initializeStartupServices({
  required SettingsController settings,
  required AppStore store,
  required PremiumController premium,
  required DeviceCompatibilityProfile profile,
}) async {
  try {
    await settings.initialize(
      recommendedLowResourceMode: profile.lowResourceModeRecommended,
    );
  } catch (error, stackTrace) {
    debugPrint('Settings startup failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(const Duration(seconds: 12));
  } catch (error, stackTrace) {
    // Team/cloud features can recover later. Local songs should still open.
    debugPrint('Firebase startup skipped/failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    await premium.initialize().timeout(const Duration(seconds: 8));
  } catch (error, stackTrace) {
    debugPrint('Premium startup failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    await store.initialize(
      lowResourceMode:
          settings.lowResourceMode || profile.lowResourceModeRecommended,
    );
  } catch (error, stackTrace) {
    debugPrint('Song library startup failed: $error');
    debugPrintStack(stackTrace: stackTrace);
    store.markStartupFailed(error);
  }
}

class WorshipTeamApp extends StatelessWidget {
  const WorshipTeamApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();

    const seed = Color(0xFF5B3CC4);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Worship Team Chords',
      themeMode: settings.themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: const HomeShell(),
    );
  }
}
