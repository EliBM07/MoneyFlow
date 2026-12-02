import 'presentation/screens/auth/auth_gate.dart';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';
import 'core/services/notification_service.dart';
import 'data/database/database_helper.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    // Ensure key recovery and any legacy database migration finish before
    // authenticated repositories or screens can access local data.
    await DatabaseHelper.instance.database;
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    await NotificationService.inicializar();
  } catch (error) {
    runApp(MyApp(home: _StartupErrorScreen(error: error.toString())));
    return;
  }

  runApp(const MyApp());
}

class _StartupErrorScreen extends StatelessWidget {
  final String error;

  const _StartupErrorScreen({required this.error});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('No se pudo iniciar MoneyFlow')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 52),
              const SizedBox(height: 16),
              const Text(
                'MoneyFlow no modificó ni reemplazó la base local. '
                'Conserva los datos y revisa el detalle antes de reintentar.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              SelectableText(error),
            ],
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  final Widget? home;

  const MyApp({super.key, this.home});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MoneyFlow',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF16A085)),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
      ),
      home: home ?? const AuthGate(),
    );
  }
}
