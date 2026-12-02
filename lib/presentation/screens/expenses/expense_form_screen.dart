import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/services/budget_alert_service.dart';
import '../../../core/services/receipt_service.dart';

import '../../../data/models/gasto.dart';
import '../../../data/models/categoria.dart';
import '../../../data/repositories/gasto_repository.dart';
import '../../../data/repositories/categoria_repository.dart';

class ExpenseFormScreen extends StatefulWidget {
  final Gasto? gasto;

  const ExpenseFormScreen({super.key, this.gasto});

  @override
  State<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends State<ExpenseFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _budgetAlertService = BudgetAlertService();
  final _receiptService = ReceiptService();

  final _tituloController = TextEditingController();
  final _montoController = TextEditingController();
  final _descripcionController = TextEditingController();

  final _gastoRepository = GastoRepository();
  final _categoriaRepository = CategoriaRepository();
  StreamSubscription<User?>? _authSubscription;
  String? _ownerUid;

  List<Categoria> _categorias = [];
  int? _categoriaSeleccionada;
  DateTime _fecha = DateTime.now();
  String? _imagenComprobante;

  bool _cargando = true;
  bool _guardando = false;
  String? _errorSesion;

  bool get _esEdicion => widget.gasto != null;

  @override
  void initState() {
    super.initState();
    _ownerUid = FirebaseAuth.instance.currentUser?.uid;
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (!mounted || user?.uid == _ownerUid) return;
      setState(() {
        _ownerUid = user?.uid;
        _categorias = [];
        _categoriaSeleccionada = null;
        _errorSesion = 'La cuenta cambió. Vuelve a abrir el formulario.';
        _cargando = user != null;
      });
      if (user != null) _cargarCategorias();
    });

    final gasto = widget.gasto;

    if (gasto != null) {
      _tituloController.text = gasto.titulo;
      _montoController.text = gasto.monto.toString();
      _descripcionController.text = gasto.descripcion;
      _categoriaSeleccionada = gasto.categoriaId;
      _fecha = gasto.fecha;
      _imagenComprobante = gasto.imagenComprobante;
    }

    _cargarCategorias();
  }

  Future<void> _cargarCategorias() async {
    try {
      final ownerUid = _ownerUid;
      if (ownerUid == null) {
        throw StateError('No hay una sesión autenticada.');
      }
      if (widget.gasto != null && widget.gasto!.ownerUid != ownerUid) {
        throw StateError('Este gasto pertenece a otra cuenta.');
      }
      final categorias = await _categoriaRepository.obtenerCategorias(
        ownerUid: ownerUid,
      );

      if (!mounted ||
          FirebaseAuth.instance.currentUser?.uid != ownerUid ||
          _ownerUid != ownerUid) {
        return;
      }

      setState(() {
        _categorias = categorias;

        if (_categoriaSeleccionada == null && categorias.isNotEmpty) {
          _categoriaSeleccionada = categorias.first.id;
        }

        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => _cargando = false);

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al cargar categorías: $e')));
    }
  }

  Future<void> _seleccionarFecha() async {
    final fecha = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );

    if (fecha != null) {
      setState(() => _fecha = fecha);
    }
  }

  Future<void> _seleccionarComprobante({required bool camara}) async {
    try {
      final imagen = camara
          ? await _receiptService.tomarFotografia()
          : await _receiptService.seleccionarGaleria();
      if (imagen == null || !mounted) return;
      final ruta = await _receiptService.guardarEnAlmacenamientoLocal(imagen);
      if (!mounted) return;
      setState(() => _imagenComprobante = ruta);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar el comprobante: $e')),
      );
    }
  }

  Future<void> _guardarGasto() async {
    if (!_formKey.currentState!.validate()) return;

    if (_categoriaSeleccionada == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Selecciona una categoría')));
      return;
    }

    setState(() => _guardando = true);

    try {
      final ownerUid = _ownerUid;
      if (ownerUid == null) {
        throw StateError('Inicia sesión para guardar un gasto.');
      }
      if (FirebaseAuth.instance.currentUser?.uid != ownerUid) {
        throw StateError('La cuenta cambió. Vuelve a abrir el formulario.');
      }
      if (widget.gasto != null && widget.gasto!.ownerUid != ownerUid) {
        throw StateError('Este gasto pertenece a otra cuenta.');
      }
      final gasto = Gasto(
        id: widget.gasto?.id,
        ownerUid: ownerUid,
        syncId: widget.gasto?.syncId,
        remoteLegacyId: widget.gasto?.remoteLegacyId,
        titulo: _tituloController.text.trim(),
        monto: double.parse(_montoController.text.trim()),
        descripcion: _descripcionController.text.trim(),
        categoriaId: _categoriaSeleccionada!,
        fecha: _fecha,
        imagenComprobante: _imagenComprobante,
      );

      if (_esEdicion) {
        final actualizados = await _gastoRepository.actualizarGasto(
          gasto,
          ownerUid: ownerUid,
        );
        if (actualizados == 0) {
          throw StateError('El gasto ya no pertenece a esta cuenta.');
        }
      } else {
        await _gastoRepository.crearGasto(gasto, ownerUid: ownerUid);
      }

      if (FirebaseAuth.instance.currentUser?.uid != ownerUid) {
        throw StateError('La cuenta cambió durante el guardado.');
      }

      try {
        await _budgetAlertService.comprobarPresupuesto(gasto);
      } catch (e) {
        debugPrint('Error al comprobar presupuesto: $e');
      }

      if (!mounted) return;

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar el gasto: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _tituloController.dispose();
    _montoController.dispose();
    _descripcionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_esEdicion ? 'Editar gasto' : 'Nuevo gasto')),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _errorSesion != null
          ? Center(child: Text(_errorSesion!))
          : _categorias.isEmpty
          ? const Center(child: Text('No hay categorías disponibles'))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _tituloController,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del gasto',
                        prefixIcon: Icon(Icons.edit),
                        border: OutlineInputBorder(),
                      ),
                      maxLength: 60,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Introduce el nombre del gasto';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      controller: _montoController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Monto',
                        prefixIcon: Icon(Icons.attach_money),
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        final monto = double.tryParse((value ?? '').trim());

                        if (monto == null || !monto.isFinite || monto <= 0) {
                          return 'Introduce un monto válido mayor que cero';
                        }

                        return null;
                      },
                    ),
                    const SizedBox(height: 20),

                    DropdownButtonFormField<int>(
                      initialValue: _categoriaSeleccionada,
                      decoration: const InputDecoration(
                        labelText: 'Categoría',
                        prefixIcon: Icon(Icons.category),
                        border: OutlineInputBorder(),
                      ),
                      items: _categorias.map((categoria) {
                        return DropdownMenuItem<int>(
                          value: categoria.id,
                          child: Text(categoria.nombre),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          _categoriaSeleccionada = value;
                        });
                      },
                    ),
                    const SizedBox(height: 20),

                    TextFormField(
                      controller: _descripcionController,
                      decoration: const InputDecoration(
                        labelText: 'Descripción (opcional)',
                        prefixIcon: Icon(Icons.notes),
                        border: OutlineInputBorder(),
                      ),
                      maxLength: 200,
                      maxLines: 3,
                    ),
                    const SizedBox(height: 16),

                    OutlinedButton.icon(
                      onPressed: _seleccionarFecha,
                      icon: const Icon(Icons.calendar_month),
                      label: Text(
                        'Fecha: ${_fecha.day}/${_fecha.month}/${_fecha.year}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _seleccionarComprobante(camara: true),
                            icon: const Icon(Icons.photo_camera_outlined),
                            label: const Text('Tomar ticket'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _seleccionarComprobante(camara: false),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('Desde galería'),
                          ),
                        ),
                      ],
                    ),
                    if (_imagenComprobante != null) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: _imagenComprobante!.startsWith('data:image/')
                            ? Image.memory(
                                base64Decode(
                                  _imagenComprobante!.split(',').last,
                                ),
                                height: 180,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) =>
                                    const ListTile(
                                      leading: Icon(Icons.receipt_long),
                                      title: Text('Comprobante guardado'),
                                    ),
                              )
                            : Image.file(
                          File(_imagenComprobante!),
                          height: 180,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              const ListTile(
                                leading: Icon(Icons.receipt_long),
                                title: Text('Comprobante guardado'),
                              ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 28),

                    FilledButton.icon(
                      onPressed: _guardando ? null : _guardarGasto,
                      icon: _guardando
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save),
                      label: Text(
                        _guardando ? 'Guardando...' : 'Guardar gasto',
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
