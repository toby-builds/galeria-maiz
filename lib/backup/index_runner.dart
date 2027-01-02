import 'dart:async';

import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/index_model.dart';
import 'package:aves/backup/index_notification.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Prepara las fotos para el buscador sola, en dos pasadas y sin parar entre
/// tandas:
///   1. el vector de todas (para que la búsqueda por parecido sirva pronto),
///      de la foto más reciente a la más vieja;
///   2. caras, texto y códigos, en segundo plano, tanda a tanda.
///
/// Mientras trabaja, el aviso de la barra mantiene la app viva aunque la
/// pantalla esté apagada.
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
  int _totalGaleria = 0;
  String _motivo = 'empezando';
  bool _arrancado = false;

  /// Fotos por minuto medidas en la última tanda que terminó.
  double _velocidad = 0;

  bool get activo => _activo;
  bool get todoListo => _todoListo;
  int get pendientes => _pendientes;
  /// Cuántas fotos tiene la galería de verdad (preparadas o no).
  int get totalGaleria => _totalGaleria;
  double get velocidad => _velocidad;

  /// Lo que se enseña en pantalla, en palabras normales y con el tiempo que
  /// falta cuando se sabe.
  String get estadoTexto {
    final total = IndexEngine.instance.total;
    if (!_arrancado) return 'Empezando…';
    final faltan = _pendientes;
    final cuanto = _cuantoFalta(faltan);
    if (_activo) {
      final extra = cuanto.isEmpty ? '' : ' Faltan $faltan, $cuanto.';
      return 'Preparando fotos ahora mismo. Van $total listas.$extra';
    }
    if (_todoListo) {
      return total == 0 ? 'No hay fotos que preparar.' : 'Todo preparado: $total fotos listas para buscar.';
    }
    final extra = cuanto.isEmpty ? '' : ' Faltan $faltan, $cuanto.';
    return 'En pausa: $_motivo.$extra';
  }

  String _cuantoFalta(int faltan) {
    if (faltan <= 0 || _velocidad <= 0) return '';
    final minutos = faltan / _velocidad;
    if (minutos < 1) return 'menos de un minuto';
    if (minutos < 60) return 'unos ${minutos.round()} minutos';
    final horas = minutos / 60;
    if (horas < 10) {
      final h = horas.floor();
      final m = ((horas - h) * 60).round();
      return m == 0 ? 'unas $h horas' : 'unas $h horas y $m minutos';
    }
    return 'unas ${horas.round()} horas';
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
    IndexEngine.instance.detener = false;
    await revisar();
  }

  void parar() {
    _reloj?.cancel();
    _reloj = null;
    _vigiaRed?.cancel();
    _vigiaRed = null;
  }

  /// Trabaja sin parar mientras queden fotos: primero todos los vectores, y
  /// después caras y texto.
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

      await AvisoIndexado.empezar('Preparando fotos…');
      try {
        while (true) {
          if (_pausaUsuario || engine.detener) {
            _pausa('lo paraste tú. Toca "Revisar ahora" para seguir');
            break;
          }

          final cupo = engine.config.dailyLimit - engine.doneToday;
          final candidatos = _candidatos(source, engine);
          _pendientes = candidatos.length;
          _totalGaleria = candidatos.length + engine.total;
          notifyListeners();

          if (candidatos.isNotEmpty) {
            if (cupo <= 0) {
              _pausa('cupo de hoy alcanzado (${engine.config.dailyLimit} fotos). Sigue mañana');
              break;
            }
            final antes = engine.total;
            final desde = DateTime.now();
            await engine.indexNow(candidatos);
            final hechas = engine.total - antes;
            _medir(hechas, desde);
            if (hechas == 0 && engine.fallidas.isEmpty) {
              // si no avanza nada y no hay fotos marcadas como imposibles, se para
              _pausa(engine.lastMessage ?? 'no se pudo preparar ninguna foto nueva');
              break;
            }
            continue;
          }

          _listo();
          break;
        }
      } finally {
        await AvisoIndexado.terminar();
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

  void _medir(int hechas, DateTime desde) {
    final minutos = DateTime.now().difference(desde).inMilliseconds / 60000;
    if (hechas > 0 && minutos > 0.05) {
      _velocidad = hechas / minutos;
    }
    notifyListeners();
  }

  /// Las fotos que faltan por preparar.
  List<IndexCandidate> _candidatos(CollectionSource source, IndexEngine engine) {
    final yaEstan = engine.photos.map((p) => p.id).toSet();
    final salida = <IndexCandidate>[];
    for (final entry in source.allEntries) {
      final path = entry.path;
      if (path == null || !entry.isImage) continue;
      final id = IndexEngine.idFor(path, entry.dateModifiedMillis ?? 0, entry.sizeBytes ?? 0);
      if (yaEstan.contains(id)) continue;
      // las que ya se sabe que no se pueden preparar no se repiten en cada tanda
      if (engine.fallidas.containsKey(id)) continue;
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
