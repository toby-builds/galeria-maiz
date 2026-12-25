import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/vision.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Una persona: el grupo de caras que se parecen entre sí.
class Persona {
  final int id;
  final List<Float32List> firmas = [];
  final Set<String> fotos = {};
  String? nombre;

  Persona(this.id);

  Float32List get centro {
    if (firmas.isEmpty) return Float32List(128);
    final suma = Float32List(firmas.first.length);
    for (final firma in firmas) {
      for (var i = 0; i < firma.length; i++) {
        suma[i] += firma[i];
      }
    }
    var norma = 0.0;
    for (final x in suma) {
      norma += x * x;
    }
    norma = math.sqrt(norma);
    if (norma > 0) {
      for (var i = 0; i < suma.length; i++) {
        suma[i] = suma[i] / norma;
      }
    }
    return suma;
  }

  String get etiqueta => nombre?.trim().isNotEmpty == true ? nombre!.trim() : 'Persona $id';
}

/// Agrupa las caras de todas las fotos indexadas y recuerda los nombres.
class Personas extends ChangeNotifier {
  static const _prefsKey = 'galeria.personas.nombres';

  final List<Persona> lista = [];
  bool agrupando = false;
  String mensaje = '';

  /// Vuelve a agrupar desde cero con las caras que hay en el índice.
  Future<void> agrupar(List<IndexedPhoto> fotos) async {
    agrupando = true;
    mensaje = 'Agrupando caras…';
    notifyListeners();
    try {
      lista.clear();
      for (final foto in fotos) {
        for (final firma in foto.caras) {
          final persona = _buscar(firma) ?? _nueva(firma);
          persona.firmas.add(firma);
          persona.fotos.add(foto.id);
        }
      }
      lista.sort((a, b) => b.fotos.length.compareTo(a.fotos.length));
      await _cargarNombres();
      final total = lista.fold<int>(0, (suma, p) => suma + p.fotos.length);
      mensaje = total == 0
          ? 'Todavía no hay caras agrupadas.'
          : '${lista.length} personas en ${fotos.length} fotos.';
    } catch (e) {
      mensaje = 'No se pudieron agrupar las caras.';
      debugPrint('personas: $e');
    } finally {
      agrupando = false;
      notifyListeners();
    }
  }

  Persona? _buscar(Float32List firma) {
    Persona? mejor;
    var mejorParecido = Vision.samePersonThreshold;
    for (final persona in lista) {
      final parecido = _cosine(firma, persona.centro);
      if (parecido >= mejorParecido) {
        mejorParecido = parecido;
        mejor = persona;
      }
    }
    return mejor;
  }

  Persona _nueva(Float32List firma) {
    final persona = Persona(lista.length + 1);
    lista.add(persona);
    return persona;
  }

  static double _cosine(Float32List a, Float32List b) {
    if (a.length != b.length) return 0;
    var suma = 0.0;
    for (var i = 0; i < a.length; i++) {
      suma += a[i] * b[i];
    }
    return suma;
  }

  Future<void> ponerNombre(Persona persona, String nombre) async {
    persona.nombre = nombre.trim();
    notifyListeners();
    await _guardarNombres();
  }

  Future<void> _cargarNombres() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudo = prefs.getString(_prefsKey);
      if (crudo == null || crudo.isEmpty) return;
      final mapa = jsonDecode(crudo);
      if (mapa is! Map) return;
      for (final persona in lista) {
        final nombre = mapa['${persona.id}'];
        if (nombre is String && nombre.trim().isNotEmpty) persona.nombre = nombre;
      }
    } catch (e) {
      debugPrint('personas: nombres: $e');
    }
  }

  Future<void> _guardarNombres() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mapa = <String, String>{};
      for (final persona in lista) {
        if (persona.nombre?.trim().isNotEmpty == true) mapa['${persona.id}'] = persona.nombre!.trim();
      }
      await prefs.setString(_prefsKey, jsonEncode(mapa));
    } catch (e) {
      debugPrint('personas: guardar nombres: $e');
    }
  }
}
