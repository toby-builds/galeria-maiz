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
  static const thumbnailWidth = 256;

  static final IndexEngine instance = IndexEngine._();

  IndexEngine._();

  IndexConfig config = IndexConfig();
  final Map<String, IndexedPhoto> _photos = {};
  bool _loaded = false;
  bool running = false;

  /// Se pone en true para parar en el acto lo que esté indexando.
  bool detener = false;
  String? lastMessage;

  /// Se pone en true cuando la ultima busqueda no encontro nada parecido: la
  /// pantalla lo usa para decir "no hay fotos que se parezcan" en vez de
  /// ensenar la foto mas cercana, que seria inventar.
  bool sinParecido = false;
  int doneToday = 0;
  int failedToday = 0;

  /// Avance de la tanda que se está preparando ahora mismo.
  int progresoHechas = 0;
  int progresoTotal = 0;
  String _counterDate = '';

  bool get isLoaded => _loaded;
  int get total => _photos.length;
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
    final prefs = await SharedPreferences.getInstance();
    final list = _photos.values.map((v) => v.toJson()).toList();
    await prefs.setString(_vectorsKey, jsonEncode(list));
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
        failedToday += rechazadas.length;
        await _saveVectors();
        await _saveCounter();
        notifyListeners();
      }
      lastMessage = added == 0
          ? 'No se pudo indexar ninguna foto nueva.'
          : 'Indexadas $added fotos nuevas. Total: ${_photos.length}.';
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

  /// Busca por texto: la frase se traduce a números EN EL TELÉFONO con el
  /// modelo local y se compara con los números de cada foto. Sin internet.
  Future<List<IndexedPhoto>> search(String texto, {int limit = 30}) async {
    await load();
    final limpio = texto.trim();
    sinParecido = false;
    if (limpio.isEmpty || _photos.isEmpty) return const [];
    // 1) se intenta en el teléfono; 2) si falla, lo traduce el servidor
    Float32List? consulta;
    String? falloTelefono;
    try {
      final modelo = LocalModel.instance;
      if (!modelo.isReady) {
        await modelo.refreshState();
        if (!modelo.isInstalled) {
          throw const ModelFailure('el buscador no está preparado en el teléfono');
        }
        await modelo.load();
      }
      consulta = await modelo.embed(limpio);
    } catch (e) {
      falloTelefono = e is ModelFailure ? e.message : 'el buscador del teléfono no cargó';
      debugPrint('buscar: teléfono falló: $e');
    }
    if (consulta == null) {
      try {
        consulta = await _vectorDeTexto(limpio);
      } catch (e) {
        final porRed = e is IndexFailure ? e.message : 'el servidor no respondió';
        throw IndexFailure('No se pudo buscar. En el teléfono: $falloTelefono. Por internet: $porRed.');
      }
    }
    var vectorConsulta = consulta!;
    // si la frase se parece a una palabra inglesa de fotos, se busca en inglés:
    // medido con 58 fotos, sube el acierto de 6,2 a 8,8 sobre 10 y no gasta nada
    String? enIngles;
    try {
      enIngles = await Expansor.instance.enIngles(vectorConsulta);
    } catch (e) {
      debugPrint('buscar: la expansión al inglés falló: $e');
    }
    // si la frase es larga o no se parece a ninguna palabra conocida, la traduce
    // el traductor de respaldo; si falla o tarda, se sigue en español
    if (enIngles == null && limpio.split(' ').length > 1) {
      try {
        enIngles = await Opus.instance.enIngles(limpio);
        if (enIngles != null) debugPrint('buscar: traducido como "$enIngles"');
      } catch (e) {
        debugPrint('buscar: el traductor de respaldo falló: $e');
      }
    }
    if (enIngles != null && LocalModel.instance.isReady) {
      try {
        vectorConsulta = await LocalModel.instance.embed(enIngles);
      } catch (e) {
        debugPrint('buscar: no se pudo pasar la frase inglesa a números: $e');
      }
    }
    // este modelo pone todo muy junto: se quita la dirección común a todas las
    // fotos y se compara lo que queda. Es lo que separa un perro de un carro.
    final media = _mediaVector();
    final puntuados = _photos.values
        .map((p) => MapEntry(p, _centeredCos(media, vectorConsulta, p.vector)))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // corte que se adapta: cerca de la mejor Y por encima de un piso. Con un
    // número fijo, "comida" devolvía una sola foto y "playa" ninguna.
    final mejor = puntuados.isEmpty ? 0.0 : puntuados.first.value;
    puntuados.removeWhere((e) => e.value < mejor - margenBusqueda || e.value < pisoBusqueda);
    // además de por parecido, por lo que dice el papel y por lo que lleva el código
    final aguja = _sinAcentos(limpio.toLowerCase());
    final porTexto = _photos.values.where((p) {
      final escrito = _sinAcentos(p.texto.toLowerCase());
      if (escrito.isNotEmpty && escrito.contains(aguja)) return true;
      return p.codigos.any((c) => _sinAcentos(c.toLowerCase()).contains(aguja));
    }).toList();
    // si ninguna foto lo dice por escrito y la mejor no llega al minimo, no se
    // devuelve nada: ensenar la mas cercana seria inventar lo que no hay
    if (porTexto.isEmpty && mejor < minimoParecido) {
      sinParecido = true;
      debugPrint('buscar: nada se parece a "$limpio" (mejor $mejor)');
      return const [];
    }
    final salida = <IndexedPhoto>[];
    final vistos = <String>{};
    for (final p in [...porTexto, ...puntuados.map((e) => e.key)]) {
      if (vistos.add(p.id)) salida.add(p);
      if (salida.length >= limit) break;
    }
    return salida;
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


  /// Traduce la frase a números en el servidor, cuando el teléfono no puede.

  /// Parecido mínimo respecto a la mejor foto para que una foto salga.
  /// Medido con 58 fotos: 0,15 con un piso de 0,20 devuelve 12 de 17 comidas y
  /// las 11 playas sin colar nada; el corte fijo de 0,02 devolvía una sola.
  static const margenBusqueda = 0.15;

  /// Piso absoluto: por debajo de esto no es la foto, aunque sea la mejor.
  static const pisoBusqueda = 0.20;

  /// Parecido minimo para ensenar algo. Medido con 58 fotos: las que si son
  /// salen entre 0,24 y 0,36; lo que no tiene nada que ver, entre 0,20 y 0,22.
  /// Por debajo de esto no se ensena nada: mejor decir que no hay que inventar
  /// la foto mas cercana (Toby: "si no hay ninguna moto no deberia salir nada,
  /// porque te esta inventando").
  static const minimoParecido = 0.24;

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
