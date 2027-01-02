import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aves/backup/expansor.dart';
import 'package:aves/backup/index_model.dart';
import 'package:aves/backup/opus.dart';
import 'package:aves/backup/vision.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as imga;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Configuración del servidor de inteligencia.
class IndexConfig {
  static const defaultServerUrl = 'https://galeria-indice.avisos-prueba-zs2gdg.workers.dev';
  /// Cupo de fotos por día. Cloudflare regala 10.000 neuronas al día y una
  /// foto cuesta 0,04: dan 250.000 fotos. Se deja en 25.000 (una décima
  /// parte) para no acercarse nunca al límite.
  static const defaultDailyLimit = 25000;

  bool enabled;
  String serverUrl;
  String secret;
  int dailyLimit;

  /// Solo preparar fotos con wifi, para no gastar datos móviles.
  bool soloWifi;

  IndexConfig({
    this.enabled = false,
    this.serverUrl = defaultServerUrl,
    this.secret = '',
    this.dailyLimit = defaultDailyLimit,
    this.soloWifi = true,
  });

  bool get isConfigured => serverUrl.trim().isNotEmpty && secret.trim().isNotEmpty;

  Map<String, Object?> encode() => {
        'enabled': enabled,
        'serverUrl': serverUrl,
        'secret': secret,
        'dailyLimit': dailyLimit,
        'soloWifi': soloWifi,
      };

  static IndexConfig decode(Object? raw) {
    if (raw is! Map) return IndexConfig();
    return IndexConfig(
      enabled: raw['enabled'] == true,
      serverUrl: raw['serverUrl'] is String ? raw['serverUrl'] as String : defaultServerUrl,
      secret: raw['secret'] is String ? raw['secret'] as String : '',
      dailyLimit: _limite(raw['dailyLimit']),
      soloWifi: raw['soloWifi'] is bool ? raw['soloWifi'] as bool : true,
    );
  }
}

/// Una foto ya convertida en números.
class IndexedPhoto {
  final String id;
  final String path;
  final String name;
  final String album;
  final int takenAtMillis;
  final Float32List vector;

  /// Firmas de las caras que salen en la foto (128 numeros cada una).
  final List<Float32List> caras;

  /// La caja de cada cara en tanto por uno sobre la foto, para poder recortar
  /// la cara y enseñarla en la lista de personas.
  final List<List<double>> cajas;

  /// Texto escrito dentro de la foto (un cartel, un recibo, una matricula).
  final String texto;

  /// Contenido de los codigos QR de la foto.
  final List<String> codigos;

  const IndexedPhoto({
    required this.id,
    required this.path,
    required this.name,
    required this.album,
    required this.takenAtMillis,
    required this.vector,
    this.caras = const [],
    this.cajas = const [],
    this.texto = '',
    this.codigos = const [],
  });

  IndexedPhoto copyWith({List<Float32List>? caras, List<List<double>>? cajas, String? texto, List<String>? codigos}) => IndexedPhoto(
        id: id,
        path: path,
        name: name,
        album: album,
        takenAtMillis: takenAtMillis,
        vector: vector,
        caras: caras ?? this.caras,
        cajas: cajas ?? this.cajas,
        texto: texto ?? this.texto,
        codigos: codigos ?? this.codigos,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'path': path,
        'name': name,
        'album': album,
        'takenAt': takenAtMillis,
        'vector': vector.toList(),
        if (caras.isNotEmpty) 'caras': caras.map((c) => c.toList()).toList(),
        if (cajas.isNotEmpty) 'cajas': cajas,
        if (texto.isNotEmpty) 'texto': texto,
        if (codigos.isNotEmpty) 'codigos': codigos,
      };

  static IndexedPhoto? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final v = raw['vector'];
    if (v is! List || v.length != IndexEngine.dimension) return null;
    return IndexedPhoto(
      id: raw['id'] as String? ?? '',
      path: raw['path'] as String? ?? '',
      name: raw['name'] as String? ?? '',
      album: raw['album'] as String? ?? '',
      takenAtMillis: raw['takenAt'] is int ? raw['takenAt'] as int : 0,
      vector: Float32List.fromList(v.map((e) => (e as num).toDouble()).toList()),
      caras: (raw['caras'] as List?)
              ?.whereType<List>()
              .map((c) => Float32List.fromList(c.map((e) => (e as num).toDouble()).toList()))
              .toList() ??
          const [],
      cajas: (raw['cajas'] as List?)
              ?.whereType<List>()
              .map((c) => c.map((e) => (e as num).toDouble()).toList())
              .toList() ??
          const [],
      texto: raw['texto'] as String? ?? '',
      codigos: (raw['codigos'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

/// Error con un mensaje que se puede enseñar tal cual.
class IndexFailure implements Exception {
  final String message;
  const IndexFailure(this.message);
  @override
  String toString() => message;
}

/// Motor de la inteligencia: manda miniaturas al servidor, guarda los números
/// en el teléfono y busca comparando números. El servidor no guarda nada.
int _limite(Object? raw) {
  final valor = raw is int ? raw : null;
  // el tope viejo de 200 se cambia solo por el nuevo
  if (valor == null || valor <= 200) return IndexConfig.defaultDailyLimit;
  return valor;
}

class IndexEngine extends ChangeNotifier {
  static const dimension = 768;
  static const _configKey = 'galeria_maiz_index_config';
  static const _vectorsKey = 'galeria_maiz_index_vectors';
  static const _counterKey = 'galeria_maiz_index_counter';
  static const batchSize = 25; // el servidor acepta hasta 25 por tanda
  /// Ancho de la miniatura que va al servidor. Con 256 px se perdía el detalle
  /// de lo pequeño (un cartel, una matrícula, un objeto en una escena grande);
  /// 512 px entra igual de bien en el servidor y se nota en la búsqueda.
  static const thumbnailWidth = 512;

  static final IndexEngine instance = IndexEngine._();

  IndexEngine._();

  IndexConfig config = IndexConfig();
  final Map<String, IndexedPhoto> _photos = {};
  bool _loaded = false;
  bool running = false;

  /// Se pone en true para parar en el acto lo que esté indexando.
  bool detener = false;
  String? lastMessage;

  /// Lo que pasó en la última búsqueda, cuando hay que explicarlo.
  String? lastSearchNote;

  /// Los primeros de la última búsqueda, con su puntaje, para la pantalla.
  List<MapEntry<String, double>> lastSearchTop = const [];

  /// Aviso cuando el índice no se pudo guardar en el teléfono.
  String? saveError;

  /// Fotos que no se pudieron preparar y por qué. Se recuerdan para no
  /// repetirlas en cada tanda: si no, el indexado se queda atascado en ellas.
  final Map<String, String> fallidas = {};
  static const _fallidasKey = 'galeria_maiz_index_fallidas';

  int doneToday = 0;
  int failedToday = 0;

  /// Avance de la tanda que se está preparando ahora mismo.
  int progresoHechas = 0;
  int progresoTotal = 0;
  String _counterDate = '';

  bool get isLoaded => _loaded;
  int get total => _photos.length;

  /// Fotos que además tienen números de verdad guardados.
  int get conNumeros => _photos.values.where((p) => _norma(p.vector) > 0).length;

  static double _norma(Float32List v) {
    var suma = 0.0;
    for (final x in v) {
      suma += x * x;
    }
    return suma;
  }
  List<IndexedPhoto> get photos => _photos.values.toList();

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final rawConfig = prefs.getString(_configKey);
    if (rawConfig != null) {
      try {
        config = IndexConfig.decode(jsonDecode(rawConfig));
      } catch (e) {
        debugPrint('index: config ilegible: $e');
      }
    }
    final rawFallidas = prefs.getString(_fallidasKey);
    if (rawFallidas != null) {
      try {
        final mapa = jsonDecode(rawFallidas);
        if (mapa is Map) {
          for (final e in mapa.entries) {
            fallidas[e.key as String] = e.value as String? ?? '';
          }
        }
      } catch (e) {
        debugPrint('index: fallidas ilegibles: $e');
      }
    }
    final rawVectors = prefs.getString(_vectorsKey);
    if (rawVectors != null) {
      try {
        final list = jsonDecode(rawVectors);
        if (list is List) {
          for (final item in list) {
            final photo = IndexedPhoto.fromJson(item);
            if (photo != null && photo.id.isNotEmpty) _photos[photo.id] = photo;
          }
        }
      } catch (e) {
        debugPrint('index: vectores ilegibles: $e');
      }
    }
    _loadCounter(prefs);
    _loaded = true;
    notifyListeners();
  }

  void _loadCounter(SharedPreferences prefs) {
    final raw = prefs.getString(_counterKey);
    final today = _today();
    if (raw == null) {
      _counterDate = today;
      return;
    }
    try {
      final map = jsonDecode(raw) as Map;
      _counterDate = map['date'] as String? ?? today;
      if (_counterDate == today) {
        doneToday = map['done'] as int? ?? 0;
        failedToday = map['failed'] as int? ?? 0;
      } else {
        _counterDate = today;
        doneToday = 0;
        failedToday = 0;
      }
    } catch (e) {
      _counterDate = today;
    }
  }

  static String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> saveConfig() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_configKey, jsonEncode(config.encode()));
    notifyListeners();
  }

  Future<void> _saveVectors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _photos.values.map((v) => v.toJson()).toList();
      await prefs.setString(_vectorsKey, jsonEncode(list));
      saveError = null;
    } catch (e) {
      // si el teléfono no puede guardar el índice, hay que decirlo: si no, la
      // app diría que todo está preparado y la búsqueda no tendría con qué
      saveError = 'No se pudo guardar el índice en el teléfono ($e).';
      debugPrint('index: $saveError');
    }
  }

  Future<void> _saveFallidas() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_fallidasKey, jsonEncode(fallidas));
    } catch (e) {
      debugPrint('index: no se pudieron guardar las fallidas: $e');
    }
  }

  /// Para que él pueda volver a intentarlo con las que fallaron.
  Future<void> reintentarFallidas() async {
    fallidas.clear();
    await _saveFallidas();
    notifyListeners();
  }

  Future<void> _saveCounter() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_counterKey, jsonEncode({'date': _counterDate, 'done': doneToday, 'failed': failedToday}));
  }

  void resetCounterIfNewDay() {
    final today = _today();
    if (_counterDate != today) {
      _counterDate = today;
      doneToday = 0;
      failedToday = 0;
    }
  }

  /// Identificador estable de una foto sin leer el archivo entero.
  static String idFor(String path, int mtimeMillis, int size) {
    return sha256.convert(utf8.encode('$path|$mtimeMillis|$size')).toString();
  }

  Future<bool> testServer() async {
    final client = _client;
    if (client == null) throw const IndexFailure('Falta la dirección o el secreto del servidor.');
    final res = await client.get(Uri.parse('${config.serverUrl.trim()}/api/v1/estado')).timeout(const Duration(seconds: 20));
    if (res.statusCode == 401) throw const IndexFailure('El servidor respondió: secreto incorrecto.');
    if (res.statusCode != 200) throw IndexFailure('El servidor respondió ${res.statusCode}.');
    final body = jsonDecode(res.body) as Map<String, Object?>;
    if (body['dimension'] != dimension) {
      throw IndexFailure('El servidor usa ${body['dimension']} números y la app espera $dimension.');
    }
    lastMessage = 'Servidor listo: ${body['motor']}, ${body['dimension']} números.';
    notifyListeners();
    return true;
  }

  http.Client? get _client {
    if (!config.isConfigured) return null;
    return _AuthClient(config.secret.trim());
  }

  /// Indexa hasta el límite diario. Devuelve cuántas fotos nuevas quedaron listas.
  Future<int> indexNow(List<IndexCandidate> candidates) async {
    if (running) return 0;
    await load();
    resetCounterIfNewDay();
    if (!config.isConfigured) throw const IndexFailure('Falta configurar el servidor de inteligencia.');
    running = true;
    detener = false;
    lastMessage = 'Preparando miniaturas…';
    notifyListeners();

    var added = 0;
    try {
      final pending = candidates.where((v) => !_photos.containsKey(v.id)).toList();
      if (pending.isEmpty) {
        lastMessage = 'No hay fotos nuevas que indexar.';
        return 0;
      }
      final cupo = math.max(0, config.dailyLimit - doneToday);
      if (cupo == 0) {
        lastMessage = 'Cupo de hoy alcanzado (${config.dailyLimit} fotos). Sigue mañana.';
        return 0;
      }
      final todo = pending.take(cupo).toList();
      for (var start = 0; start < todo.length; start += batchSize) {
        if (detener) {
          lastMessage = 'Parado.';
          break;
        }
        final lote = todo.skip(start).take(batchSize).toList();
        progresoTotal = todo.length;
        progresoHechas = start;
        lastMessage = 'Indexando ${start + 1} a ${math.min(start + lote.length, todo.length)} de ${todo.length}…';
        notifyListeners();
        final items = <Map<String, Object?>>[];
        final byId = <String, IndexCandidate>{};
        for (final c in lote) {
          final bytes = await _thumbnailBytes(c.path);
          if (bytes == null) {
            failedToday++;
            fallidas[c.id] = 'no se pudo leer la foto';
            continue;
          }
          items.add({
            'sha': c.id,
            'nombre': c.name,
            'album': c.album,
            'miniatura': base64Encode(bytes),
            'mime': 'image/jpeg',
          });
          byId[c.id] = c;
        }
        if (items.isEmpty) continue;
        final res = await _post('/api/v1/fotos', {'items': items});
        final resultados = (res['resultados'] as List?) ?? const [];
        for (final r in resultados) {
          final map = r as Map;
          final id = map['sha'] as String?;
          final vector = map['vector'];
          final c = id == null ? null : byId[id];
          if (c == null || vector is! List || vector.length != dimension) continue;
          final base = IndexedPhoto(
            id: c.id,
            path: c.path,
            name: c.name,
            album: c.album,
            takenAtMillis: c.takenAtMillis,
            vector: Float32List.fromList(vector.map((e) => (e as num).toDouble()).toList()),
          );
          _photos[c.id] = await _conVision(base);
          added++;
          doneToday++;
        }
        progresoHechas = math.min(start + lote.length, todo.length);
        final rechazadas = (res['rechazadas'] as List?) ?? const [];
        for (final r in rechazadas) {
          failedToday++;
          if (r is Map) {
            final id = r['sha'] as String?;
            final motivo = r['motivo'] as String?;
            if (id != null) fallidas[id] = motivo == null || motivo.isEmpty ? 'el servidor la rechazó' : 'el servidor: $motivo';
          }
        }
        await _saveVectors();
        await _saveCounter();
        await _saveFallidas();
        notifyListeners();
      }
      final motivoTop = _motivoMasComun();
      if (added == 0) {
        lastMessage = fallidas.isEmpty
            ? 'No se pudo preparar ninguna foto nueva.'
            : 'No se pudo preparar ninguna: ${fallidas.length} no se pueden preparar${motivoTop.isEmpty ? '' : ' ($motivoTop)'}.';
      } else {
        lastMessage = 'Preparadas $added fotos nuevas. Total: ${_photos.length}.'
            '${fallidas.isEmpty ? '' : ' Quedan ${fallidas.length} que no se pueden preparar${motivoTop.isEmpty ? '' : ' ($motivoTop)'}.'}';
      }
    } on IndexFailure catch (e) {
      lastMessage = e.message;
      rethrow;
    } finally {
      running = false;
      await _saveCounter();
      notifyListeners();
    }
    return added;
  }

  /// El motivo más repetido entre las que no se pudieron preparar.
  String get motivoFallos => _motivoMasComun();

  String _motivoMasComun() {
    if (fallidas.isEmpty) return '';
    final cuenta = <String, int>{};
    for (final motivo in fallidas.values) {
      cuenta[motivo] = (cuenta[motivo] ?? 0) + 1;
    }
    final orden = cuenta.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return orden.first.key;
  }

  /// Busca por texto con TODAS las señales a la vez: el texto escrito en la
  /// foto, los códigos QR, el nombre de la persona que sale y el parecido de
  /// la imagen. Se devuelve un solo ranking, de lo que más se parece a lo que
  /// menos, y no se descarta nada por parecido bajo: si la foto está, sale.
  ///
  /// La frase se pasa a números en el teléfono con el modelo local y, si eso
  /// falla, en el servidor. El texto, los códigos y las caras funcionan aunque
  /// no haya modelo ni internet.
  Future<List<IndexedPhoto>> search(
    String texto, {
    int limit = 60,
    Set<String> carasPorNombre = const {},
  }) async {
    await load();
    final limpio = texto.trim();
    if (limpio.isEmpty || _photos.isEmpty) return const [];
    final aguja = _sinAcentos(limpio.toLowerCase());
    final palabras = aguja.split(RegExp(r'\s+')).where((w) => w.length >= 3).toList();

    final vectores = await _vectoresDeLaFrase(limpio);
    lastSearchNote = vectores.isEmpty
        ? 'No pude convertir «$limpio» en números: el servidor no respondió y el buscador del teléfono no está preparado.'
        : null;
    final media = _mediaVector();

    final puntajes = <IndexedPhoto, double>{};
    for (final p in _photos.values) {
      var puntaje = 0.0;

      // 1) parecido de la imagen con la frase: se queda el mejor de los
      // vectores de la frase (servidor, teléfono y su versión en inglés)
      var parecido = 0.0;
      for (final vector in vectores) {
        final medido = _centeredCos(media, vector, p.vector);
        if (medido > parecido) parecido = medido;
      }
      if (parecido > 0) puntaje += parecido * pesoImagen;

      // 2) lo que dice el papel de la foto
      final escrito = _sinAcentos(p.texto.toLowerCase());
      if (escrito.isNotEmpty) {
        if (escrito.contains(aguja)) {
          puntaje += pesoTexto;
        } else if (palabras.isNotEmpty && palabras.every(escrito.contains)) {
          puntaje += pesoTexto * 0.6;
        }
      }

      // 3) lo que lleva el código
      for (final codigo in p.codigos) {
        if (_sinAcentos(codigo.toLowerCase()).contains(aguja)) {
          puntaje += pesoCodigo;
          break;
        }
      }

      // 4) la persona que sale en la foto
      if (carasPorNombre.contains(p.path)) puntaje += pesoPersona;

      if (puntaje > 0) puntajes[p] = puntaje;
    }

    final ordenados = puntajes.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    lastSearchTop = ordenados.take(5).map((e) => MapEntry(e.key.name, double.parse(e.value.toStringAsFixed(3)))).toList();
    return ordenados.take(limit).map((e) => e.key).toList();
  }

  /// Los números de la frase, por los mismos caminos que los de las fotos:
  /// primero el servidor (es el motor que hizo los de las fotos), después el
  /// del teléfono, y también la frase pasada al inglés, que a veces acierta
  /// más. Se devuelven todos y cada foto se queda con el mejor parecido.
  Future<List<Float32List>> _vectoresDeLaFrase(String limpio) async {
    final salida = <Float32List>[];
    if (config.isConfigured) {
      try {
        salida.add(await _vectorDeTexto(limpio));
        // el servidor es el mismo motor que hizo los números de las fotos: si
        // responde, no se carga el modelo del teléfono y la búsqueda es rápida
        return salida;
      } catch (e) {
        debugPrint('buscar: el servidor no pudo con la frase: $e');
      }
    }
    try {
      final modelo = LocalModel.instance;
      if (!modelo.isReady) {
        await modelo.refreshState();
        if (modelo.isInstalled) await modelo.load();
      }
      if (modelo.isReady) {
        final delTelefono = await modelo.embed(limpio);
        salida.add(delTelefono);
        try {
          var enIngles = await Expansor.instance.enIngles(delTelefono);
          if (enIngles == null && limpio.split(' ').length > 1) {
            enIngles = await Opus.instance.enIngles(limpio);
          }
          if (enIngles != null) salida.add(await modelo.embed(enIngles));
        } catch (e) {
          debugPrint('buscar: el paso al inglés falló: $e');
        }
      }
    } catch (e) {
      debugPrint('buscar: el buscador del teléfono falló: $e');
    }
    return salida;
  }

  /// Para la pantalla: qué hay de verdad en el índice y qué devuelve una
  /// frase, sin adornos. Sirve para no adivinar.
  Future<String> probar(String texto) async {
    await load();
    final lineas = <String>[];
    lineas.add('Fotos en el índice: ${_photos.length}. Con números válidos: $conNumeros.');
    final modelo = LocalModel.instance;
    lineas.add('Buscador del teléfono: ${modelo.isInstalled ? (modelo.isReady ? 'listo' : 'instalado, sin cargar') : 'sin preparar'}.');
    lineas.add('Servidor: ${config.isConfigured ? config.serverUrl : 'sin configurar'}.');
    if (saveError != null) lineas.add(saveError!);
    if (fallidas.isNotEmpty) {
      lineas.add('No se pueden preparar ${fallidas.length}: ${_motivoMasComun()}.');
    }
    if (texto.trim().isEmpty) return lineas.join('\n');
    final encontradas = await search(texto);
    lineas.add('«$texto» → ${encontradas.length} fotos.');
    if (lastSearchNote != null) lineas.add(lastSearchNote!);
    for (final e in lastSearchTop) {
      lineas.add('· ${e.key}: ${e.value}');
    }
    return lineas.join('\n');
  }

  /// Lee la foto en el teléfono: caras, texto escrito y códigos. Si algo falla,
  /// la foto se guarda igual con sus números y se sigue.
  Future<IndexedPhoto> _conVision(IndexedPhoto foto) async {
    try {
      // primer vistazo barato: si la foto no tiene caras, texto ni códigos,
      // no se hace el trabajo fino (que es lo que tarda)
      final rapido = await Vision.vistazo(foto.path);
      if (rapido.vacio) {
        return foto.copyWith(caras: const [], texto: '', codigos: const []);
      }
      await Vision.loadFaceModel(await LocalModel.instance.dirPath());
      // las tres lecturas a la vez, no una detrás de otra
      final futuroCaras = Vision.caras(foto.path);
      final futuroTexto = Vision.texto(foto.path);
      final futuroCodigos = Vision.codigos(foto.path);
      final caras = await futuroCaras;
      final texto = await futuroTexto;
      final codigos = await futuroCodigos;
      return foto.copyWith(
        caras: caras.map((c) => c.firma).toList(),
        cajas: caras.map((c) => c.cajaN).toList(),
        texto: texto,
        codigos: codigos,
      );
    } catch (e) {
      debugPrint('vision: ${foto.name}: $e');
      return foto;
    }
  }

  static String _sinAcentos(String v) {
    const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const sin = 'aaaaaeeeeiiiiooooouuuunc';
    final buffer = StringBuffer();
    for (final rune in v.runes) {
      final c = String.fromCharCode(rune);
      final i = con.indexOf(c);
      buffer.write(i >= 0 ? sin[i] : c);
    }
    return buffer.toString();
  }


  /// Cuánto pesa cada señal en el ranking. El texto de la foto, el código y el
  /// nombre de la persona son pruebas exactas y van delante del parecido, que
  /// es una aproximación: así "Movistar" sale por lo que dice la foto.
  static const pesoImagen = 1.0;
  static const pesoTexto = 1.5;
  static const pesoCodigo = 1.5;
  static const pesoPersona = 2.5;

  Float32List _mediaVector() {
    final suma = Float32List(dimension);
    for (final p in _photos.values) {
      for (var i = 0; i < dimension; i++) {
        suma[i] += p.vector[i];
      }
    }
    return _normalize(suma);
  }

  /// Coseno después de quitar la dirección común (la media).
  static double _centeredCos(Float32List media, Float32List a, Float32List b) {
    var punto = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < a.length; i++) {
      final x = a[i] - media[i];
      final y = b[i] - media[i];
      punto += x * y;
      na += x * x;
      nb += y * y;
    }
    if (na == 0 || nb == 0) return 0;
    return punto / (math.sqrt(na) * math.sqrt(nb));
  }

  Future<Float32List> _vectorDeTexto(String texto) async {
    if (!config.isConfigured) throw const IndexFailure('falta conectar el servidor');
    final res = await _post('/api/v1/texto', {'texto': texto});
    final vector = res['vector'];
    if (vector is! List || vector.length != dimension) {
      throw const IndexFailure('el servidor no devolvió los 768 números');
    }
    return _normalize(Float32List.fromList(vector.map((e) => (e as num).toDouble()).toList()));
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

  Future<Map<String, Object?>> _post(String path, Map<String, Object?> body) async {
    final client = _client;
    if (client == null) throw const IndexFailure('Falta configurar el servidor de inteligencia.');
    final uri = Uri.parse('${config.serverUrl.trim()}$path');
    final res = await client
        .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 90));
    if (res.statusCode == 401) throw const IndexFailure('El servidor rechazó el secreto.');
    if (res.statusCode == 429) throw const IndexFailure('El servidor está al límite hoy. Sigue mañana.');
    if (res.statusCode != 200) {
      throw IndexFailure('El servidor respondió ${res.statusCode}: ${_plain(res.body)}');
    }
    try {
      return jsonDecode(res.body) as Map<String, Object?>;
    } catch (e) {
      throw const IndexFailure('El servidor devolvió algo que no se entiende.');
    }
  }

  static String _plain(String body) {
    try {
      final map = jsonDecode(body) as Map;
      final err = map['error'];
      if (err is Map && err['message'] is String) return err['message'] as String;
    } catch (_) {}
    return body.length > 120 ? '${body.substring(0, 120)}…' : body;
  }

  Future<Uint8List?> _thumbnailBytes(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final original = imga.decodeImage(bytes);
      if (original == null) return null;
      final pequena = imga.copyResize(original, width: thumbnailWidth);
      final jpg = imga.encodeJpg(pequena, quality: 80);
      return Uint8List.fromList(jpg);
    } catch (e) {
      debugPrint('index: miniatura falló para $path: $e');
      return null;
    }
  }

  static double _cosine(Float32List a, Float32List b) {
    var dot = 0.0, na = 0.0, nb = 0.0;
    final n = math.min(a.length, b.length);
    for (var i = 0; i < n; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (math.sqrt(na) * math.sqrt(nb));
  }

  Future<void> forget(String id) async {
    if (_photos.remove(id) != null) {
      await _saveVectors();
      notifyListeners();
    }
  }
}

/// Lo que la app le ofrece al motor: una foto del teléfono.
class IndexCandidate {
  final String id;
  final String path;
  final String name;
  final String album;
  final int takenAtMillis;

  const IndexCandidate({
    required this.id,
    required this.path,
    required this.name,
    required this.album,
    required this.takenAtMillis,
  });
}

/// Cliente HTTP que añade el secreto en cada petición.
class _AuthClient extends http.BaseClient {
  final String secret;
  final http.Client _inner = http.Client();

  _AuthClient(this.secret);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = 'Bearer $secret';
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
