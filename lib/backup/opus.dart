import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aves/backup/index_model.dart';
import 'package:dart_sentencepiece_tokenizer/dart_sentencepiece_tokenizer.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

/// Traductor español→inglés que corre dentro del teléfono (OPUS-MT es→en,
/// cuantizado a int8). Solo se usa cuando la expansión por palabras no llega:
/// frases largas como "el perro de mi vecino".
///
/// Medido: 5-18 ms por frase en un núcleo de CPU; en el teléfono tarda más, por
/// eso hay un tope de tiempo y, si se pasa, la búsqueda sigue en español.
class Opus {
  Opus._();
  static final Opus instance = Opus._();

  static const _baseUrl = 'https://raw.githubusercontent.com/toby-builds/galeria/main/opus-es-en';

  static const encoderFile = 'opus_encoder_int8.onnx';
  static const decoderFile = 'opus_decoder_int8.onnx';
  static const sourceFile = 'opus_source.spm';
  static const targetFile = 'opus_target.spm';
  static const vocabFile = 'opus_vocab.json';

  static const encoderBytes = 52721399;
  static const decoderBytes = 92841153;
  static const sourceBytes = 825924;
  static const targetBytes = 801636;
  static const vocabBytes = 1305460;

  /// Si el teléfono tarda más que esto, se devuelve la búsqueda en español.
  static const tope = Duration(milliseconds: 2000);

  static const _inicio = 65000;
  static const _fin = 0;
  static const _maxPalabras = 12;

  OrtSession? _encoder;
  OrtSession? _decoder;
  SentencePieceTokenizer? _source;
  SentencePieceTokenizer? _target;
  Map<String, int> _vocab = {};
  List<String> _inverso = [];
  bool _instalado = false;
  bool _cargando = false;
  String? _error;
  String _dir = '';

  bool get listo => _encoder != null && _decoder != null && _source != null && _vocab.isNotEmpty;
  bool get instalado => _instalado;
  String? get error => _error;

  Future<String> _carpeta() async {
    if (_dir.isNotEmpty) return _dir;
    final raiz = await LocalModel.instance.dirPath();
    final dir = Directory('$raiz/opus');
    await dir.create(recursive: true);
    _dir = dir.path;
    return _dir;
  }

  /// Copia los archivos que vienen dentro de la app. Se hace una sola vez.
  Future<bool> instalar() async {
    try {
      final dir = await _carpeta();
      final faltan = <String>[
        for (final f in [encoderFile, decoderFile, sourceFile, targetFile, vocabFile])
          if (!await File('$dir/$f').exists()) f,
      ];
      if (faltan.isEmpty) {
        _instalado = true;
        return true;
      }
      for (final f in faltan) {
        final bytes = await rootBundle.load('assets/modelos/$f');
        await File('$dir/$f').writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      }
      _instalado = true;
      return true;
    } catch (e) {
      _error = 'no se pudo preparar el traductor';
      debugPrint('opus: instalar: $e');
      return false;
    }
  }

  Future<void> cargar() async {
    if (listo || _cargando) return;
    _cargando = true;
    try {
      if (!_instalado && !await instalar()) return;
      final dir = await _carpeta();
      _vocab = (jsonDecode(await File('$dir/$vocabFile').readAsString()) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
      final maxId = _vocab.values.fold<int>(0, (a, b) => b > a ? b : a);
      _inverso = List<String>.filled(maxId + 1, '');
      _vocab.forEach((pieza, id) {
        if (id >= 0 && id < _inverso.length) _inverso[id] = pieza;
      });
      _source = await SentencePieceTokenizer.fromModelFile('$dir/$sourceFile');
      _target = await SentencePieceTokenizer.fromModelFile('$dir/$targetFile');
      _encoder = await OnnxRuntime().createSession('$dir/$encoderFile');
      _decoder = await OnnxRuntime().createSession('$dir/$decoderFile');
      _error = null;
      debugPrint('opus: listo');
    } catch (e) {
      _error = 'el traductor no cargó';
      debugPrint('opus: cargar: $e');
    } finally {
      _cargando = false;
    }
  }

  Int64List _ids(String texto) {
    final piezas = _source!.encode(texto).tokens;
    final ids = <int>[];
    for (final p in piezas) {
      final id = _vocab[p];
      if (id != null) ids.add(id);
    }
    ids.add(_fin);
    return Int64List.fromList(ids);
  }

  String _texto(List<int> ids) {
    final buffer = StringBuffer();
    for (final id in ids) {
      if (id >= 0 && id < _inverso.length) buffer.write(_inverso[id]);
    }
    return buffer.toString().replaceAll('▁', ' ').trim();
  }

  Future<String?> _traducir(String texto) async {
    final ids = _ids(texto);
    if (ids.isEmpty) return null;
    final forma = [1, ids.length];
    final entrada = await OrtValue.fromList(ids, forma);
    final mascara = await OrtValue.fromList(Int64List.fromList(List<int>.filled(ids.length, 1)), forma);
    final salida = await _encoder!.run({'input_ids': entrada, 'attention_mask': mascara});
    final oculto = salida['last_hidden_state'];
    if (oculto == null) return null;
    final generados = <int>[];
    var secuencia = <int>[_inicio];
    for (var paso = 0; paso < _maxPalabras; paso++) {
      final idsDec = Int64List.fromList(secuencia);
      final decIn = await OrtValue.fromList(idsDec, [1, idsDec.length]);
      final res = await _decoder!.run({
        'input_ids': decIn,
        'encoder_attention_mask': mascara,
        'encoder_hidden_states': oculto,
      });
      final logits = res['logits'];
      if (logits == null) return null;
      final plano = await logits.asFlattenedList();
      final vocab = _inverso.length;
      final inicio = plano.length - vocab;
      var mejor = 0;
      var mejorNota = double.negativeInfinity;
      for (var i = 0; i < vocab; i++) {
        final nota = (plano[inicio + i] as num).toDouble();
        if (nota > mejorNota) {
          mejorNota = nota;
          mejor = i;
        }
      }
      if (mejor == _fin) break;
      generados.add(mejor);
      secuencia = [...secuencia, mejor];
    }
    if (generados.isEmpty) return null;
    return _texto(generados);
  }

  /// Devuelve la frase en inglés, o null si no está listo, falla o tarda
  /// demasiado. Nunca lanza: la búsqueda no se puede quedar colgada.
  Future<String?> enIngles(String texto) async {
    try {
      if (!listo) await cargar();
      if (!listo) return null;
      return await _traducir(texto).timeout(tope);
    } catch (e) {
      debugPrint('opus: traducir: $e');
      return null;
    }
  }
}
