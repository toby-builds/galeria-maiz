import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

/// Lo que se lee de una foto sin internet: caras, texto y códigos.
///
/// Las caras y el texto los resuelve ML Kit dentro de la app; la firma de cada
/// cara (los 128 números con los que se reconoce a una persona) la calcula
/// SFace aquí, con el mismo motor ONNX que el modelo de texto.
class Vision {
  static const _channel = MethodChannel('deckers.thibault.aves/vision');
  static const faceFileName = 'face_recognition_sface_2021dec_int8.onnx';
  static const _faceSide = 112;
  static const _faceDim = 128;

  /// Cuántos números tiene la firma de una cara.
  static const faceDimension = _faceDim;

  /// Parecido mínimo para decir que dos caras son la misma persona.
  /// Es el que usa OpenCV con SFace (coseno).
  static const samePersonThreshold = 0.363;

  static OrtSession? _session;

  /// Una etiqueta que el etiquetador de Google puso a la foto, con su
  /// confianza de 0 a 1. Vienen en inglés: así las da el modelo.
  static Future<List<Etiqueta>> etiquetas(String rutaFoto) async {
    final crudas = await _channel.invokeListMethod<Map<Object?, Object?>>('etiquetas', {'ruta': rutaFoto}) ?? const [];
    final salida = <Etiqueta>[];
    for (final cruda in crudas) {
      final nombre = (cruda['nombre'] as String? ?? '').trim();
      if (nombre.isEmpty) continue;
      final confianza = (cruda['confianza'] as num?)?.toDouble() ?? 0;
      salida.add(Etiqueta(nombre, confianza));
    }
    return salida;
  }

  static Future<void> loadFaceModel(String dirPath) async {
    if (_session != null) return;
    final path = '$dirPath/$faceFileName';
    if (!await File(path).exists()) {
      throw const VisionFailure('Falta el modelo de caras.');
    }
    _session = await OnnxRuntime().createSession(path);
  }

  static bool get faceModelReady => _session != null;

  static Future<void> closeFaceModel() async {
    try {
      await _session?.close();
    } catch (e) {
      debugPrint('vision: cerrar caras falló: $e');
    }
    _session = null;
  }

  /// Caras de la foto, cada una con su firma de 128 números.
  static Future<List<Cara>> caras(String rutaFoto) async {
    final session = _session;
    if (session == null) throw const VisionFailure('El modelo de caras no está cargado.');
    final crudas = await _channel.invokeListMethod<Map<Object?, Object?>>('caras', {'ruta': rutaFoto}) ?? const [];
    final salida = <Cara>[];
    for (final cruda in crudas) {
      final base64Cara = cruda['cara'] as String?;
      if (base64Cara == null || base64Cara.isEmpty) continue;
      final caja = (cruda['caja'] as List?)?.map((e) => (e as num).toInt()).toList() ?? const <int>[];
      final cajaN = (cruda['cajaN'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
      final firma = await _firma(session, base64Decode(base64Cara));
      if (firma != null) salida.add(Cara(firma: firma, caja: caja, cajaN: cajaN));
    }
    return salida;
  }

  static Future<Float32List?> _firma(OrtSession session, Uint8List png) async {
    final imagen = img.decodeImage(png);
    if (imagen == null) return null;
    final lado = _faceSide;
    final datos = Float32List(3 * lado * lado);
    for (var y = 0; y < lado; y++) {
      for (var x = 0; x < lado; x++) {
        final pixel = imagen.getPixel(x, y);
        final i = y * lado + x;
        datos[i] = pixel.r / 255.0;
        datos[lado * lado + i] = pixel.g / 255.0;
        datos[2 * lado * lado + i] = pixel.b / 255.0;
      }
    }
    final entrada = await OrtValue.fromList(datos, [1, 3, lado, lado]);
    final salidas = await session.run({'data': entrada});
    if (salidas.isEmpty) return null;
    final primera = salidas.values.first;
    final plana = await primera.asFlattenedList();
    if (plana.length != _faceDim) {
      throw VisionFailure('El modelo de caras devolvió ${plana.length} números y se esperaban $_faceDim.');
    }
    final firma = Float32List.fromList(plana.map((e) => (e as num).toDouble()).toList());
    return _normalize(firma);
  }

  static Float32List _normalize(Float32List v) {
    var suma = 0.0;
    for (final x in v) {
      suma += x * x;
    }
    final norma = math.sqrt(suma);
    if (norma == 0) return v;
    for (var i = 0; i < v.length; i++) {
      v[i] = v[i] / norma;
    }
    return v;
  }

  /// Primer vistazo barato: mira la foto en pequeño y dice si hay algo que
  /// leer (caras, texto o códigos). Si no hay nada, no se hace el trabajo fino.
  static Future<Vistazo> vistazo(String rutaFoto) async {
    final crudo = await _channel.invokeMapMethod<String, Object?>('vistazo', {'ruta': rutaFoto});
    if (crudo == null) return const Vistazo(caras: 0, hayTexto: false, codigos: 0);
    return Vistazo(
      caras: (crudo['caras'] as num?)?.toInt() ?? 0,
      hayTexto: crudo['hayTexto'] == true,
      codigos: (crudo['codigos'] as num?)?.toInt() ?? 0,
    );
  }

  /// Texto escrito dentro de la foto.
  static Future<String> texto(String rutaFoto) async {
    final texto = await _channel.invokeMethod<String>('texto', {'ruta': rutaFoto}) ?? '';
    return texto.trim();
  }

  /// Contenido de los códigos QR (o Aztec / Data Matrix) de la foto.
  static Future<List<String>> codigos(String rutaFoto) async {
    final codigos = await _channel.invokeListMethod<String>('codigos', {'ruta': rutaFoto}) ?? const [];
    return codigos.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  }
}

class Vistazo {
  final int caras;
  final bool hayTexto;
  final int codigos;

  const Vistazo({required this.caras, required this.hayTexto, required this.codigos});

  bool get vacio => caras == 0 && !hayTexto && codigos == 0;
}

class Cara {
  final Float32List firma;

  /// La caja de la cara en píxeles de la foto reducida que leyó ML Kit.
  final List<int> caja;

  /// La misma caja en tanto por uno (0 a 1) sobre la foto entera, que sirve
  /// para recortar la cara desde la foto original.
  final List<double> cajaN;

  const Cara({required this.firma, required this.caja, this.cajaN = const []});
}

class VisionFailure implements Exception {
  final String message;

  const VisionFailure(this.message);

  @override
  String toString() => message;
}

/// Lo que el etiquetador vio en la foto: "Food", "Dog", "Car"...
class Etiqueta {
  final String nombre;
  final double confianza;

  const Etiqueta(this.nombre, this.confianza);

  @override
  String toString() => '$nombre (${(confianza * 100).round()}%)';
}
