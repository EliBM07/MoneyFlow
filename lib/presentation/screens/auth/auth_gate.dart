import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

import '../../../core/services/auth_service.dart';
import '../../../core/services/sync_service.dart';
import '../../../data/repositories/gasto_repository.dart';
import '../../../data/repositories/categoria_repository.dart';
import '../../../data/repositories/presupuesto_repository.dart';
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
  final CategoriaRepository _categoriaRepository = CategoriaRepository();
  final PresupuestoRepository _presupuestoRepository = PresupuestoRepository();

  String? _uidSincronizado;
  bool _sincronizandoInicial = false;
  bool _reintentarAlFinal = false;
  String? _uidSolicitado;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  @override
  void initState() {
    super.initState();
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      states,
    ) {
      if (!states.any((state) => state != ConnectivityResult.none)) return;
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        _uidSincronizado = null;
        if (_sincronizandoInicial) {
          _reintentarAlFinal = true;
        } else {
          _sincronizar(user);
        }
      }
    });
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    super.dispose();
  }

  Future<void> _sincronizar(User usuario) async {
    _uidSolicitado = usuario.uid;
    if (_sincronizandoInicial || _uidSincronizado == usuario.uid) return;
    _sincronizandoInicial = true;
    try {
      while (mounted) {
        final uid = _uidSolicitado;
        if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) {
          return;
        }
        if (_uidSincronizado == uid) return;

        // Materialize stable, user-owned defaults before downloading related rows.
        await _categoriaRepository.obtenerCategorias(ownerUid: uid);
        if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) continue;
        await _syncService.sincronizarPendientes();
        if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) continue;
        await _categoriaRepository.sincronizarDesdeFirestore(ownerUid: uid);
        if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) continue;
        await _presupuestoRepository.sincronizarDesdeFirestore(ownerUid: uid);
        if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) continue;
        await _gastoRepository.sincronizarDesdeFirestore(ownerUid: uid);
        if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) continue;

        _uidSincronizado = uid;
        if (_uidSolicitado == uid) return;
      }
    } catch (e) {
      debugPrint('Error en sincronización inicial: $e');
    } finally {
      _sincronizandoInicial = false;
      final retryAfterCurrent = _reintentarAlFinal;
      _reintentarAlFinal = false;
      final uid = _uidSolicitado;
      if (mounted &&
          uid != null &&
          uid != _uidSincronizado &&
          FirebaseAuth.instance.currentUser?.uid == uid) {
        // Retry after an account switch, or after a connectivity event that
        // arrived during the in-flight request. A failure for the same UID
        // alone must wait for the next connectivity event instead of looping.
        if (uid != usuario.uid || retryAfterCurrent) {
          final user = FirebaseAuth.instance.currentUser;
          if (user != null) _sincronizar(user);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _authService.cambiosAutenticacion,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final usuario = snapshot.data;

        if (usuario == null) {
          _uidSolicitado = null;
          _uidSincronizado = null;

          return const LoginScreen();
        }

        _sincronizar(usuario);

        return const ExpensesScreen();
      },
    );
  }
}
