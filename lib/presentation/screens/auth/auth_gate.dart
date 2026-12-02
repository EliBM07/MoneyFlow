
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/services/auth_service.dart';
import '../../../core/services/sync_service.dart';
import '../../../data/repositories/gasto_repository.dart';
import '../expenses/expenses_screen.dart';
import 'login_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final AuthService _authService = AuthService();
  final SyncService _syncService = SyncService();
  final GastoRepository _gastoRepository = GastoRepository();

  String? _uidSincronizado;
  bool _sincronizandoInicial = false;

  Future<void> _sincronizar(User usuario) async {
    if (_sincronizandoInicial ||
        _uidSincronizado == usuario.uid) {
      return;
    }

    _sincronizandoInicial = true;

    try {
      await _syncService.sincronizarPendientes();

      if (!mounted ||
          FirebaseAuth.instance.currentUser?.uid != usuario.uid) {
        return;
      }

      await _gastoRepository.sincronizarDesdeFirestore();

      if (!mounted ||
          FirebaseAuth.instance.currentUser?.uid != usuario.uid) {
        return;
      }

      _uidSincronizado = usuario.uid;
    } catch (e) {
      debugPrint('Error en sincronización inicial: $e');
    } finally {
      _sincronizandoInicial = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _authService.cambiosAutenticacion,
      builder: (context, snapshot) {
        if (snapshot.connectionState ==
            ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          );
        }

        final usuario = snapshot.data;

        if (usuario == null) {
          _uidSincronizado = null;

          return const LoginScreen();
        }

        _sincronizar(usuario);

        return const ExpensesScreen();
      },
    );
  }
}

