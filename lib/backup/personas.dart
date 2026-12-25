import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/vision.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Una cara concreta dentro de una foto: qué foto y qué cara de esa foto.
class CaraDeFoto {
  final String fotoId;
  final int indice;

  const CaraDeFoto(this.fotoId, this.indice);

  String get clave => '$fotoId#$indice';

  static CaraDeFoto? desdeClave(String clave) {
    final corte = clave.lastIndexOf('#');
    if (corte <= 0 || corte == clave.length - 1) return null;
    final indice = int.tryParse(clave.substring(corte + 1));
    if (indice == null) return null;
    return CaraDeFoto(clave.substring(0, corte), indice);
  }
}

/// Dónde mirar para sacar la cara de una foto: la ruta y el centro de la cara
/// en tanto por uno (0 a 1) sobre la foto entera.
class RetratoDePersona {
  final String ruta;
  final double x;
  final double y;

  const RetratoDePersona(this.ruta, this.x, this.y);
}

/// Una persona: las caras que se parecen entre sí y el nombre que le puso Toby.
class Persona {
  final int id;
  String? nombre;
  final Set<String> caras = {};

  Persona(this.id, {this.nombre});

  String get etiqueta {
    final limpio = nombre?.trim() ?? '';
    return limpio.isEmpty ? 'Persona $id' : limpio;
  }

  bool get tieneNombre => (nombre?.trim() ?? '').isNotEmpty;
}

/// Agrupa las caras de las fotos ya preparadas y recuerda lo que Toby toca.
///
/// Todo pasa en el teléfono: las firmas ya están en el índice, y lo único que
/// se guarda es el reparto (qué cara es de quién) y los nombres. Así, cuando
/// une o separa a mano, eso no se pierde al volver a agrupar: solo se reparten
/// las caras nuevas, lo que él tocó no se mueve.
class Personas extends ChangeNotifier {
  static const _prefsKey = 'galeria.personas.reparto';

  /// El mismo parecido que usa OpenCV con SFace para decir que dos caras son
  /// la misma persona.
  static const umbral = Vision.samePersonThreshold;

  static final Personas instance = Personas._();

  Personas._();

  final List<Persona> lista = [];

  /// Caras que él sacó de una persona y no deben volver a entrar solas.
  final Set<String> excluidas = {};

  final Map<String, Float32List> _firmas = {};
  final Map<String, String> _rutas = {};
  final Map<String, List<double>> _cajas = {};

  int _siguienteId = 1;
  bool agrupando = false;
  bool cargado = false;
  String mensaje = '';

  int get totalCaras => _firmas.length;
  int get totalFotos => _rutas.length;

  /// Vuelve a agrupar con las caras que hay en el índice. Las caras nuevas se
  /// reparten; las que ya estaban asignadas se quedan donde están.
  Future<void> agrupar(List<IndexedPhoto> fotos) async {
    if (agrupando) return;
    agrupando = true;
    mensaje = 'Agrupando caras…';
    notifyListeners();
    try {
      _firmas.clear();
      _rutas.clear();
      _cajas.clear();
      for (final foto in fotos) {
        _rutas[foto.id] = foto.path;
        for (var i = 0; i < foto.caras.length; i++) {
          final clave = '${foto.id}#$i';
          _firmas[clave] = foto.caras[i];
          if (i < foto.cajas.length) _cajas[clave] = foto.cajas[i];
        }
      }
      if (!cargado) await _cargar();
      // las caras de fotos que ya no están se van
      for (final persona in lista) {
        persona.caras.removeWhere((clave) => !_firmas.containsKey(clave));
      }
      excluidas.removeWhere((clave) => !_firmas.containsKey(clave));
      lista.removeWhere((p) => p.caras.isEmpty && !p.tieneNombre);
      final asignadas = <String>{};
      for (final persona in lista) {
        asignadas.addAll(persona.caras);
      }
      for (final clave in _firmas.keys) {
        if (asignadas.contains(clave) || excluidas.contains(clave)) continue;
        final firma = _firmas[clave];
        if (firma == null) continue;
        final persona = _buscar(firma) ?? _nueva();
        persona.caras.add(clave);
      }
      _ordenar();
      await _guardar();
      mensaje = lista.isEmpty
          ? 'Todavía no hay caras. Primero hay que preparar las fotos.'
          : '${lista.length} ${lista.length == 1 ? "persona" : "personas"}, $totalCaras caras en $totalFotos fotos.';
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
    var mejorParecido = umbral;
    for (final persona in lista) {
      if (persona.caras.isEmpty) continue;
      final parecido = _cosine(firma, _centro(persona));
      if (parecido >= mejorParecido) {
        mejorParecido = parecido;
        mejor = persona;
      }
    }
    return mejor;
  }

  Persona _nueva() {
    final persona = Persona(_siguienteId);
    _siguienteId += 1;
    lista.add(persona);
    return persona;
  }

  Float32List _centro(Persona persona) {
    final suma = Float32List(Vision.faceDimension);
    var cuantas = 0;
    for (final clave in persona.caras) {
      final firma = _firmas[clave];
      if (firma == null || firma.length != suma.length) continue;
      for (var i = 0; i < suma.length; i++) {
        suma[i] += firma[i];
      }
      cuantas++;
    }
    if (cuantas == 0) return suma;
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

  static double _cosine(Float32List a, Float32List b) {
    if (a.length != b.length) return 0;
    var suma = 0.0;
    for (var i = 0; i < a.length; i++) {
      suma += a[i] * b[i];
    }
    return suma;
  }

  void _ordenar() {
    lista.sort((a, b) {
      final porCaras = b.caras.length.compareTo(a.caras.length);
      return porCaras != 0 ? porCaras : a.id.compareTo(b.id);
    });
  }

  /// Las fotos de una persona, como rutas que la galería entiende.
  Set<String> fotosDe(Persona persona) {
    final salida = <String>{};
    for (final clave in persona.caras) {
      final cara = CaraDeFoto.desdeClave(clave);
      if (cara == null) continue;
      final ruta = _rutas[cara.fotoId];
      if (ruta != null && ruta.isNotEmpty) salida.add(ruta);
    }
    return salida;
  }

  /// De dónde sacar la cara para enseñarla en la lista.
  RetratoDePersona? retratoDe(Persona persona) {
    for (final clave in persona.caras) {
      final cara = CaraDeFoto.desdeClave(clave);
      if (cara == null) continue;
      final ruta = _rutas[cara.fotoId];
      if (ruta == null || ruta.isEmpty) continue;
      final caja = _cajas[clave];
      if (caja != null && caja.length == 4) {
        final x = ((caja[0] + caja[2]) / 2).clamp(0.0, 1.0);
        final y = ((caja[1] + caja[3]) / 2).clamp(0.0, 1.0);
        return RetratoDePersona(ruta, x, y);
      }
      // sin caja (fotos preparadas con una versión anterior): la cara suele
      // estar arriba y en el medio
      return RetratoDePersona(ruta, 0.5, 0.35);
    }
    return null;
  }

  /// Cuántas fotos tiene una persona.
  int fotosDeUna(Persona persona) => fotosDe(persona).length;

  /// La persona cuyo nombre coincide con lo que escribio, para que al escribir
  /// su nombre salgan sus fotos y no haya que tocar una sugerencia.
  Persona? porNombre(String consulta) {
    final buscado = _sinAcentos(consulta.trim().toLowerCase());
    if (buscado.isEmpty) return null;
    for (final persona in lista) {
      if (!persona.tieneNombre) continue;
      final nombre = _sinAcentos(persona.etiqueta.toLowerCase());
      if (nombre.contains(buscado)) return persona;
      for (final trozo in nombre.split(RegExp(r'\s+'))) {
        if (trozo.length >= 3 && trozo == buscado) return persona;
      }
    }
    return null;
  }

  static String _sinAcentos(String texto) {
    const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const sin = 'aaaaaeeeeiiiiooooouuuunc';
    final salida = StringBuffer();
    for (final letra in texto.split('')) {
      final i = con.indexOf(letra);
      salida.write(i >= 0 ? sin[i] : letra);
    }
    return salida.toString();
  }

  Future<void> ponerNombre(Persona persona, String nombre) async {
    final limpio = nombre.trim();
    persona.nombre = limpio.isEmpty ? null : limpio;
    notifyListeners();
    await _guardar();
  }

  /// Junta dos personas en una: las caras de [otra] pasan a [persona].
  Future<void> unir(Persona persona, Persona otra) async {
    if (persona.id == otra.id) return;
    persona.caras.addAll(otra.caras);
    if (!persona.tieneNombre && otra.tieneNombre) persona.nombre = otra.nombre;
    lista.remove(otra);
    _ordenar();
    notifyListeners();
    await _guardar();
  }

  /// Saca una foto entera de una persona: sus caras no vuelven a entrar solas.
  Future<void> separarFoto(Persona persona, String fotoId) async {
    final fuera = <String>[];
    for (final clave in persona.caras) {
      final cara = CaraDeFoto.desdeClave(clave);
      if (cara != null && cara.fotoId == fotoId) fuera.add(clave);
    }
    for (final clave in fuera) {
      persona.caras.remove(clave);
      excluidas.add(clave);
    }
    lista.removeWhere((p) => p.caras.isEmpty && !p.tieneNombre);
    _ordenar();
    notifyListeners();
    await _guardar();
  }

  Future<void> _cargar() async {
    cargado = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final crudo = prefs.getString(_prefsKey);
      if (crudo == null || crudo.isEmpty) return;
      final datos = jsonDecode(crudo);
      if (datos is! Map) return;
      final siguiente = datos['siguiente'];
      if (siguiente is int && siguiente > 0) _siguienteId = siguiente;
      final personas = datos['personas'];
      if (personas is List) {
        for (final fila in personas) {
          if (fila is! Map) continue;
          final id = fila['id'];
          if (id is! int) continue;
          final nombre = fila['nombre'];
          final persona = Persona(id, nombre: nombre is String ? nombre : null);
          final caras = fila['caras'];
          if (caras is List) {
            for (final clave in caras.whereType<String>()) {
              persona.caras.add(clave);
            }
          }
          if (persona.caras.isNotEmpty || persona.tieneNombre) lista.add(persona);
          if (id >= _siguienteId) _siguienteId = id + 1;
        }
      }
      final fuera = datos['excluidas'];
      if (fuera is List) excluidas.addAll(fuera.whereType<String>());
    } catch (e) {
      debugPrint('personas: cargar: $e');
    }
  }

  Future<void> _guardar() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final personas = <Map<String, Object?>>[];
      for (final persona in lista) {
        personas.add({
          'id': persona.id,
          'nombre': persona.nombre,
          'caras': persona.caras.toList(),
        });
      }
      final datos = {
        'siguiente': _siguienteId,
        'personas': personas,
        'excluidas': excluidas.toList(),
      };
      await prefs.setString(_prefsKey, jsonEncode(datos));
    } catch (e) {
      debugPrint('personas: guardar: $e');
    }
  }
}
