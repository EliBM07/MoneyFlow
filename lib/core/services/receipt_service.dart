
import 'dart:io';
import 'dart:convert';

import 'package:image_picker/image_picker.dart';

class ReceiptService {
  final ImagePicker _picker = ImagePicker();

  // Capturar fotografía utilizando la cámara.
  Future<File?> tomarFotografia() async {
    final XFile? imagen = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 75,
      maxWidth: 1600,
    );

    if (imagen == null) {
      return null;
    }

    return File(imagen.path);
  }

  // Seleccionar fotografía desde la galería.
  Future<File?> seleccionarGaleria() async {
    final XFile? imagen = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 75,
      maxWidth: 1600,
    );

    if (imagen == null) {
      return null;
    }

    return File(imagen.path);
  }

  Future<String> guardarEnAlmacenamientoLocal(File imagen) async {
    final bytes = await imagen.readAsBytes();
    return 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }
}
