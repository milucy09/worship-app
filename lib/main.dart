import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/app_store.dart';
import 'core/database_service.dart';
import 'core/practice_audio_controller.dart';
import 'core/premium_controller.dart';
import 'core/settings_controller.dart';
import 'core/tuner_controller.dart';
import 'firebase_options.dart';
import 'screens/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  final settings = SettingsController();
  final store = AppStore(DatabaseService());
  final premium = PremiumController();

  await Future.wait([
    settings.initialize(),
    store.initialize(),
    premium.initialize(),
  ]);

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
