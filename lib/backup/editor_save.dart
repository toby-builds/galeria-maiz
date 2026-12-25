import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:aves/widgets/editor/transform/crop_region.dart';
import 'package:aves/widgets/editor/transform/transformation.dart';
import 'package:aves_model/aves_model.dart';
import 'package:image/image.dart' as imga;

/// Error con un mensaje que se puede ensenar tal cual.
class EditorSaveFailure implements Exception {
  final String message;

  const EditorSaveFailure(this.message);

  @override
  String toString() => message;
}

/// Guarda lo que se hizo en el editor como un archivo NUEVO, al lado del
/// original. El original no se toca nunca.
///
/// Se aplica el mismo orden que se ve en pantalla: primero el giro y el volteo,
/// luego el enderezado, y al final el recorte.
class EditorSaver {
  /// Calidad del JPEG al guardar.
  static const jpegQuality = 92;

  static Future<String> guardar({
    required String rutaOriginal,
    required Transformation transformacion,
  }) async {
    final original = File(rutaOriginal);
    if (!await original.exists()) {
      throw const EditorSaveFailure('La foto ya no está en el teléfono.');
    }
    final bytes = await original.readAsBytes();
    var imagen = imga.decodeImage(bytes);
    if (imagen == null) {
      throw const EditorSaveFailure('No se pudo abrir la foto para guardarla.');
    }
    final anchoOriginal = imagen.width;
    final altoOriginal = imagen.height;

    // 1) giro y volteo, como en la pantalla
    imagen = _orientar(imagen, transformacion.orientation);

    // 2) enderezado
    final grados = transformacion.straightenDegrees;
    if (grados.abs() > 0.05) {
      imagen = imga.copyRotate(
        imagen,
        angle: (transformacion.orientation.isFlipped ? -grados : grados),
        interpolation: imga.Interpolation.cubic,
      );
    }

    // 3) recorte: la caja que ocupa el recorte dentro de la foto ya girada
    final caja = _cajaDelRecorte(transformacion.region, anchoOriginal, altoOriginal, imagen.width, imagen.height);
    if (caja != null) {
      final x = caja[0].clamp(0, imagen.width - 1);
      final y = caja[1].clamp(0, imagen.height - 1);
      final w = math.min(caja[2], imagen.width - x);
      final h = math.min(caja[3], imagen.height - y);
      if (w > 0 && h > 0) {
        imagen = imga.copyCrop(imagen, x: x, y: y, width: w, height: h);
      }
    }

    // 4) se escribe al lado, con nombre nuevo
    final destino = await _rutaLibre(original);
    final esPng = rutaOriginal.toLowerCase().endsWith('.png');
    final Uint8List salida = esPng ? imga.encodePng(imagen) : imga.encodeJpg(imagen, quality: jpegQuality);
    await destino.writeAsBytes(salida, flush: true);
    return destino.path;
  }

  static imga.Image _orientar(imga.Image imagen, TransformOrientation orientacion) {
    switch (orientacion) {
      case TransformOrientation.normal:
        return imagen;
      case TransformOrientation.rotate90:
        return imga.copyRotate(imagen, angle: 90);
      case TransformOrientation.rotate180:
        return imga.copyRotate(imagen, angle: 180);
      case TransformOrientation.rotate270:
        return imga.copyRotate(imagen, angle: 270);
      case TransformOrientation.flipHorizontal:
        return imga.flipHorizontal(imagen);
      case TransformOrientation.flipVertical:
        return imga.flipVertical(imagen);
      case TransformOrientation.transpose:
        return imga.flipVertical(imga.copyRotate(imagen, angle: 90));
      case TransformOrientation.transverse:
        return imga.flipHorizontal(imga.copyRotate(imagen, angle: 90));
    }
  }

  /// La caja [x, y, ancho, alto] del recorte, pasada de las medidas de la foto
  /// original a las de la foto ya girada.
  static List<int>? _cajaDelRecorte(CropRegion region, int anchoOriginal, int altoOriginal, int ancho, int alto) {
    if (region == CropRegion.zero) return null;
    final esquinas = <Offset>[region.topLeft, region.topRight, region.bottomRight, region.bottomLeft];
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final esquina in esquinas) {
      final x = esquina.dx;
      final y = esquina.dy;
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
    if (!minX.isFinite || !minY.isFinite || !maxX.isFinite || !maxY.isFinite) return null;
    // si el recorte ya viene en las medidas de la foto final, no hay nada que escalar
    final escalaX = anchoOriginal == ancho ? 1.0 : ancho / anchoOriginal;
    final escalaY = altoOriginal == alto ? 1.0 : alto / altoOriginal;
    final izquierda = (minX * escalaX).round().clamp(0, ancho);
    final arriba = (minY * escalaY).round().clamp(0, alto);
    final derecha = (maxX * escalaX).round().clamp(0, ancho);
    final abajo = (maxY * escalaY).round().clamp(0, alto);
    final w = derecha - izquierda;
    final h = abajo - arriba;
    if (w <= 0 || h <= 0) return null;
    return [izquierda, arriba, w, h];
  }

  /// Un nombre que no pise nada: foto-editada.jpg, foto-editada-2.jpg...
  static Future<File> _rutaLibre(File original) async {
    final carpeta = original.parent;
    final nombre = original.uri.pathSegments.last;
    final punto = nombre.lastIndexOf('.');
    final base = punto > 0 ? nombre.substring(0, punto) : nombre;
    final extension = punto > 0 ? nombre.substring(punto) : '.jpg';
    for (var i = 1; i < 1000; i++) {
      final sufijo = i == 1 ? '-editada' : '-editada-$i';
      final candidato = File('${carpeta.path}/$base$sufijo$extension');
      if (!await candidato.exists()) return candidato;
    }
    throw const EditorSaveFailure('No se encontró un nombre libre para guardar la foto.');
  }
}


/// Un nombre libre al lado del original: foto-editada.jpg, foto-editada-2.jpg…
/// El original no se toca nunca.
Future<File> rutaCopiaLibre(File original, {String sufijo = '-editada'}) async {
  final carpeta = original.parent;
  final nombre = original.uri.pathSegments.last;
  final punto = nombre.lastIndexOf('.');
  final base = punto > 0 ? nombre.substring(0, punto) : nombre;
  final extension = punto > 0 ? nombre.substring(punto) : '.jpg';
  for (var i = 1; i < 1000; i++) {
    final marca = i == 1 ? sufijo : '$sufijo-$i';
    final candidato = File('${carpeta.path}/$base$marca$extension');
    if (!await candidato.exists()) return candidato;
  }
  throw const EditorSaveFailure('No se encontró un nombre libre para guardar la foto.');
}
