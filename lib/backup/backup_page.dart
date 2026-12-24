import 'package:aves/backup/backup_engine.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Pantalla de copia de seguridad de Galería Maíz.
///
/// Reglas que sigue esta pantalla:
/// - abre al instante: nunca se queda en un indicador de carga;
/// - si algo falla, lo escribe en pantalla en vez de quedarse en blanco;
/// - siempre muestra una línea de diagnóstico con lo que ve.
class BackupPage extends StatefulWidget {
  static const routeName = '/backup';

  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();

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
      final config = _engine.config;
      _urlController.text = config.serverUrl;
      _userController.text = config.serverUser;
      _passController.text = config.serverPass;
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
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Copia de seguridad')),
      body: ListenableBuilder(
        listenable: _engine,
        builder: (context, _) => _safeBody(context),
      ),
    );
  }

  Widget _safeBody(BuildContext context) {
    try {
      return _buildBody(context);
    } catch (e, st) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Text(
            'La pantalla falló al dibujarse:\n$e\n\n$st',
            key: const Key('backup-build-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      );
    }
  }

  Widget _buildBody(BuildContext context) {
    final config = _engine.config;
    final source = context.read<CollectionSource>();
    final albums = source.rawAlbums.toList()..sort(source.compareAlbumsByName);
    final items = _engine.items;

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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              TextField(
                key: const Key('backup-server-url'),
                controller: _urlController,
                decoration: const InputDecoration(labelText: 'Dirección'),
                onChanged: (v) => config.serverUrl = v.trim(),
              ),
              TextField(
                key: const Key('backup-server-user'),
                controller: _userController,
                decoration: const InputDecoration(labelText: 'Usuario'),
                onChanged: (v) => config.serverUser = v.trim(),
              ),
              TextField(
                key: const Key('backup-server-pass'),
                controller: _passController,
                decoration: const InputDecoration(labelText: 'Contraseña'),
                obscureText: true,
                onChanged: (v) => config.serverPass = v.trim(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('backup-save-server'),
                      onPressed: () async {
                        await _engine.saveConfig();
                        if (!mounted) return;
                        setState(() => _result = 'Servidor guardado en este teléfono.');
                      },
                      child: const Text('Guardar servidor'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('backup-test-server'),
                      onPressed: _testServer,
                      child: const Text('Probar el servidor'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _sectionHeader(context, 'Carpetas con copia de seguridad'),
        if (albums.isEmpty)
          ListTile(
            key: const Key('backup-no-albums'),
            title: const Text('Aves todavía no tiene carpetas cargadas'),
            subtitle: const Text('Espera a que termine de leer el teléfono y vuelve a intentarlo'),
            trailing: IconButton(
              key: const Key('backup-retry-albums'),
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() {}),
            ),
          )
        else
          ...albums.map((album) {
            final selected = config.albums.contains(album);
            final label = source.getStoredAlbumDisplayName(context, album);
            return ListTile(
              key: Key('backup-album-${album.hashCode}'),
              title: Text(label),
              subtitle: Text(album, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Icon(selected ? Icons.check_circle : Icons.add_circle_outline),
              onTap: () async {
                if (selected) {
                  config.albums.remove(album);
                } else {
                  config.albums.add(album);
                }
                await _engine.saveConfig();
              },
            );
          }),
        _sectionHeader(context, 'Ajustes de copia de seguridad'),
        SwitchListTile(
          key: const Key('backup-switch-mobile-data'),
          title: const Text('Copia de seguridad usando datos móviles'),
          value: config.mobileData,
          onChanged: (v) async {
            config.mobileData = v;
            await _engine.saveConfig();
          },
        ),
        SwitchListTile(
          key: const Key('backup-switch-videos'),
          title: const Text('Copia de seguridad de vídeos'),
          value: config.videos,
          onChanged: (v) async {
            config.videos = v;
            await _engine.saveConfig();
          },
        ),
        SwitchListTile(
          key: const Key('backup-switch-new-only'),
          title: const Text('Copia de seguridad de solo fotos nuevas'),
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
              FilledButton.icon(
                key: const Key('backup-run'),
                onPressed: _busy ? null : _runBackup,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(_engine.running ? 'Copiando…' : 'Copiar ahora a R2'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('backup-restore'),
                onPressed: _busy ? null : _restoreOne,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Bajar y verificar una foto'),
              ),
              if (_result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _result!,
                    key: const Key('backup-result'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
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
    }
  }

  Future<void> _testServer() async {
    await _engine.saveConfig();
    final client = _engine.client;
    if (client == null) {
      setState(() => _serverStatus = 'faltan datos');
      return;
    }
    setState(() => _serverStatus = 'probando…');
    final ok = await client.ping();
    if (!mounted) return;
    setState(() {
      _serverStatus = ok ? 'responde' : 'no responde';
      _result = ok ? 'El servidor respondió correctamente.' : 'El servidor no respondió. Revisa dirección, usuario y contraseña.';
    });
  }

  Future<void> _runBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = 'Copiando…';
    });
    try {
      await _engine.saveConfig();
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
      final added = await _engine.enqueue(candidates);
      await _engine.run();
      if (!mounted) return;
      final done = _engine.items.where((v) => v.isDone).length;
      final failed = _engine.items.where((v) => v.state == BackupItemState.failed).length;
      setState(() {
        _result = 'Resultado: $done copiadas y verificadas, $failed con error, ${_engine.items.length} en total. '
            '${_engine.lastMessage ?? ''}'
            '${added == 0 ? ' (no había archivos nuevos)' : ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'Falló la copia: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreOne() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = 'Bajando…';
    });
    try {
      final path = await _engine.restoreFirst();
      if (!mounted) return;
      setState(() => _result = 'Bajada y verificada: $path');
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = 'No se pudo bajar: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
