import 'dart:async';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/index_model.dart';
import 'package:aves/backup/index_notification.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Prepara las fotos para el buscador sola, por tandas, sin que haya que
/// empujar un botón. Reanuda donde quedó y dice siempre en qué está.
class IndexRunner extends ChangeNotifier {
  static final instance = IndexRunner._();

  IndexRunner._();

  CollectionSource? _source;
  Timer? _reloj;
  StreamSubscription<List<ConnectivityResult>>? _vigiaRed;
  bool _pausaUsuario = false;
  bool _corriendo = false;
  bool _activo = false;
  bool _todoListo = false;
  int _pendientes = 0;
  String _motivo = 'empezando';
  bool _arrancado = false;

  bool get activo => _activo;
  bool get todoListo => _todoListo;
  int get pendientes => _pendientes;

  /// Lo que se enseña en pantalla, en palabras normales.
  String get estadoTexto {
    final total = IndexEngine.instance.total;
    if (!_arrancado) return 'Empezando…';
    if (_activo) {
      return 'Preparando fotos ahora mismo. Van $total listas y $_pendientes esperando.';
    }
    if (_todoListo) {
      return total == 0
          ? 'No hay fotos que preparar.'
          : 'Todo preparado: $total fotos listas para buscar.';
    }
    return 'En pausa: $_motivo.';
  }

  /// Se llama una vez, cuando la app ya conoce la galería.
  void attach(CollectionSource source) {
    _source = source;
    _reloj?.cancel();
    _reloj = Timer.periodic(const Duration(minutes: 2), (_) => revisar());
    // si vuelve el wifi o cambia la conexión, se reintenta al momento
    _vigiaRed?.cancel();
    _vigiaRed = Connectivity().onConnectivityChanged.listen((_) => revisar());
    revisar();
  }

  /// El botón mientras está trabajando: para en el acto.
  Future<void> pausar() async {
    _pausaUsuario = true;
    IndexEngine.instance.detener = true;
    _pausa('lo paraste tú. Toca "Revisar ahora" para seguir');
  }

  /// El botón cuando está parada: sigue donde quedó.
  Future<void> reanudar() async {
    _pausaUsuario = false;
    await revisar();
  }

  void parar() {
    _reloj?.cancel();
    _reloj = null;
    _vigiaRed?.cancel();
    _vigiaRed = null;
  }

  /// Mira si puede seguir y, si puede, sigue donde quedó.
  Future<void> revisar() async {
    if (_corriendo) return;
    final source = _source;
    if (source == null) return;
    if (_pausaUsuario) {
      _pausa('lo paraste tú. Toca "Revisar ahora" para seguir');
      return;
    }

    final engine = IndexEngine.instance;
    final modelo = LocalModel.instance;
    try {
      await engine.load();
      await modelo.refreshState();

      if (!engine.config.isConfigured) {
        _pausa('falta conectar el servidor');
        return;
      }
      if (!modelo.isInstalled) {
        _pausa('falta preparar el buscador');
        return;
      }

      if (source.allEntries.isEmpty) {
        _pausa('esperando a que la galería termine de cargar');
        return;
      }
      final candidatos = _candidatos(source, engine);
      _pendientes = candidatos.length;
      if (candidatos.isEmpty) {
        _listo();
        return;
      }

      final cupo = engine.config.dailyLimit - engine.doneToday;
      if (cupo <= 0) {
        _pausa('cupo de hoy alcanzado (${engine.config.dailyLimit} fotos). Sigue mañana');
        return;
      }

      final conexiones = await Connectivity().checkConnectivity();
      final hayRed = conexiones.isNotEmpty && !conexiones.contains(ConnectivityResult.none);
      if (!hayRed) {
        _pausa('sin conexión');
        return;
      }
      if (engine.config.soloWifi) {
        final enWifi = conexiones.contains(ConnectivityResult.wifi) || conexiones.contains(ConnectivityResult.ethernet);
        if (!enWifi) {
          _pausa('esperando wifi');
          return;
        }
      }

      _corriendo = true;
      _arrancado = true;
      _activo = true;
      _todoListo = false;
      _motivo = 'preparando fotos';
      notifyListeners();

      void progreso() {
        final total = engine.progresoTotal;
        final hechas = engine.progresoHechas;
        if (total > 0) AvisoIndexado.actualizar('Indexando $hechas de $total', hechas, total);
      }

      await AvisoIndexado.empezar('Indexando fotos…');
      engine.addListener(progreso);
      try {
        await engine.indexNow(candidatos);
      } finally {
        engine.removeListener(progreso);
        await AvisoIndexado.terminar();
      }

      final quedan = _candidatos(source, engine).length;
      _pendientes = quedan;
      if (quedan == 0) {
        _listo();
      } else if (engine.doneToday >= engine.config.dailyLimit) {
        _pausa('cupo de hoy alcanzado (${engine.config.dailyLimit} fotos). Sigue mañana');
      } else {
        _pausa(engine.lastMessage ?? 'se detuvo antes de terminar');
      }
    } on IndexFailure catch (e) {
      _pausa(e.message);
    } catch (e) {
      debugPrint('indexado automático: $e');
      _pausa('hubo un problema');
    } finally {
      _corriendo = false;
    }
  }

  List<IndexCandidate> _candidatos(CollectionSource source, IndexEngine engine) {
    final yaEstan = engine.photos.map((p) => p.id).toSet();
    final salida = <IndexCandidate>[];
    for (final entry in source.allEntries) {
      final path = entry.path;
      if (path == null || !entry.isImage) continue;
      final id = IndexEngine.idFor(path, entry.dateModifiedMillis ?? 0, entry.sizeBytes ?? 0);
      if (yaEstan.contains(id)) continue;
      salida.add(
        IndexCandidate(
          id: id,
          path: path,
          name: path.split('/').last,
          album: entry.directory ?? '',
          takenAtMillis: entry.dateModifiedMillis ?? 0,
        ),
      );
    }
    return salida;
  }

  void _pausa(String motivo) {
    _arrancado = true;
    _activo = false;
    _todoListo = false;
    _motivo = motivo;
    notifyListeners();
  }

  void _listo() {
    _arrancado = true;
    _activo = false;
    _todoListo = true;
    _pendientes = 0;
    notifyListeners();
  }
}
