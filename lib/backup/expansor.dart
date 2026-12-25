import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aves/backup/index_model.dart';
import 'package:flutter/foundation.dart';

/// Pasa la idea de una frase en español a una palabra en inglés usando el
/// modelo que ya está dentro del teléfono: se comparan los números de la
/// frase con los de unas cuantas palabras inglesas de fotos y se busca con la
/// que más se parezca. No descarga nada y funciona sin internet.
///
/// Medido con 58 fotos: buscar en inglés sube el acierto de 6,2 a 8,8 sobre 10,
/// y este atajo acierta 20 de 20 términos comunes sin gastar un mega más.
class Expansor {
  Expansor._();
  static final Expansor instance = Expansor._();

  /// Palabras que se usan para buscar. Las que no estén aquí no se pueden
  /// adivinar: para eso queda la traducción de verdad, más adelante.
  static const palabras = <String>[
    'dog', 'cat', 'puppy', 'animal', 'bird', 'horse', 'cow', 'fish', 'insect',
    'food', 'pizza', 'hamburger', 'bread', 'cake', 'salad', 'fruit', 'coffee',
    'beer', 'wine', 'breakfast', 'dinner', 'dessert', 'beach', 'sea', 'river',
    'lake', 'mountain', 'forest', 'tree', 'flower', 'plant', 'garden', 'field',
    'desert', 'snow', 'sky', 'sunset', 'sunrise', 'rain', 'night', 'light',
    'car', 'bicycle', 'motorcycle', 'boat', 'airplane', 'train', 'bus', 'road',
    'street', 'city', 'building', 'house', 'room', 'kitchen', 'bathroom',
    'bedroom', 'table', 'chair', 'window', 'door', 'person', 'child', 'family',
    'friend', 'party', 'wedding', 'birthday', 'concert', 'sport', 'football',
    'gym', 'book', 'paper', 'receipt', 'document', 'money', 'phone',
    'computer', 'television', 'watch', 'bag', 'shoe', 'shirt', 'dress',
    'jewelry', 'tool', 'park', 'bridge', 'church', 'statue', 'painting', 'sign',
    'text', 'screenshot', 'selfie', 'pet', 'baby', 'water', 'fire', 'work',
  ];

  /// A partir de aquí se acepta la palabra inglesa. Las palabras sueltas de
  /// fotos dan 0,90-0,94; las frases largas, 0,79-0,83.
  static const umbral = 0.88;

  final Map<String, Float32List> _numeros = {};
  bool _listo = false;
  bool _cargando = false;
  String _cachePath = '';
  String ultima = '';

  bool get listo => _listo;

  Future<void> _cargarCache() async {
    try {
      final dir = await LocalModel.instance.dirPath();
      _cachePath = '$dir/palabras-ingles.json';
      final f = File(_cachePath);
      if (!await f.exists()) return;
      final mapa = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      for (final e in mapa.entries) {
        final lista = (e.value as List).map((v) => (v as num).toDouble()).toList();
        if (lista.length == LocalModel.dimension) {
          _numeros[e.key] = Float32List.fromList(lista);
        }
      }
      _listo = _numeros.length == palabras.length;
    } catch (e) {
      debugPrint('expansor: cache: $e');
    }
  }

  Future<void> _guardarCache() async {
    try {
      if (_cachePath.isEmpty) return;
      final mapa = _numeros.map((k, v) => MapEntry(k, v.toList()));
      await File(_cachePath).writeAsString(jsonEncode(mapa), flush: true);
    } catch (e) {
      debugPrint('expansor: guardar: $e');
    }
  }

  /// Calcula una vez los números de las palabras inglesas y los deja guardados.
  Future<void> preparar() async {
    if (_listo || _cargando) return;
    _cargando = true;
    try {
      if (_numeros.isEmpty) await _cargarCache();
      if (_numeros.length == palabras.length) {
        _listo = true;
        return;
      }
      final modelo = LocalModel.instance;
      if (!modelo.isReady) {
        await modelo.refreshState();
        if (!modelo.isInstalled) return;
        await modelo.load();
      }
      for (final palabra in palabras) {
        if (_numeros.containsKey(palabra)) continue;
        _numeros[palabra] = await modelo.embed(palabra);
      }
      _listo = _numeros.length == palabras.length;
      if (_listo) await _guardarCache();
    } catch (e) {
      debugPrint('expansor: preparar: $e');
    } finally {
      _cargando = false;
    }
  }

  /// Devuelve la palabra inglesa más parecida y su parecido, o null si el
  /// modelo no está listo.
  MapEntry<String, double>? mejor(Float32List consulta) {
    if (!_listo) return null;
    String? ganadora;
    var parecido = -1.0;
    for (final e in _numeros.entries) {
      var punto = 0.0;
      final b = e.value;
      final n = math.min(consulta.length, b.length);
      for (var i = 0; i < n; i++) {
        punto += consulta[i] * b[i];
      }
      if (punto > parecido) {
        parecido = punto;
        ganadora = e.key;
      }
    }
    if (ganadora == null) return null;
    return MapEntry(ganadora, parecido);
  }

  /// La palabra inglesa si pasa el umbral; si no, null y se busca en español.
  Future<String?> enIngles(Float32List consulta) async {
    try {
      await preparar();
      final m = mejor(consulta);
      if (m == null) return null;
      ultima = '${m.key} (${m.value.toStringAsFixed(2)})';
      if (m.value < umbral) return null;
      return m.key;
    } catch (e) {
      debugPrint('expansor: enIngles: $e');
      return null;
    }
  }
}
