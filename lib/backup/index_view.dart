import 'package:aves/backup/index_engine.dart';
import 'package:aves/backup/index_model.dart';
import 'package:aves/backup/personas.dart';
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
  List<IndexedPhoto> _found = const [];
  final _personas = Personas();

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

  Future<void> _search() async {
    if (_busy) return;
    final controller = TextEditingController();
    final texto = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Buscar en las fotos',
        content: TextField(
          key: const Key('index-search-text'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Qué buscar (playa, perro, recibo…)'),
          onSubmitted: (v) => Navigator.maybeOf(dialogContext)?.pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(null),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('index-search-go'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(controller.text),
            child: const Text('Buscar'),
          ),
        ],
      ),
    );
    if (texto == null || texto.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _result = 'Buscando «${texto.trim()}»…';
    });
    try {
      final found = await _engine.search(texto);
      if (!mounted) return;
      setState(() {
        _found = found;
        _result = found.isEmpty
            ? 'No encontré fotos para «${texto.trim()}».'
            : '${found.length} foto(s) para «${texto.trim()}».';
      });
    } on IndexFailure catch (e) {
      if (!mounted) return;
      setState(() => _result = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'La búsqueda falló.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Future<void> _agrupar() async {
    setState(() => _busy = true);
    await _engine.load();
    await _personas.agrupar(_engine.photos);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _nombrar(Persona persona) async {
    final controller = TextEditingController(text: persona.nombre ?? '');
    final nombre = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Poner nombre',
        content: TextField(
          key: const Key('persona-nombre'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (nombre != null) {
      await _personas.ponerNombre(persona, nombre);
      if (mounted) setState(() {});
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
            'Diagnóstico: ${engine.total} fotos con números en el teléfono · '
            'hoy ${engine.doneToday} de ${config.dailyLimit} · '
            'servidor: ${config.isConfigured ? 'configurado' : 'sin configurar'}',
            key: const Key('index-diagnostics'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        _sectionHeader(context, 'Servidor'),
        ListTile(
          key: const Key('index-server-tile'),
          title: Text(config.isConfigured ? 'Servidor configurado' : 'Servidor sin configurar'),
          subtitle: Text(config.serverUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: TextButton(
            key: const Key('index-server-configure'),
            onPressed: _busy ? null : _configureServer,
            child: const Text('Configurar'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              OutlinedButton(
                key: const Key('index-test'),
                onPressed: _busy ? null : _testServer,
                child: const Text('Probar'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  key: const Key('index-run'),
                  onPressed: _busy || engine.running ? null : _indexNow,
                  child: Text(engine.running ? 'Indexando…' : 'Indexar ahora'),
                ),
              ),
            ],
          ),
        ),
        _sectionHeader(context, 'Modelo en el teléfono'),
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
                        ? 'Modelo cargado y listo'
                        : modelo.isInstalled
                            ? 'Modelo descargado'
                            : 'Modelo sin descargar',
                  ),
                  subtitle: Text(
                    modelo.status ?? 'Hace falta para buscar sin internet (unos 175 MB).',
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
                          setState(() => _result = 'Descargando el modelo…');
                          await modelo.download();
                          if (!mounted) return;
                          setState(() => _result = modelo.status);
                        },
                        child: Text(modelo.isInstalled ? 'Volver a descargar' : 'Descargar el modelo'),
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
        _sectionHeader(context, 'Buscar'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            key: const Key('index-search'),
            onPressed: _busy ? null : _search,
            icon: const Icon(AIcons.search),
            label: const Text('Buscar por lo que sale en la foto'),
          ),
        ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(_result!, key: const Key('index-result')),
          ),
        _sectionHeader(context, 'Personas'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            key: const Key('personas-agrupar'),
            onPressed: _busy || _personas.agrupando ? null : _agrupar,
            icon: const Icon(AIcons.authorPerson),
            label: Text(_personas.agrupando ? 'Agrupando…' : 'Agrupar caras'),
          ),
        ),
        if (_personas.mensaje.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(_personas.mensaje, key: const Key('personas-result')),
          ),
        ..._personas.lista.map(
          (persona) => ListTile(
            key: Key('persona-${persona.id}'),
            title: Text(persona.etiqueta),
            subtitle: Text('${persona.fotos.length} ${persona.fotos.length == 1 ? 'foto' : 'fotos'}'),
            leading: const Icon(AIcons.authorPerson),
            trailing: TextButton(
              key: Key('persona-nombrar-${persona.id}'),
              onPressed: () => _nombrar(persona),
              child: const Text('Nombre'),
            ),
          ),
        ),
        ..._found.map(
          (p) => ListTile(
            key: Key('index-found-${p.id}'),
            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              p.texto.isNotEmpty
                  ? '${p.album} · "${p.texto}"'
                  : p.codigos.isNotEmpty
                      ? '${p.album} · código ${p.codigos.first}'
                      : p.album,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            leading: const Icon(AIcons.image),
          ),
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
