import 'dart:convert';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/personas.dart';
import 'package:aves/backup/vision.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Una entrada de Descubrir: un montón de fotos que la app reconoce sola.
class Categoria {
  final String id;
  final String nombre;
  final String pista;

  const Categoria(this.id, this.nombre, this.pista);
}

/// Descubrir: lo que la app reconoce en las fotos sin que él escriba nada.
///
/// Dos clases de categorías:
///  - las que salen de lo que ya está guardado de cada foto (la carpeta, el
///    nombre del archivo, el texto que se leyó dentro de la foto, las caras);
///  - las que salen de mirar la foto con el etiquetador de Google que va
///    dentro de la app (comida, animales, vehículos, paisajes).
///
/// Nada sale del teléfono. Lo único que se guarda es la lista de etiquetas de
/// cada foto y lo que él saca a mano.
class Descubrir extends ChangeNotifier {
  static const _prefsEtiquetas = 'galeria.descubrir.etiquetas';
  static const _prefsQuitadas = 'galeria.descubrir.quitadas';

  static const capturas = Categoria('capturas', 'Capturas de pantalla', 'Lo que se capturó en la pantalla');
  static const documentos = Categoria('documentos', 'Documentos y notas', 'Papeles con texto: notas, contratos, apuntes');
  static const tarjetas = Categoria('tarjetas', 'Tarjetas de visita', 'Con teléfono o correo escrito');
  static const recibos = Categoria('recibos', 'Recibos', 'Con total, factura o cambio');
  static const bebes = Categoria('bebes', 'Bebés', 'De las personas que llamaste bebé');
  static const comidas = Categoria('comidas', 'Comida', 'Platos y bebidas');
  static const animales = Categoria('animales', 'Mascotas y animales', 'Perros, gatos y otros');
  static const vehiculos = Categoria('vehiculos', 'Vehículos', 'Carros, motos, bicis');
  static const paisajes = Categoria('paisajes', 'Paisajes', 'Cielo, playa, montaña, atardecer');

  static const todas = <Categoria>[
    capturas,
    documentos,
    tarjetas,
    recibos,
    bebes,
    comidas,
    animales,
    vehiculos,
    paisajes,
  ];

  /// Las que necesitan mirar la foto con el etiquetador.
  static const conEtiquetador = <String>{'comidas', 'animales', 'vehiculos', 'paisajes'};

  static final Descubrir instance = Descubrir._();

  Descubrir._();

  /// Etiquetas de cada foto, en minúsculas y en inglés (así las da Google).
  final Map<String, List<String>> _etiquetas = {};

  /// Fotos que él sacó a mano de una categoría.
  final Map<String, Set<String>> _quitadas = {};

  bool _cargado = false;
  bool _mirando = false;
  int _miradas = 0;
  int _porMirar = 0;

  bool get cargado => _cargado;
  bool get mirando => _mirando;
  int get miradas => _miradas;
  int get porMirar => _porMirar;

  /// Cuántas fotos tienen ya etiquetas del etiquetador.
  int get etiquetadas => _etiquetas.length;

  Future<void> cargar() async {
    if (_cargado) return;
    final prefs = await SharedPreferences.getInstance();
    final crudo = prefs.getString(_prefsEtiquetas);
    if (crudo != null && crudo.isNotEmpty) {
      try {
        final mapa = jsonDecode(crudo) as Map<String, Object?>;
        for (final e in mapa.entries) {
          final lista = (e.value as List?)?.map((v) => '$v'.toLowerCase()).toList() ?? const <String>[];
          if (lista.isNotEmpty) _etiquetas[e.key] = lista;
        }
      } catch (_) {
        _etiquetas.clear();
      }
    }
    final crudas = prefs.getString(_prefsQuitadas);
    if (crudas != null && crudas.isNotEmpty) {
      try {
        final mapa = jsonDecode(crudas) as Map<String, Object?>;
        for (final e in mapa.entries) {
          _quitadas[e.key] = (e.value as List?)?.map((v) => '$v').toSet() ?? <String>{};
        }
      } catch (_) {
        _quitadas.clear();
      }
    }
    _cargado = true;
    notifyListeners();
  }

  Future<void> _guardarEtiquetas() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsEtiquetas, jsonEncode(_etiquetas));
  }

  Future<void> _guardarQuitadas() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsQuitadas, jsonEncode(_quitadas.map((k, v) => MapEntry(k, v.toList()))));
  }

  /// Mira las fotos que todavía no tienen etiquetas. Va de una en una para no
  /// calentar el teléfono ni gastar batería de golpe.
  Future<void> mirarTodas({int limite = 400}) async {
    if (_mirando) return;
    await cargar();
    final pendientes = IndexEngine.instance.photos.where((p) => !_etiquetas.containsKey(p.path)).take(limite).toList();
    if (pendientes.isEmpty) return;
    _mirando = true;
    _miradas = 0;
    _porMirar = pendientes.length;
    notifyListeners();
    try {
      for (final foto in pendientes) {
        try {
          final leidas = await Vision.etiquetas(foto.path);
          _etiquetas[foto.path] = leidas
              .where((e) => e.confianza >= 0.5)
              .map((e) => e.nombre.toLowerCase())
              .toList();
        } catch (_) {
          // si una foto falla, se prueba la próxima vez
        }
        _miradas++;
        if (_miradas % 10 == 0) notifyListeners();
      }
      await _guardarEtiquetas();
    } finally {
      _mirando = false;
      notifyListeners();
    }
  }

  /// Las fotos de una categoría, como rutas.
  Set<String> fotosDe(Categoria categoria) {
    final salida = <String>{};
    final fuera = _quitadas[categoria.id] ?? const <String>{};
    for (final foto in IndexEngine.instance.photos) {
      if (fuera.contains(foto.path)) continue;
      if (_entra(categoria, foto)) salida.add(foto.path);
    }
    return salida;
  }

  int cuantas(Categoria categoria) => fotosDe(categoria).length;

  /// Saca una foto de una categoría (él dijo que no va ahí).
  Future<void> sacar(Categoria categoria, String ruta) async {
    (_quitadas[categoria.id] ??= <String>{}).add(ruta);
    await _guardarQuitadas();
    notifyListeners();
  }

  bool _entra(Categoria categoria, IndexedPhoto foto) {
    switch (categoria.id) {
      case 'capturas':
        return _esCaptura(foto);
      case 'documentos':
        return _esDocumento(foto);
      case 'tarjetas':
        return _esTarjeta(foto);
      case 'recibos':
        return _esRecibo(foto);
      case 'bebes':
        return _esBebe(foto.path);
      case 'comidas':
        return _porEtiqueta(foto.path, _palabrasComida);
      case 'animales':
        return _porEtiqueta(foto.path, _palabrasAnimales);
      case 'vehiculos':
        return _porEtiqueta(foto.path, _palabrasVehiculos);
      case 'paisajes':
        return _porEtiqueta(foto.path, _palabrasPaisajes);
      default:
        return false;
    }
  }

  // --- las que salen de lo que ya está guardado ---

  bool _esCaptura(IndexedPhoto foto) {
    final ruta = foto.path.toLowerCase();
    final nombre = foto.name.toLowerCase();
    final album = foto.album.toLowerCase();
    if (ruta.contains('/screenshots/') || ruta.contains('/screen shots/')) return true;
    if (album.contains('captura') || album.contains('screenshot')) return true;
    for (final principio in const ['screenshot', 'screen shot', 'screen_shot', 'captura de pantalla', 'captura_pantalla', 'screenshot_']) {
      if (nombre.startsWith(principio)) return true;
    }
    return false;
  }

  bool _esDocumento(IndexedPhoto foto) {
    final texto = foto.texto.trim();
    if (texto.length < 80) return false;
    return !_esRecibo(foto);
  }

  bool _esTarjeta(IndexedPhoto foto) {
    final texto = foto.texto.trim();
    if (texto.isEmpty || texto.length > 400) return false;
    final correo = RegExp(r'[\w.+-]+@[\w-]+\.[\w.]{2,}');
    final telefono = RegExp(r'(\+?\d[\d\s().-]{7,}\d)');
    return correo.hasMatch(texto) || telefono.hasMatch(texto);
  }

  bool _esRecibo(IndexedPhoto foto) {
    final texto = _sinAcentos(foto.texto.toLowerCase());
    if (texto.length < 20) return false;
    var golpes = 0;
    for (final palabra in _palabrasRecibo) {
      if (texto.contains(palabra)) golpes++;
    }
    return golpes >= 2;
  }

  bool _esBebe(String ruta) {
    for (final persona in Personas.instance.lista) {
      final nombre = persona.etiqueta.toLowerCase();
      if (!nombre.contains('beb')) continue;
      if (Personas.instance.fotosDe(persona).contains(ruta)) return true;
    }
    return false;
  }

  // --- las que salen de mirar la foto ---

  bool _porEtiqueta(String ruta, Set<String> palabras) {
    final etiquetas = _etiquetas[ruta];
    if (etiquetas == null || etiquetas.isEmpty) return false;
    for (final etiqueta in etiquetas) {
      for (final palabra in palabras) {
        if (etiqueta.contains(palabra)) return true;
      }
    }
    return false;
  }

  static String _sinAcentos(String texto) {
    const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const sin = 'aaaaaeeeeiiiiooooouuuunc';
    final buffer = StringBuffer();
    for (var i = 0; i < texto.length; i++) {
      final letra = texto[i];
      final pos = con.indexOf(letra);
      buffer.write(pos >= 0 ? sin[pos] : letra);
    }
    return buffer.toString();
  }

  static const _palabrasRecibo = <String>[
    'total', 'subtotal', 'iva', 'factura', 'recibo', 'cambio', 'efectivo', 'tarjeta',
    'propina', 'impuesto', 'fecha', 'caja', 'cliente', 'articulo', 'cantidad', 'precio',
    'descuento', 'pago', 'bs', 'usd', 'gracias por su compra',
  ];

  static const _palabrasComida = <String>{
    'food', 'dish', 'cuisine', 'fast food', 'dessert', 'pizza', 'bread', 'cake', 'fruit',
    'vegetable', 'meal', 'breakfast', 'hamburger', 'sandwich', 'salad', 'coffee', 'drink',
    'beverage', 'sushi', 'pasta', 'meat', 'seafood', 'snack', 'bakery', 'ice cream',
    'chocolate', 'restaurant', 'baked goods', 'cookie', 'cheese', 'soup', 'rice', 'noodle',
    'juice', 'tea', 'wine', 'beer', 'cocktail', 'smoothie',
  };

  static const _palabrasAnimales = <String>{
    'dog', 'cat', 'pet', 'mammal', 'puppy', 'kitten', 'bird', 'fish', 'horse', 'animal',
    'wildlife', 'cow', 'sheep', 'insect', 'reptile', 'rodent', 'rabbit', 'duck', 'parrot',
  };

  static const _palabrasVehiculos = <String>{
    'car', 'vehicle', 'transport', 'automobile', 'motorcycle', 'bicycle', 'bike', 'truck',
    'bus', 'boat', 'ship', 'airplane', 'aircraft', 'train', 'wheel', 'tire', 'van',
  };

  static const _palabrasPaisajes = <String>{
    'sky', 'cloud', 'beach', 'mountain', 'sunset', 'sunrise', 'landscape', 'sea', 'ocean',
    'lake', 'river', 'forest', 'tree', 'field', 'snow', 'horizon', 'hill', 'valley',
    'waterfall', 'nature', 'scenery', 'coast', 'desert', 'island',
  };
}
