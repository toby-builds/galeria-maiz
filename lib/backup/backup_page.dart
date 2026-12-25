import 'package:aves/backup/backup_engine.dart';
import 'package:aves/backup/backup_runner.dart';
import 'package:aves/backup/carpetas.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/backup/download_page.dart';
import 'package:aves/backup/index_view.dart';
import 'package:aves/model/dynamic_albums.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// Pantalla de copia de seguridad de Galería Maíz.
///
/// Reglas que sigue:
/// - abre al instante: nunca se queda en un indicador de carga;
/// - si algo falla, lo escribe en pantalla en vez de quedarse en blanco;
/// - siempre muestra una línea de diagnóstico con lo que ve;
/// - usa solo controles que Aves ya usa en sus propias pantallas.
class BackupPage extends StatefulWidget {
  static const routeName = '/backup';

  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool _loaded = false;
  bool _busy = false;
  String? _initError;
  String _serverStatus = 'sin probar';
  String? _result;

  BackupEngine get _engine => BackupEngine.instance;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    String? error;
    try {
      await _engine.load();
      _engine.startSession();
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    setState(() {
      _initError = error;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    // One entry in the drawer, two sides of the same job: uploading and
    // downloading. Kept as tabs so the menu does not grow another entry.
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Copia de seguridad'),
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('tab-subir'), text: 'Subir al servidor'),
              Tab(key: Key('tab-bajar'), text: 'Bajar del servidor'),
              Tab(key: Key('tab-inteligencia'), text: 'Inteligencia'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ListenableBuilder(
              listenable: _engine,
              builder: (context, _) => _safeBody(context),
            ),
            const DownloadView(),
            const IndexView(),
          ],
        ),
      ),
    );
  }

  Widget _safeBody(BuildContext context) {
    try {
      return _buildBody(context);
    } catch (e, st) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Text(
          'La pantalla falló al dibujarse:\n$e\n\n$st',
          key: const Key('backup-build-error'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
  }

  Widget _buildBody(BuildContext context) {
    final config = _engine.config;
    final source = context.read<CollectionSource>();
    final albums = source.rawAlbums.toList()..sort(source.compareAlbumsByName);
    // Only what this visit to the screen did: the queue underneath keeps the
    // unfinished uploads, but the status list starts clean.
    final items = _engine.items.where((v) => v.session == _engine.session).toList();

    return ListView(
      key: const Key('backup-scroll'),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Diagnóstico: ${source.visibleEntries.length} archivos en el teléfono · '
            '${albums.length} carpetas · ${items.length} en la cola · '
            'servidor: ${config.isServerConfigured ? 'configurado' : 'sin configurar'} · '
            'worker: $_serverStatus',
            key: const Key('backup-diagnostics'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (_initError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'No se pudo leer lo guardado en el teléfono: $_initError. Se empieza de cero.',
              key: const Key('backup-init-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        _sectionHeader(context, 'Servidor'),
        ListTile(
          key: const Key('backup-server-tile'),
          title: Text(config.isServerConfigured ? 'Servidor configurado' : 'Servidor sin configurar'),
          subtitle: Text(config.serverUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: TextButton(
            key: const Key('backup-server-configure'),
            onPressed: _configureServer,
            child: const Text('Configurar'),
          ),
        ),
        _sectionHeader(context, 'Carpetas que se suben'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            'Marca las carpetas que quieres subir. Solo se sube lo marcado, y solo cuando toques el botón.',
            key: const Key('backup-folders-help'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (albums.isEmpty)
          const ListTile(
            key: Key('backup-no-albums'),
            title: Text('Todavía no hay carpetas cargadas'),
            subtitle: Text('Espera a que la app lea el teléfono y vuelve a entrar'),
          )
        else ...[
          Row(
            children: [
              TextButton(
                key: const Key('backup-folders-all'),
                onPressed: () async {
                  config.albums
                    ..clear()
                    ..addAll(albums);
                  await _engine.saveConfig();
                  setState(() {});
                },
                child: const Text('Todas'),
              ),
              TextButton(
                key: const Key('backup-folders-none'),
                onPressed: () async {
                  config.albums.clear();
                  await _engine.saveConfig();
                  setState(() {});
                },
                child: const Text('Ninguna'),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text('${config.albums.length} de ${albums.length}'),
              ),
            ],
          ),
          ...albums.map((album) {
            final selected = config.albums.contains(album);
            final label = source.getStoredAlbumDisplayName(context, album);
            return ListTile(
              key: Key('backup-album-${album.hashCode}'),
              title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(album, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Checkbox(
                value: selected,
                onChanged: (v) async {
                  if (v == true) {
                    config.albums.add(album);
                  } else {
                    config.albums.remove(album);
                  }
                  await _engine.saveConfig();
                  setState(() {});
                },
              ),
              onTap: () async {
                if (selected) {
                  config.albums.remove(album);
                } else {
                  config.albums.add(album);
                }
                await _engine.saveConfig();
                setState(() {});
              },
            );
          }),
        ],
        _sectionHeader(context, 'Álbumes de la app'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            'Los álbumes que creas dentro de la app. Al marcarlos se suben las fotos que caen en su filtro, '
            'y el nombre del álbum queda apuntado en cada foto. Una foto que entre por la carpeta y por el '
            'álbum se sube una sola vez: va por su huella.',
            key: const Key('backup-app-albums-help'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (dynamicAlbums.all.isEmpty)
          const ListTile(
            key: Key('backup-no-app-albums'),
            title: Text('No hay álbumes de la app'),
            subtitle: Text('Los que crees en Álbumes aparecerán aquí'),
          )
        else
          ...(dynamicAlbums.all.toList()..sort((a, b) => a.name.compareTo(b.name))).map((album) {
            final selected = config.albumesApp.contains(album.name);
            var cuantas = 0;
            try {
              for (final entry in source.allEntries) {
                if (album.filter.positiveTest(entry)) cuantas++;
              }
            } catch (_) {
              cuantas = 0;
            }
            return ListTile(
              key: Key('backup-app-album-${album.name.hashCode}'),
              title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('Álbum de la app · $cuantas fotos', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Checkbox(
                value: selected,
                onChanged: (v) async {
                  if (v == true) {
                    config.albumesApp.add(album.name);
                  } else {
                    config.albumesApp.remove(album.name);
                  }
                  await _engine.saveConfig();
                  setState(() {});
                },
              ),
              onTap: () async {
                if (selected) {
                  config.albumesApp.remove(album.name);
                } else {
                  config.albumesApp.add(album.name);
                }
                await _engine.saveConfig();
                setState(() {});
              },
            );
          }),
        ListenableBuilder(
          listenable: BackupRunner.instance,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              BackupRunner.instance.estado,
              key: const Key('backup-auto-estado'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        _sectionHeader(context, 'Ajustes de copia de seguridad'),
        _switchTile(
          key: const Key('backup-switch-mobile-data'),
          title: 'Copia de seguridad usando datos móviles',
          value: config.mobileData,
          onChanged: (v) async {
            config.mobileData = v;
            await _engine.saveConfig();
          },
        ),
        _switchTile(
          key: const Key('backup-switch-videos'),
          title: 'Copia de seguridad de vídeos',
          value: config.videos,
          onChanged: (v) async {
            config.videos = v;
            await _engine.saveConfig();
          },
        ),
        _switchTile(
          key: const Key('backup-switch-new-only'),
          title: 'Copia de seguridad de solo fotos nuevas',
          value: config.newOnly,
          onChanged: (v) async {
            config.newOnly = v;
            await _engine.saveConfig();
          },
        ),
        _sectionHeader(context, 'Acciones'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton(
                key: const Key('backup-run'),
                onPressed: _busy ? null : _runBackup,
                child: Text(
                  _engine.running
                      ? 'Copiando…'
                      : config.albums.isEmpty
                          ? 'Subir lo marcado'
                          : 'Subir lo marcado (${config.albums.length})',
                ),
              ),
              if (_result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _result!,
                    key: const Key('backup-result'),
                  ),
                ),
            ],
          ),
        ),
        _sectionHeader(context, 'Estado de la copia de seguridad'),
        if (items.isEmpty)
          const ListTile(title: Text('Ningún archivo todavía'))
        else
          ...items.map(
            (item) => ListTile(
              key: Key('backup-item-${item.sha256.isEmpty ? item.name : item.sha256}'),
              title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_itemSubtitle(item)),
              trailing: Text(
                item.isDone ? 'Copia hecha ✔' : _stateLabel(item),
                style: TextStyle(
                  color: item.state == BackupItemState.failed ? Theme.of(context).colorScheme.error : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _switchTile({
    required Key key,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return ListTile(
      key: key,
      title: Text(title),
      trailing: Switch(value: value, onChanged: onChanged),
      onTap: () => onChanged(!value),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );

  String _itemSubtitle(BackupItem item) {
    final mb = (item.size / (1024 * 1024)).toStringAsFixed(1);
    if (item.isMissing) {
      return '${item.album} · $mb MB · borrado del teléfono, no se copia';
    }
    if (item.state == BackupItemState.failed && item.error != null) {
      return '${item.album} · $mb MB · ${item.error}';
    }
    return '${item.album} · $mb MB';
  }

  String _stateLabel(BackupItem item) {
    switch (item.state) {
      case BackupItemState.pending:
        return 'En cola';
      case BackupItemState.hashing:
        return 'Calculando huella';
      case BackupItemState.uploading:
        return '${item.chunksDone}/${item.chunksTotal}';
      case BackupItemState.verifying:
        return 'Verificando';
      case BackupItemState.done:
        return 'Copia hecha ✔';
      case BackupItemState.failed:
        return 'Error';
      case BackupItemState.missing:
        return 'Ya no está en el teléfono';
    }
  }

  Future<void> _configureServer() async {
    final config = _engine.config;
    final urlController = TextEditingController(text: config.serverUrl);
    final userController = TextEditingController(text: config.serverUser);
    final passController = TextEditingController(text: config.serverPass);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Servidor',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('backup-server-url'),
              controller: urlController,
              decoration: const InputDecoration(labelText: 'Dirección'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('backup-server-user'),
              controller: userController,
              decoration: const InputDecoration(labelText: 'Usuario'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('backup-server-pass'),
              controller: passController,
              decoration: const InputDecoration(labelText: 'Contraseña'),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('backup-server-test'),
            onPressed: () async {
              config.serverUrl = urlController.text.trim();
              config.serverUser = userController.text.trim();
              config.serverPass = passController.text.trim();
              await _engine.saveConfig();
              final client = _engine.client;
              final ok = client == null ? false : await client.ping();
              if (!mounted) return;
              setState(() {
                _serverStatus = ok ? 'responde' : 'no responde';
                _result = ok
                    ? 'El servidor respondió correctamente.'
                    : 'El servidor no respondió. Revisa dirección, usuario y contraseña.';
              });
            },
            child: const Text('Probar'),
          ),
          TextButton(
            key: const Key('backup-server-save'),
            onPressed: () async {
              config.serverUrl = urlController.text.trim();
              config.serverUser = userController.text.trim();
              config.serverPass = passController.text.trim();
              await _engine.saveConfig();
              if (!mounted) return;
              setState(() => _result = 'Servidor guardado en este teléfono.');
              Navigator.maybeOf(dialogContext)?.pop();
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );

    urlController.dispose();
    userController.dispose();
    passController.dispose();
  }

  Future<void> _elegirYSubir() async {
    final source = context.read<CollectionSource>();
    final carpetas = source.rawAlbums.toList()..sort(source.compareAlbumsByName);
    if (carpetas.isEmpty) {
      setState(() => _result = 'Todavía no hay carpetas cargadas. Espera a que la app lea el teléfono.');
      return;
    }
    final elegidas = await elegirCarpetas(
      context,
      titulo: 'Subir al servidor',
      accion: 'Subir lo elegido',
      carpetas: carpetas,
      elegidas: _engine.config.albums,
      etiqueta: (c) => source.getStoredAlbumDisplayName(context, c),
    );
    if (elegidas == null) return;
    _engine.config.albums
      ..clear()
      ..addAll(elegidas);
    await _engine.saveConfig();
    await _runBackup();
  }

  Future<void> _runBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = 'Copiando…';
    });
    try {
      final source = context.read<CollectionSource>();
      final candidates = <BackupCandidate>[];
      for (final entry in source.visibleEntries) {
        final path = entry.path;
        if (path == null) continue;
        final album = entry.directory;
        if (album == null || !_engine.config.albums.contains(album)) continue;
        if (entry.isVideo && !_engine.config.videos) continue;
        if (!entry.isImage && !entry.isVideo) continue;
        candidates.add(
          BackupCandidate(
            path: path,
            name: path.split('/').last,
            album: album,
            size: entry.sizeBytes ?? 0,
            mtimeMillis: entry.dateModifiedMillis ?? 0,
          ),
        );
      }
      if (candidates.isEmpty) {
        if (!mounted) return;
        setState(() => _result = 'No hay archivos en las carpetas elegidas. Toca una carpeta de la lista para incluirla.');
        return;
      }
      if (!_engine.config.isServerConfigured) {
        if (!mounted) return;
        setState(() => _result = 'Falta configurar el servidor. Toca "Configurar" arriba.');
        return;
      }
      final added = await _engine.enqueue(candidates);
      await _engine.run();
      if (!mounted) return;
      final sessionItems = _engine.items.where((v) => v.session == _engine.session).toList();
      final done = sessionItems.where((v) => v.isDone).length;
      final failed = sessionItems.where((v) => v.state == BackupItemState.failed).length;
      final missing = sessionItems.where((v) => v.isMissing).length;
      setState(() {
        _result = 'Resultado: $done copiadas y verificadas, $failed con error'
            '${missing > 0 ? ', $missing ya no están en el teléfono' : ''}, '
            '${sessionItems.length} en total.${added == 0 ? ' No había archivos nuevos.' : ''} '
            '${_engine.lastMessage ?? ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'Falló la copia: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }}
