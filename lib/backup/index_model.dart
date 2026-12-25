import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aves/services/common/services.dart';
import 'package:crypto/crypto.dart';
import 'package:dart_sentencepiece_tokenizer/dart_sentencepiece_tokenizer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

/// Falla con un mensaje que se puede enseñar tal cual.
class ModelFailure implements Exception {
  final String message;
  const ModelFailure(this.message);
  @override
  String toString() => message;
}

/// El modelo local: descarga EmbeddingGemma 2, lo carga y traduce frases a sus
/// 768 números. Solo se usa para el texto de la búsqueda.
class LocalModel extends ChangeNotifier {
  static const dimension = 768;
  static const _baseUrl = 'https://raw.githubusercontent.com/toby-builds/galeria/main/app/ml-models-pack/src/main';

  static const _graph = _ModelFile(
    name: 'model_q4.onnx',
    url: '$_baseUrl/assets/model_q4.onnx',
    sha256: 'f9eeba97acddf139b8ee2ddf04bc30dceafa88de93fadf74d7644e0d61a477a9',
    size: 490742,
  );
  static const _tokenizerFile = _ModelFile(
    name: 'tokenizer.json',
    url: '$_baseUrl/assets/tokenizer.json',
    sha256: '4d777ef5bdc1aa36227abdfb77c3e49e7b9c892d16e1b6bda41c393504828be4',
    size: 32170510,
  );
  static const _face = _ModelFile(
    name: 'face_recognition_sface_2021dec_int8.onnx',
    url: '$_baseUrl/assets/face_recognition_sface_2021dec_int8.onnx',
    sha256: '2b0e941e6f16cc048c20aee0c8e31f569118f65d702914540f7bfdc14048d78a',
    size: 9896933,
  );
  static const _dataParts = [
    '$_baseUrl/model-parts/model_q4.onnx_data.part000',
    '$_baseUrl/model-parts/model_q4.onnx_data.part001',
  ];
  static const _dataSha = 'c3975f2d1ab7a1878ae31a7d7a9b7804a827aff3800b60dfceafce21cac3df49';
  static const _dataSize = 174028800;
  static const _dataName = 'model_q4.onnx_data';
  /// Buscador (197 MB) + traductor de respaldo (146 MB).
  static const totalBytes = 490742 + 32170510 + 174028800 + 9896933 +
      52721399 + 92841153 + 825924 + 801636 + 1305460;

  /// Los megas que se ensenan en pantalla salen de los archivos de verdad, no
  /// de una cuenta hecha a mano: si cambia un modelo, el numero cambia solo.
  static int get totalMb => (totalBytes / (1024 * 1024)).round();

  static final LocalModel instance = LocalModel._();

  LocalModel._();

  bool downloading = false;
  bool loading = false;
  double progress = 0;
  String? status;
  String? error;
  String _dirPath = '';

  OrtSession? _session;
  SentencePieceTokenizer? _tokenizer;

  bool get isReady => _session != null && _tokenizer != null;
  bool get isInstalled => _installed;

  bool _installed = false;

  Future<String> dirPath() => _dir();

  Future<String> _dir() async {
    if (_dirPath.isNotEmpty) return _dirPath;
    final root = await storageService.getExternalCacheDirectory();
    final base = root.isEmpty ? Directory.systemTemp.path : root;
    final dir = Directory('$base/modelo-inteligencia');
    await dir.create(recursive: true);
    _dirPath = dir.path;
    return _dirPath;
  }

  Future<void> refreshState() async {
    try {
      final dir = Directory(await _dir());
      final graph = File('${dir.path}/${_graph.name}');
      final data = File('${dir.path}/$_dataName');
      final tokenizer = File('${dir.path}/${_tokenizerFile.name}');
      final face = File('${dir.path}/${_face.name}');
      _installed = await graph.exists() && await data.exists() && await tokenizer.exists() && await face.exists();
      if (_installed) status = 'Modelo descargado (${_mb(totalBytes)}).';
    } catch (e) {
      _installed = false;
    }
    notifyListeners();
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

  static const _assets = [
    'assets/modelos/model_q4.onnx',
    'assets/modelos/model_q4.onnx_data',
    'assets/modelos/tokenizer.json',
    'assets/modelos/face_recognition_sface_2021dec_int8.onnx',
  ];

  /// Copia el modelo que ya viene DENTRO de la app al almacenamiento del
  /// teléfono. No usa internet: son 200 MB que se copian una vez.
  Future<void> instalar() async {
    if (downloading) return;
    downloading = true;
    error = null;
    progress = 0;
    status = 'Preparando el modelo en el teléfono…';
    notifyListeners();
    try {
      final dirPath = await _dir();
      await Directory(dirPath).create(recursive: true);
      var hechos = 0;
      for (final asset in _assets) {
        final nombre = asset.split('/').last;
        final datos = await rootBundle.load(asset);
        final bytes = datos.buffer.asUint8List(datos.offsetInBytes, datos.lengthInBytes);
        await File('$dirPath/$nombre').writeAsBytes(bytes, flush: true);
        hechos += bytes.length;
        progress = (hechos / totalBytes).clamp(0.0, 1.0);
        status = 'Preparando el modelo… ${_mb(hechos)} de ${_mb(totalBytes)}';
        notifyListeners();
      }
      _installed = true;
      progress = 1;
      status = 'Modelo dentro de la app (${_mb(totalBytes)}).';
    } catch (e) {
      error = 'No se pudo preparar el modelo dentro del teléfono.';
      status = error;
      debugPrint('model: instalar: $e');
    } finally {
      downloading = false;
      notifyListeners();
    }
  }

  /// Descarga los archivos, une los dos trozos y comprueba la huella.
  Future<void> download() async {
    if (downloading) return;
    downloading = true;
    error = null;
    progress = 0;
    status = 'Descargando el modelo…';
    notifyListeners();
    final client = http.Client();
    try {
      final dirPath = await _dir();
      var done = 0;

      Future<void> fetch(String url, File target, {int? expectedSize}) async {
        final res = await client.send(http.Request('GET', Uri.parse(url)));
        if (res.statusCode != 200) {
          throw ModelFailure('La descarga falló (${res.statusCode}) en ${target.uri.pathSegments.last}.');
        }
        final sink = target.openWrite();
        try {
          await for (final chunk in res.stream) {
            sink.add(chunk);
            done += chunk.length;
            progress = math.min(0.99, done / totalBytes);
            status = 'Descargando el modelo… ${_mb(done)} de ${_mb(totalBytes)}';
            notifyListeners();
          }
        } finally {
          await sink.close();
        }
        if (expectedSize != null && await target.length() != expectedSize) {
          throw ModelFailure('${target.uri.pathSegments.last} llegó incompleto.');
        }
      }

      await fetch(_graph.url, File('$dirPath/${_graph.name}'), expectedSize: _graph.size);
      await fetch(_tokenizerFile.url, File('$dirPath/${_tokenizerFile.name}'), expectedSize: _tokenizerFile.size);
      await fetch(_face.url, File('$dirPath/${_face.name}'), expectedSize: _face.size);
      final faceDigest = await _sha256Of(File('$dirPath/${_face.name}'));
      if (faceDigest != _face.sha256) {
        throw const ModelFailure('El modelo de caras llegó dañado.');
      }

      final partsDir = Directory('$dirPath/trozos');
      await partsDir.create(recursive: true);
      final parts = <File>[];
      for (var i = 0; i < _dataParts.length; i++) {
        final part = File('${partsDir.path}/part$i');
        await fetch(_dataParts[i], part);
        parts.add(part);
      }
      status = 'Uniendo los trozos del modelo…';
      notifyListeners();
      final dataFile = File('$dirPath/$_dataName');
      final sink = dataFile.openWrite();
      for (final part in parts) {
        await sink.addStream(part.openRead());
      }
      await sink.close();
      if (await dataFile.length() != _dataSize) {
        throw const ModelFailure('El modelo unido no tiene el tamaño esperado.');
      }
      final digest = await _sha256Of(dataFile);
      if (digest != _dataSha) {
        throw const ModelFailure('El modelo llegó dañado (la huella no coincide). Borra y vuelve a descargar.');
      }
      final graphDigest = await _sha256Of(File('$dirPath/${_graph.name}'));
      if (graphDigest != _graph.sha256) {
        throw const ModelFailure('El archivo del modelo llegó dañado.');
      }
      final tokenizerDigest = await _sha256Of(File('$dirPath/${_tokenizerFile.name}'));
      if (tokenizerDigest != _tokenizerFile.sha256) {
        throw const ModelFailure('El tokenizador llegó dañado.');
      }
      await partsDir.delete(recursive: true);
      _installed = true;
      progress = 1;
      status = 'Modelo descargado (${_mb(totalBytes)}).';
    } on ModelFailure catch (e) {
      error = e.message;
      status = e.message;
    } catch (e) {
      error = 'No se pudo descargar el modelo.';
      status = error;
      debugPrint('model: descarga falló: $e');
    } finally {
      client.close();
      downloading = false;
      notifyListeners();
    }
  }

  Future<String> _sha256Of(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  /// Carga el modelo y el tokenizador en memoria.
  Future<void> load() async {
    if (isReady || loading) return;
    loading = true;
    error = null;
    status = 'Cargando el modelo…';
    notifyListeners();
    try {
      final dirPath = await _dir();
      final tokenizerFile = File('$dirPath/${_tokenizerFile.name}');
      final json = await tokenizerFile.readAsString();
      _tokenizer = HuggingFaceTokenizerLoader.fromJsonString(json, config: SentencePieceConfig.gemma);
      _session = await OnnxRuntime().createSession('$dirPath/${_graph.name}');
      status = 'Modelo listo.';
    } catch (e) {
      error = 'No se pudo cargar el modelo.';
      status = error;
      debugPrint('model: carga falló: $e');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Traduce una frase a sus 768 números, en el teléfono.
  Future<Float32List> embed(String texto) async {
    if (!isReady) await load();
    final tokenizer = _tokenizer;
    final session = _session;
    if (tokenizer == null || session == null) {
      throw ModelFailure(error ?? 'El modelo no está listo.');
    }
    final encoding = tokenizer.encode(texto.trim(), addSpecialTokens: true);
    // el modelo espera enteros de 64 bits; con enteros de 32 falla al ejecutar
    final ids = Int64List.fromList(encoding.ids.toList());
    final mask = Int64List.fromList(List<int>.filled(ids.length, 1));
    final shape = [1, ids.length];
    final inputIds = await OrtValue.fromList(ids, shape);
    final attention = await OrtValue.fromList(mask, shape);
    // el modelo pide también imagen, vídeo y audio: van vacíos, que es como
    // se le pide solo texto
    final vacio = Float32List(0);
    final imageFeatures = await OrtValue.fromList(vacio, [0, 512]);
    final videoFeatures = await OrtValue.fromList(vacio, [0, 512]);
    final audioFeatures = await OrtValue.fromList(vacio, [0, 512]);
    final outputs = await session.run({
      'input_ids': inputIds,
      'attention_mask': attention,
      'image_features': imageFeatures,
      'video_features': videoFeatures,
      'audio_features': audioFeatures,
    });
    if (outputs.isEmpty) throw const ModelFailure('El modelo no devolvió nada.');
    final preferido = outputs['sentence_embedding'];
    if (preferido != null) {
      final flat = Float32List.fromList((await preferido.asFlattenedList()).map((e) => (e as num).toDouble()).toList());
      if (flat.length == dimension) return _normalize(flat);
    }
    for (final out in outputs.values) {
      final flat = Float32List.fromList((await out.asFlattenedList()).map((e) => (e as num).toDouble()).toList());
      if (flat.length == dimension) return _normalize(flat);
    }
    throw const ModelFailure('El modelo devolvió algo con otra forma.');
  }

  static Float32List _normalize(Float32List v) {
    var sum = 0.0;
    for (final x in v) {
      sum += x * x;
    }
    final norm = math.sqrt(sum);
    if (norm == 0) return v;
    for (var i = 0; i < v.length; i++) {
      v[i] = v[i] / norm;
    }
    return v;
  }

  Future<void> deleteModel() async {
    try {
      final dir = await _dir();
      await Directory(dir).delete(recursive: true);
    } catch (e) {
      debugPrint('model: no se pudo borrar: $e');
    }
    _session = null;
    _tokenizer = null;
    _installed = false;
    status = 'Modelo borrado.';
    progress = 0;
    notifyListeners();
  }
}

class _ModelFile {
  final String name;
  final String url;
  final String sha256;
  final int size;

  const _ModelFile({required this.name, required this.url, required this.sha256, required this.size});
}
