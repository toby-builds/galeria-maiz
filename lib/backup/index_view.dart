import 'dart:async';
import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/index_runner.dart';
import 'package:aves/backup/index_model.dart';
import 'package:aves/backup/opus.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// Pestaña de inteligencia: ajustes del servidor, cola de indexado y búsqueda.
///
/// El servidor solo convierte miniaturas y texto en números. El índice se queda
/// en este teléfono, en la lista que guarda [IndexEngine].
class IndexView extends StatefulWidget {
  const IndexView({super.key});

  @override
  State<IndexView> createState() => _IndexViewState();
}

enum _EstadoServidor { comprobando, conectado, fallando, sinConfigurar }

class _IndexViewState extends State<IndexView> with WidgetsBindingObserver {
  bool _busy = false;
  String? _result;
  _EstadoServidor _estadoServidor = _EstadoServidor.comprobando;
  DateTime? _ultimaComprobacion;
  String _motivoServidor = '';
  Timer? _relojServidor;

  IndexEngine get _engine => IndexEngine.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine.load().then((_) {
      if (mounted) setState(() {});
      _comprobarServidor();
    });
    LocalModel.instance.refreshState().then((_) {
      if (mounted) setState(() {});
    });
    // al entrar aquí también se arranca, aunque la app no haya avisado antes
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      IndexRunner.instance.attach(context.read<CollectionSource>());
    });
    // mientras la pantalla esté abierta, se comprueba sola cada minuto
    _relojServidor = Timer.periodic(const Duration(minutes: 1), (_) => _comprobarServidor());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _relojServidor?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == .resumed) _comprobarServidor();
  }

  Future<void> _comprobarServidor() async {
    if (!_engine.config.isConfigured) {
      if (mounted) {
        setState(() {
          _estadoServidor = _EstadoServidor.sinConfigurar;
          _motivoServidor = 'Falta la dirección y el secreto del servidor.';
        });
      }
      return;
    }
    if (mounted) setState(() => _estadoServidor = _EstadoServidor.comprobando);
    try {
      await _engine.testServer();
      if (!mounted) return;
      setState(() {
        _estadoServidor = _EstadoServidor.conectado;
        _ultimaComprobacion = DateTime.now();
        _motivoServidor = '';
      });
    } on IndexFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _estadoServidor = _EstadoServidor.fallando;
        _ultimaComprobacion = DateTime.now();
        _motivoServidor = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _estadoServidor = _EstadoServidor.fallando;
        _ultimaComprobacion = DateTime.now();
        _motivoServidor = 'No se pudo hablar con el servidor.';
      });
    }
  }

  String get _horaComprobacion {
    final vez = _ultimaComprobacion;
    if (vez == null) return 'todavía sin comprobar';
    final h = vez.hour.toString().padLeft(2, '0');
    final m = vez.minute.toString().padLeft(2, '0');
    return 'última comprobación a las $h:$m';
  }

  Future<void> _configureServer() async {
    final config = _engine.config;
    final urlController = TextEditingController(text: config.serverUrl);
    final secretController = TextEditingController(text: config.secret);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Servidor de inteligencia',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('index-server-url'),
              controller: urlController,
              decoration: const InputDecoration(labelText: 'Dirección'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('index-server-secret'),
              controller: secretController,
              decoration: const InputDecoration(labelText: 'Secreto'),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('index-server-save'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(true),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    config.serverUrl = urlController.text.trim();
    config.secret = secretController.text.trim();
    await _engine.saveConfig();
    if (!mounted) return;
    setState(() => _result = 'Servidor de inteligencia guardado en este teléfono.');
  }

  /// Prueba de verdad: dice qué hay en el índice y qué devuelve una palabra.
  Future<void> _probarBusqueda() async {
    if (_busy) return;
    final controller = TextEditingController();
    final texto = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Probar la búsqueda',
        content: TextField(
          key: const Key('index-probar-texto'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Palabra (por ejemplo Movistar)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(''),
            child: const Text('Solo el índice'),
          ),
          TextButton(
            key: const Key('index-probar-run'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(controller.text),
            child: const Text('Probar'),
          ),
        ],
      ),
    );
    if (texto == null) return;
    setState(() {
      _busy = true;
      _result = 'Mirando el índice…';
    });
    try {
      final respuesta = await _engine.probar(texto);
      if (mounted) setState(() => _result = respuesta);
    } catch (e) {
      if (mounted) setState(() => _result = 'Falló la prueba: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testServer() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = 'Probando el servidor…';
    });
    try {
      await _engine.testServer();
      if (!mounted) return;
      setState(() => _result = _engine.lastMessage ?? 'El servidor respondió.');
    } on IndexFailure catch (e) {
      if (!mounted) return;
      setState(() => _result = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'No se pudo hablar con el servidor.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _indexNow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = 'Preparando…';
    });
    try {
      final source = context.read<CollectionSource>();
      final candidates = <IndexCandidate>[];
      for (final entry in source.visibleEntries) {
        final path = entry.path;
        if (path == null || !entry.isImage) continue;
        final album = entry.directory ?? '';
        candidates.add(
          IndexCandidate(
            id: IndexEngine.idFor(path, entry.dateModifiedMillis ?? 0, entry.sizeBytes ?? 0),
            path: path,
            name: path.split('/').last,
            album: album,
            takenAtMillis: entry.dateModifiedMillis ?? 0,
          ),
        );
      }
      final added = await _engine.indexNow(candidates);
      if (!mounted) return;
      setState(() {
        _result = added == 0
            ? (_engine.lastMessage ?? 'No había nada nuevo que indexar.')
            : 'Listo: $added fotos nuevas. En total hay ${_engine.total} indexadas.';
      });
    } on IndexFailure catch (e) {
      if (!mounted) return;
      setState(() => _result = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'Falló el indexado: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget build(BuildContext context) {
    final engine = _engine;
    final config = engine.config;
    return ListView(
      key: const Key('index-scroll'),
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Para buscar una foto, usa la lupa de la galería: escribe lo que sale en la foto '
            '(una playa, un perro, un cartel, un recibo) y las fotos aparecen. '
            'Esta pantalla solo conecta el buscador y lo deja listo.',
            key: const Key('index-intro'),
          ),
        ),
        _sectionHeader(context, 'Conexión con el servidor'),
        ListTile(
          key: const Key('index-server-tile'),
          leading: _puntoEstado(context),
          title: Text(_tituloServidor),
          subtitle: Text(
            _estadoServidor == _EstadoServidor.fallando ? _motivoServidor : _horaComprobacion,
            key: const Key('index-server-status'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: TextButton(
            key: const Key('index-server-configure'),
            onPressed: _busy ? null : _configureServer,
            child: const Text('Cambiar'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton(
            key: const Key('index-test'),
            onPressed: _busy ? null : _comprobarServidor,
            child: const Text('Comprobar ahora'),
          ),
        ),
        _sectionHeader(context, 'Buscador dentro del teléfono'),
        ListenableBuilder(
          listenable: LocalModel.instance,
          builder: (context, _) {
            final modelo = LocalModel.instance;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  key: const Key('model-status'),
                  title: Text(
                    modelo.isReady
                        ? 'Listo para buscar'
                        : modelo.isInstalled
                            ? 'Listo para buscar'
                            : 'Falta preparar el buscador',
                  ),
                  subtitle: Text(
                    modelo.status ?? 'Se copia una vez desde dentro de la app, sin internet. Ocupa ${LocalModel.totalMb} MB (buscador y traductor).',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Icon(
                    modelo.isReady ? AIcons.checked : AIcons.downloadAlbum,
                    color: modelo.isReady ? Theme.of(context).colorScheme.primary : null,
                  ),
                ),
                if (modelo.downloading)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: LinearProgressIndicator(value: modelo.progress == 0 ? null : modelo.progress),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      OutlinedButton(
                        key: const Key('model-download'),
                        onPressed: modelo.downloading ? null : () async {
                          setState(() => _result = 'Preparando el modelo…');
                          await modelo.instalar();
                          // el traductor de respaldo viene dentro de la app:
                          // se copia aquí para que la primera búsqueda no espere
                          await Opus.instance.instalar();
                          if (!mounted) return;
                          setState(() => _result = modelo.status);
                        },
                        child: Text(modelo.isInstalled ? 'Volver a preparar' : 'Preparar el buscador'),
                      ),
                      const SizedBox(width: 12),
                      if (modelo.isInstalled)
                        OutlinedButton(
                          key: const Key('model-delete'),
                          onPressed: modelo.downloading ? null : () async {
                            await modelo.deleteModel();
                            if (mounted) setState(() {});
                          },
                          child: const Text('Borrar'),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        ListTile(
          key: const Key('index-wifi'),
          title: const Text('Indexar solo con wifi'),
          subtitle: const Text('Para no gastar datos móviles: cada foto manda una miniatura al servidor.'),
          trailing: Switch(
            value: config.soloWifi,
            onChanged: (v) async {
              config.soloWifi = v;
              await _engine.saveConfig();
              if (mounted) setState(() {});
            },
          ),
        ),
        _sectionHeader(context, 'Preparar las fotos'),
        ListenableBuilder(
          listenable: IndexRunner.instance,
          builder: (context, _) {
            final runner = IndexRunner.instance;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  key: const Key('index-diagnostics'),
                  title: Text(runner.estadoTexto),
                  subtitle: Text(
                    'Se preparan solas, por tandas, con conexión y sin que haya que tocar nada. '
                    '${runner.totalGaleria > 0 ? 'Van ${engine.total} de ${runner.totalGaleria} fotos de la galería.' : 'Se preparan solas, por tandas.'}',
                  ),
                  leading: Icon(
                    runner.activo ? AIcons.refresh : AIcons.pause,
                    color: runner.activo ? Theme.of(context).colorScheme.primary : null,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: OutlinedButton(
                    key: const Key('index-run'),
                    onPressed: _busy ? null : () async {
                      final runner = IndexRunner.instance;
                      if (runner.activo) {
                        await runner.pausar();
                      } else {
                        await runner.reanudar();
                      }
                      if (mounted) setState(() {});
                    },
                    child: Text(runner.activo ? 'Pausar' : 'Revisar ahora'),
                  ),
                ),
              ],
            );
          },
        ),
        if (_engine.fallidas.isNotEmpty)
          ListTile(
            key: const Key('index-fallidas'),
            title: Text('${_engine.fallidas.length} fotos no se pueden preparar'),
            subtitle: Text('Motivo más común: ${_engine.motivoFallos}. Si quiere volver a intentarlo, toque Reintentar.'),
            leading: const Icon(AIcons.error),
            trailing: TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      await _engine.reintentarFallidas();
                      if (mounted) setState(() {});
                    },
              child: const Text('Reintentar'),
            ),
          ),
        _sectionHeader(context, 'Probar la búsqueda'),
        ListTile(
          key: const Key('index-probar'),
          title: const Text('Qué hay de verdad en el índice'),
          subtitle: const Text('Dice cuántas fotos tienen números guardados, si el buscador está listo y qué devuelve una palabra.'),
          leading: const Icon(AIcons.search),
          onTap: _busy ? null : _probarBusqueda,
        ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(_result!, key: const Key('index-result')),
          ),
      ],
    );
  }

  String get _tituloServidor => switch (_estadoServidor) {
        _EstadoServidor.comprobando => 'Comprobando…',
        _EstadoServidor.conectado => 'Conectado',
        _EstadoServidor.fallando => 'Sin conexión con el servidor',
        _EstadoServidor.sinConfigurar => 'Falta conectar el servidor',
      };

  Widget _puntoEstado(BuildContext context) {
    final color = switch (_estadoServidor) {
      _EstadoServidor.conectado => const Color(0xFF2E7D32),
      _EstadoServidor.fallando => Theme.of(context).colorScheme.error,
      _EstadoServidor.comprobando => Theme.of(context).colorScheme.outline,
      _EstadoServidor.sinConfigurar => Theme.of(context).colorScheme.outline,
    };
    return Container(
      key: const Key('index-server-dot'),
      width: 14,
      height: 14,
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }

  Widget _sectionHeader(BuildContext context, String label) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
      );
}
