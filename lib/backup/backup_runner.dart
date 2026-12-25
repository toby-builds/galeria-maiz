import 'dart:async';

import 'package:aves/backup/backup_engine.dart';
import 'package:aves/model/dynamic_albums.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:flutter/foundation.dart';

/// Sube sola las fotos nuevas de las carpetas marcadas, cada pocos minutos.
/// Respeta los interruptores: datos móviles, vídeos y solo fotos nuevas.
class BackupRunner extends ChangeNotifier {
  static final instance = BackupRunner._();

  BackupRunner._();

  CollectionSource? _source;
  Timer? _reloj;
  bool _corriendo = false;
  String _estado = 'Copia automática apagada: falta marcar carpetas.';

  String get estado => _estado;

  void attach(CollectionSource source) {
    _source = source;
    _reloj?.cancel();
    _reloj = Timer.periodic(const Duration(minutes: 5), (_) => revisar());
    revisar();
  }

  Future<void> revisar() async {
    if (_corriendo) return;
    final source = _source;
    if (source == null) return;
    final engine = BackupEngine.instance;
    final config = engine.config;

    if (!config.isServerConfigured) {
      _di('Copia automática apagada: falta conectar el servidor.');
      return;
    }
    if (config.albums.isEmpty && config.albumesApp.isEmpty) {
      _di('Copia automática apagada: falta marcar carpetas o álbumes.');
      return;
    }
    if (source.allEntries.isEmpty) {
      _di('Copia automática: esperando a que la galería cargue.');
      return;
    }
    if (engine.running) {
      _di('Copiando ahora mismo…');
      return;
    }

    _corriendo = true;
    try {
      final candidatos = <BackupCandidate>[];
      // los albumes de la app se resuelven por su nombre a su filtro
      final albumesApp = <String, CollectionFilter>{};
      for (final album in dynamicAlbums.all) {
        if (config.albumesApp.contains(album.name)) albumesApp[album.name] = album.filter;
      }
      for (final entry in source.allEntries) {
        final path = entry.path;
        if (path == null) continue;
        if (entry.isVideo && !config.videos) continue;
        if (!entry.isImage && !entry.isVideo) continue;
        final carpeta = entry.directory;
        final enCarpeta = carpeta != null && config.albums.contains(carpeta);
        // si viene por una carpeta marcada se guarda la carpeta; si viene por
        // un album de la app, se guarda el nombre del album en el papelito
        String? album;
        if (enCarpeta) {
          album = carpeta;
        } else {
          for (final kv in albumesApp.entries) {
            var cumple = false;
            try {
              cumple = kv.value.positiveTest(entry);
            } catch (_) {
              cumple = false;
            }
            if (cumple) {
              album = kv.key;
              break;
            }
          }
        }
        if (album == null) continue;
        candidatos.add(
          BackupCandidate(
            path: path,
            name: path.split('/').last,
            album: album,
            size: entry.sizeBytes ?? 0,
            mtimeMillis: entry.dateModifiedMillis ?? 0,
          ),
        );
      }
      final anadidos = await engine.enqueue(candidatos);
      if (anadidos == 0 && !engine.items.any((v) => !v.isDone && !v.isMissing)) {
        _di('Copia al día: no hay archivos nuevos en las carpetas marcadas.');
        return;
      }
      _di('Subiendo ${anadidos} archivo(s) nuevo(s)…');
      await engine.run();
      _di(engine.lastMessage ?? 'Copia hecha.');
    } catch (e) {
      debugPrint('copia automática: $e');
      _di('La copia automática tuvo un problema.');
    } finally {
      _corriendo = false;
    }
  }

  void _di(String texto) {
    _estado = texto;
    notifyListeners();
  }
}
