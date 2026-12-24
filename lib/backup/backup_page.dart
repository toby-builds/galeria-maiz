import 'package:aves/backup/backup_engine.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/entry/extensions/props.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await BackupEngine.instance.load();
    final config = BackupEngine.instance.config;
    _urlController.text = config.serverUrl;
    _userController.text = config.serverUser;
    _passController.text = config.serverPass;
    if (mounted) {
      setState(() => _loaded = true);
    }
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
    final engine = BackupEngine.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Copia de seguridad')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListenableBuilder(
              listenable: engine,
              builder: (context, _) => _buildBody(context, engine),
            ),
    );
  }

  Widget _buildBody(BuildContext context, BackupEngine engine) {
    final config = engine.config;
    final source = context.read<CollectionSource>();
    final albums = source.rawAlbums.toList()..sort(source.compareAlbumsByName);
    final items = engine.items;

    return ListView(
      key: const Key('backup-scroll'),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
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
                        await engine.saveConfig();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Servidor guardado en este teléfono')),
                        );
                      },
                      child: const Text('Guardar servidor'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('backup-test-server'),
                      onPressed: () async {
                        final client = engine.client;
                        final ok = client == null ? false : await client.ping();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(ok ? 'El servidor responde' : 'No se pudo conectar')),
                        );
                      },
                      child: const Text('Probar'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _sectionHeader(context, 'Carpetas con copia de seguridad'),
        if (albums.isEmpty)
          const ListTile(title: Text('Todavía no hay carpetas'))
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
                await engine.saveConfig();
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
            await engine.saveConfig();
          },
        ),
        SwitchListTile(
          key: const Key('backup-switch-videos'),
          title: const Text('Copia de seguridad de vídeos'),
          value: config.videos,
          onChanged: (v) async {
            config.videos = v;
            await engine.saveConfig();
          },
        ),
        SwitchListTile(
          key: const Key('backup-switch-new-only'),
          title: const Text('Copia de seguridad de solo fotos nuevas'),
          value: config.newOnly,
          onChanged: (v) async {
            config.newOnly = v;
            await engine.saveConfig();
          },
        ),
        const Divider(),
        ListTile(
          title: Text(
            engine.running ? 'Copiando…' : 'Hacer copia ahora',
          ),
          subtitle: Text(_summary(engine)),
          trailing: engine.running
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.cloud_upload_outlined),
          key: const Key('backup-run'),
          onTap: engine.running ? null : () => _runBackup(context, engine),
        ),
        ListTile(
          title: const Text('Bajar y verificar una foto'),
          subtitle: const Text('Baja la primera copia hecha y comprueba su huella'),
          trailing: const Icon(Icons.download_outlined),
          key: const Key('backup-restore'),
          onTap: engine.running ? null : () => _restoreOne(context, engine),
        ),
        if (engine.lastMessage != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              engine.lastMessage!,
              key: const Key('backup-message'),
              style: Theme.of(context).textTheme.bodySmall,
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

  String _summary(BackupEngine engine) {
    final done = engine.items.where((v) => v.isDone).length;
    final total = engine.items.length;
    if (total == 0) return 'Sin archivos en la cola';
    return '$done de $total archivos en la nube';
  }

  String _itemSubtitle(BackupItem item) {
    final mb = (item.size / (1024 * 1024)).toStringAsFixed(1);
    if (item.state == BackupItemState.failed && item.error != null) return '${item.album} · $mb MB · ${item.error}';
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

  Future<void> _runBackup(BuildContext context, BackupEngine engine) async {
    final source = context.read<CollectionSource>();
    final candidates = <BackupCandidate>[];
    for (final entry in source.visibleEntries) {
      final path = entry.path;
      if (path == null) continue;
      final album = entry.directory;
      if (album == null || !engine.config.albums.contains(album)) continue;
      if (entry.isVideo && !engine.config.videos) continue;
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
    final added = await engine.enqueue(candidates);
    if (!context.mounted) return;
    if (added == 0 && engine.items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay archivos nuevos en las carpetas elegidas')),
      );
      return;
    }
    await engine.run();
  }

  Future<void> _restoreOne(BuildContext context, BackupEngine engine) async {
    try {
      final path = await engine.restoreFirst();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Bajada y verificada en $path')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo bajar: $e')),
      );
    }
  }
}
