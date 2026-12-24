import 'package:aves/backup/backup_engine.dart';
import 'package:aves/backup/backup_models.dart';
import 'package:aves/theme/icons.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Pantalla para bajar del servidor: lee los manifiestos de la nube y deja
/// elegir qué archivo, o un álbum entero, para bajar y verificar.
class DownloadPage extends StatefulWidget {
  static const routeName = '/download';

  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _result;
  List<CloudItem> _items = const [];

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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bajar del servidor'),
        actions: [
          IconButton(
            key: const Key('download-refresh'),
            icon: const Icon(AIcons.refresh),
            onPressed: _busy ? null : _load,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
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

    final children = <Widget>[];
    if (_result != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(_result!, key: const Key('download-result')),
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
                    child: Text('Bajar el álbum (${albumItems.length})'),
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
    if (album.isEmpty) return 'Sin álbum';
    final parts = album.split('/');
    return parts.length >= 2 ? parts.sublist(parts.length - 2).join('/') : album;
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
      _result = 'Bajando ${item.name}…';
    });
    try {
      final path = await _engine.restoreSha(
        sha: item.sha256,
        name: item.name,
        expectedSize: item.size,
        chunks: item.chunks,
      );
      if (!mounted) return;
      setState(() => _result = '${item.name}: bajada y verificada.\nGuardada en $path');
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

  Future<void> _downloadAlbum(String album) async {
    if (_busy) return;
    final items = _items.where((v) => v.album == album).toList();
    if (items.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AvesDialog(
        title: 'Bajar el álbum',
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
        );
        done++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = 'Resultado: $done bajadas y verificadas, $failed con error, de ${items.length}.'
          '${lastPath != null ? '\nGuardadas en ${lastPath.substring(0, lastPath.lastIndexOf('/'))}' : ''}';
    });
  }
}
