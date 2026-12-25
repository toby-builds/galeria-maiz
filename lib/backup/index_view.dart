import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/index_runner.dart';
import 'package:aves/backup/index_model.dart';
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

class _IndexViewState extends State<IndexView> {
  bool _busy = false;
  String? _result;

  IndexEngine get _engine => IndexEngine.instance;

  @override
  void initState() {
    super.initState();
    _engine.load().then((_) {
      if (mounted) setState(() {});
    });
    LocalModel.instance.refreshState().then((_) {
      if (mounted) setState(() {});
    });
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
      padding: const EdgeInsets.only(bottom: 32),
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
          title: Text(config.isConfigured ? 'Servidor conectado' : 'Falta conectar el servidor'),
          subtitle: Text(config.serverUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: TextButton(
            key: const Key('index-server-configure'),
            onPressed: _busy ? null : _configureServer,
            child: const Text('Configurar'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton(
            key: const Key('index-test'),
            onPressed: _busy ? null : _testServer,
            child: const Text('Probar la conexión'),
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
                            ? 'Preparado (falta cargarlo)'
                            : 'Falta preparar el buscador',
                  ),
                  subtitle: Text(
                    modelo.status ?? 'Se copia una vez desde dentro de la app, sin internet. Ocupa 197 MB.',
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
                    'Hoy van ${engine.doneToday} de ${config.dailyLimit}.',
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
                      await IndexRunner.instance.revisar();
                      if (mounted) setState(() {});
                    },
                    child: const Text('Revisar ahora'),
                  ),
                ),
              ],
            );
          },
        ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(_result!, key: const Key('index-result')),
          ),
      ],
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
