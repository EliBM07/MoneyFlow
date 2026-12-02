import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../data/models/categoria.dart';
import '../../../data/repositories/categoria_repository.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final _repository = CategoriaRepository();
  final _auth = FirebaseAuth.instance;
  StreamSubscription<User?>? _authSubscription;
  String? _ownerUid;
  List<Categoria> _categories = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ownerUid = _auth.currentUser?.uid;
    _authSubscription = _auth.authStateChanges().listen((user) {
      if (!mounted || user?.uid == _ownerUid) return;
      setState(() {
        _ownerUid = user?.uid;
        _categories = [];
        _error = user == null ? 'Inicia sesión para ver tus categorías.' : null;
        _loading = user != null;
      });
      if (user != null) _load();
    });
    _load();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      if (mounted) {
        setState(() {
          _categories = [];
          _loading = false;
          _error = 'Inicia sesión para ver tus categorías.';
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final categories = await _repository.obtenerCategorias(ownerUid: uid);
      if (!mounted || _auth.currentUser?.uid != uid || _ownerUid != uid) return;
      setState(() {
        _categories = categories;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || _auth.currentUser?.uid != uid) return;
      setState(() {
        _error = 'No se pudieron cargar las categorías: $error';
        _loading = false;
      });
    }
  }

  Future<String?> _editName({Categoria? category}) async {
    final controller = TextEditingController(text: category?.nombre ?? '');
    final key = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(category == null ? 'Nueva categoría' : 'Editar categoría'),
        content: Form(
          key: key,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            maxLength: 36,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Nombre',
              border: OutlineInputBorder(),
            ),
            validator: (value) {
              final name = value?.trim() ?? '';
              if (name.isEmpty) return 'Escribe un nombre.';
              if (name.length < 2) return 'Usa al menos 2 caracteres.';
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) {
                Navigator.pop(dialogContext, controller.text.trim());
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _save({Categoria? category}) async {
    final name = await _editName(category: category);
    if (name == null || !mounted) return;
    final uid = _ownerUid;
    if (uid == null || _auth.currentUser?.uid != uid) return;
    try {
      if (category == null) {
        await _repository.crearCategoria(
          Categoria(nombre: name, icono: 'category'),
          ownerUid: uid,
        );
      } else {
        await _repository.actualizarCategoria(
          Categoria(
            id: category.id,
            ownerUid: uid,
            syncId: category.syncId,
            nombre: name,
            icono: category.icono,
          ),
          ownerUid: uid,
        );
      }
      if (_auth.currentUser?.uid != uid) return;
      await _load();
    } catch (error) {
      if (mounted) _message('No se pudo guardar la categoría: $error');
    }
  }

  Future<void> _delete(Categoria category) async {
    final uid = _ownerUid;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar categoría'),
        content: Text(
          '¿Eliminar “${category.nombre}”? Las categorías con gastos o presupuestos vinculados no se pueden eliminar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        category.id == null ||
        uid == null ||
        _auth.currentUser?.uid != uid ||
        category.ownerUid != uid) {
      return;
    }
    try {
      await _repository.eliminarCategoria(category.id!, ownerUid: uid);
      await _load();
    } catch (error) {
      if (mounted) _message('$error');
    }
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Categorías')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _save(),
        icon: const Icon(Icons.add),
        label: const Text('Nueva categoría'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            )
          : _categories.isEmpty
          ? const Center(child: Text('Aún no hay categorías.'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: _categories.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final category = _categories[index];
                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.category_outlined),
                        ),
                        title: Text(category.nombre),
                        subtitle: const Text('Categoría de gastos'),
                        trailing: Wrap(
                          spacing: 0,
                          children: [
                            IconButton(
                              tooltip: 'Editar',
                              onPressed: () => _save(category: category),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'Eliminar',
                              onPressed: () => _delete(category),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
    );
  }
}
