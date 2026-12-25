import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// El aviso de "Indexando" de la barra del teléfono.
///
/// Solo existe mientras se están preparando fotos: se enciende al empezar y
/// se apaga al terminar, sin quedarse fijo nunca.
class AvisoIndexado {
  static const _canal = MethodChannel('deckers.thibault.aves/index');

  static Future<void> empezar(String texto) async {
    if (!Platform.isAndroid) return;
    try {
      await _canal.invokeMethod('empezar', {'texto': texto});
    } catch (e) {
      debugPrint('aviso indexado: no se pudo encender: $e');
    }
  }

  static Future<void> actualizar(String texto, int hechas, int total) async {
    if (!Platform.isAndroid) return;
    try {
      await _canal.invokeMethod('actualizar', {'texto': texto, 'hechas': hechas, 'total': total});
    } catch (e) {
      debugPrint('aviso indexado: no se pudo actualizar: $e');
    }
  }

  static Future<void> terminar() async {
    if (!Platform.isAndroid) return;
    try {
      await _canal.invokeMethod('terminar');
    } catch (e) {
      debugPrint('aviso indexado: no se pudo apagar: $e');
    }
  }
}
