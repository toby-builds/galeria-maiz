import 'package:aves/backup/backup_engine.dart';
import 'package:aves/backup/carpetas.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/services/common/services.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Pestaña para bajar del servidor: lee los manifiestos de la nube y deja
/// elegir qué archivo, o un álbum entero, para bajar y verificar.
///
/// Vive dentro de la pantalla de Copia de seguridad, no tiene pantalla propia.
class DownloadView extends StatefulWidget {
  const DownloadView({super.key});

  @override
  State<DownloadView> createState() => _DownloadViewState();
}

class _DownloadViewState extends State<DownloadView> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _result;
  String? _lastPath;
  List<CloudItem> _items = const [];
  final Set<String> _marcadas = {};

  BackupEngine get _engine => BackupEngine.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await _engine.listCloud();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on BackupFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo leer lo que hay en la nube.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(error, key: const Key('download-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Reintentar')),
          ],
        ),
      );
    }

    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _items.isEmpty ? 'Nada en la nube todavía' : '${_items.length} archivo(s) en la nube',
                key: const Key('download-count'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(
              key: const Key('download-refresh'),
              onPressed: _busy ? null : _load,
              child: const Text('Actualizar'),
            ),
          ],
        ),
      ),
    ];
    final carpetas = _items.map((v) => v.album).toSet().toList()..sort();
    if (carpetas.isNotEmpty) {
      if (_marcadas.isEmpty) _marcadas.addAll(carpetas);
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Marca las carpetas que quieres bajar del servidor.',
            key: const Key('download-folders-help'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
      children.add(
        Row(
          children: [
            TextButton(
              key: const Key('download-folders-all'),
              onPressed: () => setState(() {
                if (_marcadas.length == carpetas.length) {
                  _marcadas.clear();
                } else {
                  _marcadas.addAll(carpetas);
                }
              }),
              child: Text(_marcadas.length == carpetas.length ? 'Quitar todas' : 'Todas'),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text('${_marcadas.length} de ${carpetas.length}'),
            ),
          ],
        ),
      );
      children.addAll(
        carpetas.map(
          (carpeta) => ListTile(
            key: Key('download-folder-${carpeta.hashCode}'),
            title: Text(_albumLabel(carpeta), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${_items.where((v) => v.album == carpeta).length} archivos'),
            trailing: Checkbox(
              value: _marcadas.contains(carpeta),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _marcadas.add(carpeta);
                } else {
                  _marcadas.remove(carpeta);
                }
              }),
            ),
            onTap: () => setState(() {
              if (_marcadas.contains(carpeta)) {
                _marcadas.remove(carpeta);
              } else {
                _marcadas.add(carpeta);
              }
            }),
          ),
        ),
      );
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: OutlinedButton(
            key: const Key('download-carpetas'),
            onPressed: _busy || _marcadas.isEmpty ? null : _bajarMarcadas,
            child: Text(_marcadas.isEmpty ? 'Marca alguna carpeta' : 'Bajar lo marcado (${_marcadas.length})'),
          ),
        ),
      );
    }
    if (_result != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(_result!, key: const Key('download-result')),
        ),
      );
    }
    if (_lastPath != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: OutlinedButton.icon(
            key: const Key('download-view'),
            onPressed: _busy ? null : _openLast,
            icon: const Icon(AIcons.image),
            label: const Text('Ver la foto'),
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      children.add(const ListTile(title: Text('No hay nada en la nube todavía')));
    } else {
      String? currentAlbum;
      for (final item in _items) {
        if (item.album != currentAlbum) {
          currentAlbum = item.album;
          final albumItems = _items.where((v) => v.album == currentAlbum).toList();
          children.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _albumLabel(item.album),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    key: Key('download-album-${item.album.hashCode}'),
                    onPressed: _busy ? null : () => _downloadAlbum(item.album),
                    child: Text('Bajar la carpeta (${albumItems.length})'),
                  ),
                ],
              ),
            ),
          );
        }
        children.add(
          ListTile(
            key: Key('download-item-${item.sha256}'),
            title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${_dateLabel(item.savedAt)} · ${_sizeLabel(item.size)}'),
            trailing: const Icon(AIcons.downloadAlbum),
            onTap: _busy ? null : () => _downloadOne(item),
          ),
        );
      }
    }

    return ListView(
      key: const Key('download-scroll'),
      padding: const EdgeInsets.only(bottom: 32),
      children: children,
    );
  }

  String _albumLabel(String album) {
    if (album.isEmpty) return 'Sin carpeta';
    var path = album;
    const root = BackupEngine.storageRoot;
    if (path.startsWith('$root/')) path = path.substring(root.length + 1);
    final parts = path.split('/').where((v) => v.isNotEmpty).toList();
    if (parts.isEmpty) return album;
    return parts.length >= 2 ? parts.sublist(parts.length - 2).join('/') : parts.last;
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return 'sin fecha';
    final local = date.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year} ${two(local.hour)}:${two(local.minute)}';
  }

  String _sizeLabel(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';

  Future<void> _downloadOne(CloudItem item) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _lastPath = null;
      _result = 'Bajando ${item.name}…';
    });
    try {
      final path = await _engine.restoreSha(
        sha: item.sha256,
        name: item.name,
        expectedSize: item.size,
        chunks: item.chunks,
        album: item.album,
      );
      if (!mounted) return;
      setState(() {
        _lastPath = path;
        _result = '${item.name}: bajada y verificada.\n${_whereLabel(path)}: $path';
      });
    } on BackupFailure catch (e) {
      if (!mounted) return;
      setState(() => _result = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = '${item.name}: no se pudo bajar.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bajarMarcadas() async {
    for (final carpeta in _marcadas.toList()) {
      await _downloadAlbum(carpeta);
    }
  }

  Future<void> _elegirYBajar() async {
    final carpetas = _items.map((v) => v.album).toSet().toList()..sort();
    if (carpetas.isEmpty) {
      setState(() => _result = 'No hay nada en la nube todavía.');
      return;
    }
    final elegidas = await elegirCarpetas(
      context,
      titulo: 'Bajar del servidor',
      accion: 'Bajar lo elegido',
      carpetas: carpetas,
      elegidas: carpetas.toSet(),
      etiqueta: _albumLabel,
    );
    if (elegidas == null) return;
    for (final carpeta in elegidas) {
      await _downloadAlbum(carpeta);
    }
  }

  Future<void> _downloadAlbum(String album) async {
    if (_busy) return;
    final items = _items.where((v) => v.album == album).toList();
    if (items.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Bajar la carpeta',
        content: Text('¿Bajar ${items.length} archivo(s) de ${_albumLabel(album)}? Se verifica cada uno al bajarlo.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('download-album-confirm'),
            onPressed: () => Navigator.maybeOf(dialogContext)?.pop(true),
            child: const Text('Bajar'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() {
      _busy = true;
      _lastPath = null;
      _result = 'Bajando ${items.length} archivo(s)…';
    });
    var done = 0;
    var failed = 0;
    String? lastPath;
    for (final item in items) {
      if (!mounted) return;
      setState(() => _result = 'Bajando ${done + failed + 1} de ${items.length}: ${item.name}');
      try {
        lastPath = await _engine.restoreSha(
          sha: item.sha256,
          name: item.name,
          expectedSize: item.size,
          chunks: item.chunks,
          album: item.album,
        );
        done++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastPath = failed == 0 ? lastPath : null;
      final folder = lastPath != null ? lastPath.substring(0, lastPath.lastIndexOf('/')) : null;
      _result = 'Resultado: $done bajadas y verificadas, $failed con error, de ${items.length}.'
          '${folder != null ? '\n${_whereLabel(lastPath!)}\n$folder' : ''}';
    });
  }

  /// Names the folder a restored file really landed in, from its real path.
  String _whereLabel(String path) {
    const root = BackupEngine.storageRoot;
    if (path.startsWith('${BackupEngine.downloadsPath}/')) return 'Guardada en Descargas';
    if (path.startsWith('$root/')) {
      final folder = path.substring(root.length + 1, path.lastIndexOf('/'));
      return 'Guardada en el álbum $folder';
    }
    return 'Guardada en la carpeta temporal de la app';
  }

  static const _mimeByExtension = <String, String>{
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'avif': 'image/avif',
    'bmp': 'image/bmp',
    'mp4': 'video/mp4',
    'mov': 'video/quicktime',
    'mkv': 'video/x-matroska',
    'webm': 'video/webm',
  };

  String _mimeTypeOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0) return 'image/*';
    return _mimeByExtension[name.substring(dot + 1).toLowerCase()] ?? 'image/*';
  }

  /// Opens the file we just saved in our own viewer, so it needs no searching.
  Future<void> _openLast() async {
    final path = _lastPath;
    if (path == null) return;
    final name = path.split('/').last;
    final mimeType = _mimeTypeOf(name);
    try {
      final uri = await mediaStoreService.scanFile(path, mimeType);
      if (!mounted) return;
      if (uri == null) {
        setState(() => _result = '$name se guardó en $path, pero la galería no lo pudo abrir.');
        return;
      }
      final opened = await appService.openInSelf(uri.toString(), mimeType);
      if (!mounted) return;
      if (!opened) {
        setState(() => _result = '$name se guardó en $path, pero no se pudo abrir el visor.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _result = '$name se guardó en $path, pero no se pudo abrir el visor.');
    }
  }
}
