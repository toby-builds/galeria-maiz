import 'dart:io';

import 'package:aves/services/common/services.dart';
import 'package:aves/backup/editor_save.dart';
import 'package:aves/model/entry/entry.dart';
import 'package:aves/theme/icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Editor de video dentro de la app: recortar, girar y guardar copia.
///
/// El trabajo pesado lo hace el telefono con Media3 (canal `editor_video`), sin
/// ffmpeg y sin servidor. El original no se toca: se guarda un archivo nuevo
/// que se llama igual que el original con "-editado" al final.
class EditorVideoPage extends StatefulWidget {
  final AvesEntry entry;

  const EditorVideoPage({super.key, required this.entry});

  @override
  State<EditorVideoPage> createState() => _EditorVideoPageState();
}

class _EditorVideoPageState extends State<EditorVideoPage> {
  static const _canal = MethodChannel('deckers.thibault.aves/editor_video');

  VideoPlayerController? _player;
  Duration _total = Duration.zero;
  double _inicio = 0;
  double _fin = 1;
  int _giro = 0;
  bool _guardando = false;

  /// Velocidad de la copia: 0.5x, 1x, 1.5x o 2x.
  double _velocidad = 1;
  String? _aviso;

  String get _ruta => widget.entry.path ?? '';

  @override
  void initState() {
    super.initState();
    _abrir();
  }

  Future<void> _abrir() async {
    final ruta = _ruta;
    if (ruta.isEmpty) {
      setState(() => _aviso = 'Este video no tiene una ruta en el teléfono.');
      return;
    }
    final player = VideoPlayerController.file(File(ruta));
    try {
      await player.initialize();
      final total = player.value.duration;
      await player.setLooping(true);
      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() {
        _player = player;
        _total = total;
      });
    } catch (e) {
      await player.dispose();
      if (mounted) setState(() => _aviso = 'No se pudo abrir el video: $e');
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  int get _inicioMs => (_total.inMilliseconds * _inicio).round();
  int get _finMs => (_total.inMilliseconds * _fin).round();

  String _mmss(int ms) {
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    setState(() {
      _guardando = true;
      _aviso = 'Guardando el video…';
    });
    try {
      final carpeta = await carpetaCopiasPara(File(_ruta));
      final salida = await _canal.invokeMapMethod<String, Object?>('exportar', {
        'ruta': _ruta,
        'carpetaSalida': carpeta.path,
        'inicioMs': _inicioMs,
        'finMs': _finMs,
        'giro': _giro,
        'velocidad': _velocidad,
      });
      final nombre = salida?['nombre'] as String? ?? 'el video';
      final ruta = salida?['ruta'] as String? ?? '';
      if (ruta.isNotEmpty) {
        try {
          await mediaStoreService.scanFile(ruta, 'video/mp4');
        } catch (e) {
          // si la galeria no lo indexa ahora, se vera al actualizar
        }
      }
      final enSuCarpeta = ruta.isNotEmpty && File(ruta).parent.path == File(_ruta).parent.path;
      if (!mounted) return;
      setState(() => _aviso = enSuCarpeta
          ? 'Guardado como $nombre'
          : 'Guardado en Pictures/Galería Maíz: $nombre');
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _aviso = 'No se pudo guardar: ${e.message ?? e.code}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _aviso = 'No se pudo guardar: $e');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final inicioMs = _inicioMs;
    final finMs = _finMs;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Editar video'),
        actions: [
          TextButton(
            key: const Key('video-guardar'),
            onPressed: _guardando ? null : _guardar,
            child: Text(_guardando ? 'Guardando…' : 'Guardar copia'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (player != null && player.value.isInitialized)
            AspectRatio(
              aspectRatio: player.value.aspectRatio == 0 ? 16 / 9 : player.value.aspectRatio,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VideoPlayer(player),
                  IconButton(
                    key: const Key('video-play'),
                    icon: Icon(player.value.isPlaying ? AIcons.pause : AIcons.play),
                    onPressed: () {
                      if (player.value.isPlaying) {
                        player.pause();
                      } else {
                        player.seekTo(Duration(milliseconds: inicioMs));
                        player.play();
                      }
                      setState(() {});
                    },
                  ),
                ],
              ),
            )
          else if (_aviso == null)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else
            Text(_aviso!, key: const Key('video-aviso')),
          const SizedBox(height: 16),
          Text('Recortar: de ${_mmss(inicioMs)} a ${_mmss(finMs)} de ${_mmss(_total.inMilliseconds)}'),
          Slider(
            key: const Key('video-inicio'),
            value: _inicio.clamp(0.0, _fin),
            onChanged: (v) => setState(() => _inicio = v.clamp(0.0, _fin)),
          ),
          Slider(
            key: const Key('video-fin'),
            value: _fin.clamp(_inicio, 1.0),
            onChanged: (v) => setState(() => _fin = v.clamp(_inicio, 1.0)),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton.icon(
                key: const Key('video-girar'),
                onPressed: () => setState(() => _giro = (_giro + 90) % 360),
                icon: const Icon(AIcons.rotateRight),
                label: Text('Girar: $_giro°'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const Key('video-velocidad'),
                onPressed: () => setState(() {
                  const pasos = <double>[1, 1.5, 2, 0.5];
                  _velocidad = pasos[(pasos.indexOf(_velocidad) + 1) % pasos.length];
                }),
                icon: const Icon(AIcons.setSpeed),
                label: Text('Velocidad: ${_velocidad}x'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_aviso != null) Text(_aviso!, key: const Key('video-aviso-final')),
          const SizedBox(height: 8),
          Text(
            'Se guarda una copia con "-editado" al final del nombre. El video original no se toca.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
