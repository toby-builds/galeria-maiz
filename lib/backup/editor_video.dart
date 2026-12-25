import 'dart:io';

import 'package:aves/backup/editor_save.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/theme/icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Editor de video: la pantalla de siempre, con la vista previa limpia y tres
/// botones grandes (duración, encuadre y girar) y, debajo, velocidad, música y
/// calidad.
///
/// Nada de controles encima del video. Cada ajuste se hace en su pantalla y
/// vuelve aquí. Al final, "Guardar copia" escribe un archivo NUEVO: el original
/// no se toca nunca.
class EditorVideoPage extends StatefulWidget {
  final String ruta;

  const EditorVideoPage({super.key, required this.ruta});

  @override
  State<EditorVideoPage> createState() => _EditorVideoPageState();
}

class _EditorVideoPageState extends State<EditorVideoPage> {
  static const _canal = MethodChannel('deckers.thibault.aves/editor_video');

  VideoPlayerController? _player;
  bool _cargando = true;
  String? _errorCarga;

  int _duracionMs = 0;
  int _inicioMs = 0;
  int _finMs = 0;
  int _giro = 0;
  double _velocidad = 1;
  List<double>? _recorte;
  String _encuadre = 'Libre';

  String? _musica;
  String _musicaNombre = '';
  double _volumenMusica = 0.35;
  bool _quitarSonido = false;

  String _calidad = 'Alta';
  int _altoMaximo = 0;
  int _bitrate = 0;

  bool _guardando = false;
  String? _aviso;

  @override
  void initState() {
    super.initState();
    _abrir();
  }

  Future<void> _abrir() async {
    final player = VideoPlayerController.file(File(widget.ruta));
    try {
      await player.initialize();
      final ms = player.value.duration.inMilliseconds;
      if (!mounted) return;
      setState(() {
        _player = player;
        _duracionMs = ms;
        _inicioMs = 0;
        _finMs = ms;
        _cargando = false;
      });
      await player.setLooping(true);
      await player.play();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _errorCarga = 'No se pudo abrir el video: $e';
      });
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  String _tiempo(int ms) {
    if (ms < 0) ms = 0;
    final total = (ms / 1000).round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  int get _largoMs => (_finMs - _inicioMs).clamp(0, _duracionMs);

  Future<void> _ajustarDuracion() async {
    final puesto = await Navigator.maybeOf(context)?.push<(int, int)>(
      MaterialPageRoute<(int, int)>(
        builder: (context) => _DuracionPage(
          duracionMs: _duracionMs,
          inicioMs: _inicioMs,
          finMs: _finMs,
        ),
      ),
    );
    if (puesto == null || !mounted) return;
    setState(() {
      _inicioMs = puesto.$1;
      _finMs = puesto.$2;
    });
    final player = _player;
    if (player != null) await player.seekTo(Duration(milliseconds: _inicioMs));
  }

  Future<void> _ajustarEncuadre() async {
    final puesto = await Navigator.maybeOf(context)?.push<(String, List<double>?)>(
      MaterialPageRoute<(String, List<double>?)>(
        builder: (context) => _EncuadrePage(
          proporcion: _encuadre,
          recorte: _recorte,
        ),
      ),
    );
    if (puesto == null || !mounted) return;
    setState(() {
      _encuadre = puesto.$1;
      _recorte = puesto.$2;
    });
  }

  void _girar() {
    setState(() => _giro = (_giro + 90) % 360);
  }

  void _cambiarVelocidad() {
    const pasos = <double>[1, 1.5, 2, 0.5];
    setState(() => _velocidad = pasos[(pasos.indexOf(_velocidad) + 1) % pasos.length]);
  }

  Future<void> _elegirMusica() async {
    final puesto = await Navigator.maybeOf(context)?.push<_MusicaElegida>(
      MaterialPageRoute<_MusicaElegida>(
        builder: (context) => _MusicaPage(
          musica: _musica,
          nombre: _musicaNombre,
          volumen: _volumenMusica,
          quitarSonido: _quitarSonido,
        ),
      ),
    );
    if (puesto == null || !mounted) return;
    setState(() {
      _musica = puesto.uri;
      _musicaNombre = puesto.nombre;
      _volumenMusica = puesto.volumen;
      _quitarSonido = puesto.quitarSonido;
    });
  }

  Future<void> _elegirCalidad() async {
    final puesto = await Navigator.maybeOf(context)?.push<(String, int, int)>(
      MaterialPageRoute<(String, int, int)>(
        builder: (context) => _CalidadPage(
          calidad: _calidad,
          alto: _altoMaximo,
          bitrate: _bitrate,
          largoMs: _largoMs,
        ),
      ),
    );
    if (puesto == null || !mounted) return;
    setState(() {
      _calidad = puesto.$1;
      _altoMaximo = puesto.$2;
      _bitrate = puesto.$3;
    });
  }

  Future<void> _guardar() async {
    if (_guardando) return;
    setState(() {
      _guardando = true;
      _aviso = 'Guardando la copia…';
    });
    try {
      final carpeta = await carpetaCopiasPara(File(widget.ruta));
      final salida = await _canal.invokeMapMethod<String, Object?>('exportar', {
        'ruta': widget.ruta,
        'carpetaSalida': carpeta.path,
        'inicioMs': _inicioMs,
        'finMs': _finMs,
        'giro': _giro,
        'velocidad': _velocidad,
        'altoMaximo': _altoMaximo,
        'bitrate': _bitrate,
        'recorte': _recorte,
        'musica': _musica,
        'volumenVideo': _quitarSonido ? 0.0 : 1.0,
        'volumenMusica': _volumenMusica,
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
      final enSuCarpeta = ruta.isNotEmpty && File(ruta).parent.path == File(widget.ruta).parent.path;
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
    final theme = Theme.of(context);
    final player = _player;
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 110,
        leading: TextButton(
          key: const Key('video-cancelar'),
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancelar'),
        ),
        title: const Text('Editar video'),
        actions: [
          TextButton(
            key: const Key('video-guardar'),
            onPressed: _guardando ? null : _guardar,
            child: Text(_guardando ? 'Guardando…' : 'Guardar copia'),
          ),
        ],
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _errorCarga != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_errorCarga!)))
              : Column(
                  children: [
                    Expanded(
                      child: Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        alignment: Alignment.center,
                        child: player == null || !player.value.isInitialized
                            ? const SizedBox()
                            : AspectRatio(
                                aspectRatio: _giro % 180 == 0
                                    ? player.value.aspectRatio
                                    : 1 / player.value.aspectRatio,
                                child: VideoPlayer(player),
                              ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Del ${_tiempo(_inicioMs)} al ${_tiempo(_finMs)}',
                            key: const Key('video-tiempos'),
                            style: theme.textTheme.bodyMedium,
                          ),
                          Text(
                            'Duración: ${_tiempo(_largoMs)}',
                            key: const Key('video-largo'),
                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Row(
                        children: [
                          _BotonGrande(
                            clave: 'video-duracion',
                            icono: AIcons.split,
                            texto: 'Ajustar\nduración',
                            onTap: _ajustarDuracion,
                          ),
                          _BotonGrande(
                            clave: 'video-encuadre',
                            icono: AIcons.aspectRatio,
                            texto: 'Ajustar\nencuadre',
                            onTap: _ajustarEncuadre,
                          ),
                          _BotonGrande(
                            clave: 'video-girar',
                            icono: AIcons.rotateRight,
                            texto: 'Girar\n$_giro°',
                            onTap: _girar,
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('video-velocidad'),
                            onPressed: _cambiarVelocidad,
                            icon: const Icon(AIcons.setSpeed, size: 18),
                            label: Text('Velocidad: ${_velocidad}x'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('video-musica'),
                            onPressed: _elegirMusica,
                            icon: const Icon(AIcons.trackAudio, size: 18),
                            label: Text(_musica == null ? 'Música' : 'Música: $_musicaNombre'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('video-calidad'),
                            onPressed: _elegirCalidad,
                            icon: const Icon(AIcons.size, size: 18),
                            label: Text('Calidad: $_calidad'),
                          ),
                        ],
                      ),
                    ),
                    if (_aviso != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(_aviso!, key: const Key('video-aviso-final')),
                      ),
                  ],
                ),
    );
  }
}

class _BotonGrande extends StatelessWidget {
  final String clave;
  final IconData icono;
  final String texto;
  final VoidCallback onTap;

  const _BotonGrande({
    required this.clave,
    required this.icono,
    required this.texto,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: InkWell(
          key: Key(clave),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Icon(icono, size: 26),
                const SizedBox(height: 6),
                Text(texto, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ajustar duración: barra de tiempo con dos manijas y los tiempos en pantalla.
class _DuracionPage extends StatefulWidget {
  final int duracionMs;
  final int inicioMs;
  final int finMs;

  const _DuracionPage({
    required this.duracionMs,
    required this.inicioMs,
    required this.finMs,
  });

  @override
  State<_DuracionPage> createState() => _DuracionPageState();
}

class _DuracionPageState extends State<_DuracionPage> {
  late RangeValues _rango;

  @override
  void initState() {
    super.initState();
    final total = widget.duracionMs <= 0 ? 1.0 : widget.duracionMs.toDouble();
    _rango = RangeValues(
      widget.inicioMs.toDouble().clamp(0, total),
      widget.finMs.toDouble().clamp(0, total),
    );
  }

  String _tiempo(int ms) {
    final total = (ms / 1000).round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = widget.duracionMs.toDouble();
    final inicio = _rango.start.round();
    final fin = _rango.end.round();
    return Scaffold(
      appBar: AppBar(
        leading: TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancelar'),
        ),
        leadingWidth: 110,
        title: const Text('Ajustar duración'),
        actions: [
          TextButton(
            key: const Key('duracion-listo'),
            onPressed: () => Navigator.maybeOf(context)?.pop((inicio, fin)),
            child: const Text('Listo'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Arrastra las dos manijas: lo que quede entre ellas es lo que se guarda.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Empieza en ${_tiempo(inicio)}', key: const Key('duracion-inicio')),
                Text('Termina en ${_tiempo(fin)}', key: const Key('duracion-fin')),
              ],
            ),
            RangeSlider(
              key: const Key('duracion-barra'),
              min: 0,
              max: total <= 0 ? 1 : total,
              values: _rango,
              labels: RangeLabels(_tiempo(inicio), _tiempo(fin)),
              onChanged: (v) => setState(() {
                final minimo = (total * 0.02).clamp(200.0, total);
                if (v.end - v.start < minimo) return;
                _rango = v;
              }),
            ),
            const SizedBox(height: 8),
            Text(
              'Queda un video de ${_tiempo(fin - inicio)} de ${_tiempo(widget.duracionMs)}.',
              key: const Key('duracion-queda'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              key: const Key('duracion-todo'),
              onPressed: () => setState(() => _rango = RangeValues(0, total)),
              child: const Text('Usar el video completo'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ajustar encuadre: proporción del video que se guarda.
class _EncuadrePage extends StatefulWidget {
  final String proporcion;
  final List<double>? recorte;

  const _EncuadrePage({required this.proporcion, required this.recorte});

  @override
  State<_EncuadrePage> createState() => _EncuadrePageState();
}

class _EncuadrePageState extends State<_EncuadrePage> {
  late String _proporcion = widget.proporcion;

  /// La proporción elegida, como caja dentro del video: [izq, der, abajo, arriba]
  /// en tanto por uno (los cuatro bordes que recorta Media3).
  List<double>? _caja(String proporcion) {
    switch (proporcion) {
      case '1:1':
        return const [0.0, 1.0, 0.0, 1.0];
      case '9:16':
        return const [0.0, 1.0, 0.0, 1.0];
      case '16:9':
        return const [0.0, 1.0, 0.0, 1.0];
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancelar'),
        ),
        leadingWidth: 110,
        title: const Text('Ajustar encuadre'),
        actions: [
          TextButton(
            key: const Key('encuadre-listo'),
            onPressed: () => Navigator.maybeOf(context)?.pop((_proporcion, _caja(_proporcion))),
            child: const Text('Listo'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Elige la forma del video que se guarda. El centro se mantiene.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            for (final opcion in const ['Libre', '1:1', '9:16', '16:9'])
              RadioListTile<String>(
                key: Key('encuadre-$opcion'),
                value: opcion,
                groupValue: _proporcion,
                onChanged: (v) => setState(() => _proporcion = v ?? 'Libre'),
                title: Text(opcion == 'Libre' ? 'Como está (libre)' : opcion),
              ),
          ],
        ),
      ),
    );
  }
}

class _MusicaElegida {
  final String? uri;
  final String nombre;
  final double volumen;
  final bool quitarSonido;

  const _MusicaElegida(this.uri, this.nombre, this.volumen, this.quitarSonido);
}

/// Música propia: elegir un audio del teléfono, su volumen y si se quita el
/// sonido del video.
class _MusicaPage extends StatefulWidget {
  final String? musica;
  final String nombre;
  final double volumen;
  final bool quitarSonido;

  const _MusicaPage({
    required this.musica,
    required this.nombre,
    required this.volumen,
    required this.quitarSonido,
  });

  @override
  State<_MusicaPage> createState() => _MusicaPageState();
}

class _MusicaPageState extends State<_MusicaPage> {
  static const _canal = MethodChannel('deckers.thibault.aves/editor_video');

  List<Map<String, Object?>> _audios = const [];
  bool _cargando = true;
  String? _musica;
  String _nombre = '';
  late double _volumen = widget.volumen;
  late bool _quitarSonido = widget.quitarSonido;

  @override
  void initState() {
    super.initState();
    _musica = widget.musica;
    _nombre = widget.nombre;
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final lista = await _canal.invokeListMethod<Map<Object?, Object?>>('audios');
      if (!mounted) return;
      setState(() {
        _audios = (lista ?? const [])
            .map((m) => m.map((k, v) => MapEntry('$k', v)))
            .toList();
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancelar'),
        ),
        leadingWidth: 110,
        title: const Text('Música'),
        actions: [
          TextButton(
            key: const Key('musica-listo'),
            onPressed: () => Navigator.maybeOf(context)?.pop(
              _MusicaElegida(_musica, _nombre, _volumen, _quitarSonido),
            ),
            child: const Text('Listo'),
          ),
        ],
      ),
      body: Column(
        children: [
          SwitchListTile(
            key: const Key('musica-quitar-sonido'),
            value: _quitarSonido,
            onChanged: (v) => setState(() => _quitarSonido = v),
            title: const Text('Quitar el sonido del video'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Row(
              children: [
                const Text('Volumen de la música'),
                Expanded(
                  child: Slider(
                    key: const Key('musica-volumen'),
                    value: _volumen,
                    onChanged: (v) => setState(() => _volumen = v),
                  ),
                ),
                Text('${(_volumen * 100).round()}%'),
              ],
            ),
          ),
          ListTile(
            key: const Key('musica-ninguna'),
            leading: const Icon(AIcons.clear),
            title: const Text('Sin música'),
            trailing: _musica == null ? const Icon(AIcons.checked) : null,
            onTap: () => setState(() {
              _musica = null;
              _nombre = '';
            }),
          ),
          const Divider(height: 1),
          Expanded(
            child: _cargando
                ? const Center(child: CircularProgressIndicator())
                : _audios.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'No se encontró música en el teléfono.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      )
                    : ListView.builder(
                        key: const Key('musica-lista'),
                        itemCount: _audios.length,
                        itemBuilder: (context, i) {
                          final a = _audios[i];
                          final uri = '${a['uri'] ?? ''}';
                          final nombre = '${a['nombre'] ?? 'Audio'}';
                          return ListTile(
                            leading: const Icon(AIcons.trackAudio),
                            title: Text(nombre),
                            subtitle: Text('${a['artista'] ?? ''}'),
                            trailing: _musica == uri ? const Icon(AIcons.checked) : null,
                            onTap: () => setState(() {
                              _musica = uri;
                              _nombre = nombre;
                            }),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

/// Calidad: peso y tamaño del video que se guarda.
class _CalidadPage extends StatefulWidget {
  final String calidad;
  final int alto;
  final int bitrate;
  final int largoMs;

  const _CalidadPage({
    required this.calidad,
    required this.alto,
    required this.bitrate,
    required this.largoMs,
  });

  @override
  State<_CalidadPage> createState() => _CalidadPageState();
}

class _CalidadPageState extends State<_CalidadPage> {
  late String _calidad = widget.calidad;
  late int _alto = widget.alto;

  static const _alturas = <String, int>{
    'Como está': 0,
    '720p': 720,
    '480p': 480,
  };

  /// Cuántos bits por segundo, según el alto y la calidad elegida.
  int get _bitrate {
    final alto = _alto == 0 ? 1080 : _alto;
    final base = switch (alto) {
      >= 1080 => 8000000,
      >= 720 => 4000000,
      _ => 1500000,
    };
    final factor = switch (_calidad) {
      'Alta' => 1.0,
      'Media' => 0.5,
      _ => 0.28,
    };
    return (base * factor).round();
  }

  String get _peso {
    final segundos = widget.largoMs / 1000;
    final bytes = (_bitrate / 8) * segundos * 1.08;
    final mb = bytes / (1024 * 1024);
    return mb < 1 ? '${(mb * 1024).round()} KB' : '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancelar'),
        ),
        leadingWidth: 110,
        title: const Text('Calidad'),
        actions: [
          TextButton(
            key: const Key('calidad-listo'),
            onPressed: () => Navigator.maybeOf(context)?.pop((_calidad, _alto, _bitrate)),
            child: const Text('Listo'),
          ),
        ],
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Calidad', style: theme.textTheme.titleSmall),
          ),
          for (final opcion in const ['Alta', 'Media', 'Baja'])
            RadioListTile<String>(
              key: Key('calidad-$opcion'),
              value: opcion,
              groupValue: _calidad,
              onChanged: (v) => setState(() => _calidad = v ?? 'Alta'),
              title: Text(opcion),
            ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Tamaño', style: theme.textTheme.titleSmall),
          ),
          for (final entrada in _alturas.entries)
            RadioListTile<int>(
              key: Key('alto-${entrada.key}'),
              value: entrada.value,
              groupValue: _alto,
              onChanged: (v) => setState(() => _alto = v ?? 0),
              title: Text(entrada.key),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Peso aproximado de la copia: $_peso. Es una estimación: el archivo real puede pesar algo más o algo menos.',
              key: const Key('calidad-peso'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
