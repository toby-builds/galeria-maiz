import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aves/backup/backup_models.dart';
import 'package:aves/backup/dav_client.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Error meant to be shown to the user as it is, without exception noise.
class BackupFailure implements Exception {
  final String message;

  const BackupFailure(this.message);

  @override
  String toString() => message;
}

/// A file the gallery offers to the backup, decoupled from the app's entry
/// model so the engine stays testable on its own.
class BackupCandidate {
  final String path;
  final String name;
  final String album;
  final int size;
  final int mtimeMillis;

  const BackupCandidate({
    required this.path,
    required this.name,
    required this.album,
    required this.size,
    required this.mtimeMillis,
  });
}

/// Photo backup engine.
///
/// Identity is the SHA-256 of the file content, never its name or date.
/// Each file is stored as a set of chunk objects under its hash, so an
/// interrupted upload resumes chunk by chunk, and a manifest object in the
/// cloud is the record of what has been backed up (the bucket is never listed
/// to decide what exists).
class BackupEngine extends ChangeNotifier {
  static final BackupEngine instance = BackupEngine._();

  BackupEngine._();

  static const chunkSize = 4 * 1024 * 1024;
  static const _configKey = 'galeria_maiz_backup_config';
  static const _queueKey = 'galeria_maiz_backup_queue';

  BackupConfig config = BackupConfig();
  final List<BackupItem> items = [];
  bool running = false;
  int session = 0;
  String? lastMessage;
  int? _lastRunMillis;

  int? get lastRunMillis => _lastRunMillis;

  DavClient? get client {
    if (!config.isServerConfigured) return null;
    return DavClient(baseUrl: config.serverUrl, user: config.serverUser, pass: config.serverPass);
  }

  /// Starts a fresh copy session: the status list shows only what happens
  /// from now on, while unfinished uploads stay in the queue underneath.
  void startSession() {
    session++;
    notifyListeners();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_configKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        config = BackupConfig.fromJson(jsonDecode(raw));
      } catch (e) {
        debugPrint('backup: failed to read config: $e');
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawQueue = prefs.getString(_queueKey);
      if (rawQueue != null && rawQueue.isNotEmpty) {
        final decoded = jsonDecode(rawQueue);
        if (decoded is List) {
          items
            ..clear()
            ..addAll(decoded.map(BackupItem.fromJson).nonNulls);
        }
      }
    } catch (e) {
      debugPrint('backup: failed to read queue: $e');
    }
    notifyListeners();
  }

  Future<void> saveConfig() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_configKey, config.encode());
    notifyListeners();
  }

  Future<void> saveQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_queueKey, jsonEncode(items.map((v) => v.toJson()).toList()));
    } catch (e) {
      debugPrint('backup: failed to save queue: $e');
    }
  }

  bool isKnown(String path, int mtimeMillis) =>
      items.any((v) => v.path == path && v.mtimeMillis == mtimeMillis);

  int get doneCount => items.where((v) => v.isDone).length;

  /// Adds candidates to the queue. Files already queued (same path and
  /// modification time) are skipped, as are files older than the last run
  /// when the "only new photos" switch is on.
  Future<int> enqueue(List<BackupCandidate> candidates) async {
    final cutoff = _lastRunMillis;
    var added = 0;
    for (final c in candidates) {
      if (isKnown(c.path, c.mtimeMillis)) continue;
      if (config.newOnly && cutoff != null && c.mtimeMillis <= cutoff) continue;
      final item = BackupItem(
          sha256: '',
          path: c.path,
          name: c.name,
          album: c.album,
          size: c.size,
          mtimeMillis: c.mtimeMillis,
          chunksTotal: c.size == 0 ? 0 : ((c.size + chunkSize - 1) ~/ chunkSize),
        )
        ..session = session;
      items.add(item);
      added++;
    }
    if (added > 0) {
      await saveQueue();
      notifyListeners();
    }
    return added;
  }

  Future<void> clearFinished() async {
    items.removeWhere((v) => v.isDone);
    await saveQueue();
    notifyListeners();
  }

  /// Uploads every pending item, verifying each one after the upload.
  Future<void> run() async {
    if (running) return;
    final dav = client;
    if (dav == null) {
      lastMessage = 'Falta configurar el servidor.';
      notifyListeners();
      return;
    }
    running = true;
    lastMessage = null;
    notifyListeners();
    try {
      if (!config.mobileData && !await _onWifi()) {
        lastMessage = 'Sin wifi: la copia espera (los datos móviles están apagados).';
        return;
      }
      for (final item in items.where((v) => !v.isDone && !v.isMissing)) {
        await _uploadItem(dav, item);
      }
      _lastRunMillis = DateTime.now().millisecondsSinceEpoch;
      lastMessage = 'Copia terminada: ${items.where((v) => v.isDone).length} archivo(s) en la nube.';
    } catch (e) {
      lastMessage = 'Error: $e';
    } finally {
      running = false;
      await saveQueue();
      notifyListeners();
    }
  }

  Future<void> _uploadItem(DavClient dav, BackupItem item) async {
    try {
      final file = File(item.path);
      if (!await file.exists()) {
        // Gone from the phone: not a failure, just nothing to copy.
        item.state = BackupItemState.missing;
        item.error = 'El archivo ya no está en el teléfono';
        return;
      }
      item.state = BackupItemState.hashing;
      item.error = null;
      notifyListeners();

      // The size the phone's index reports can differ from the file on disk,
      // so the transfer is always measured on the file itself.
      final fileLength = await file.length();
      if (fileLength == 0) {
        throw const DavException(null, 'el archivo está vacío');
      }
      final total = (fileLength + chunkSize - 1) ~/ chunkSize;

      final sha = await _hashFile(file);
      item.sha256 = sha;
      item.state = BackupItemState.uploading;
      notifyListeners();

      for (var i = 0; i < total; i++) {
        final key = _chunkKey(sha, i);
        final expected = _chunkLength(fileLength, i);
        var stored = await dav.propfindSize(key);
        if (stored != expected) {
          final bytes = await _readChunk(file, i, expected);
          final status = await dav.putBytes(key, bytes);
          stored = await dav.propfindSize(key);
          if (stored != expected) {
            // Second attempt, through a different HTTP path.
            final status2 = await dav.putStream(key, bytes);
            stored = await dav.propfindSize(key);
            if (stored != expected) {
              throw DavException(
                null,
                'trozo ${i + 1} de $total: envié ${bytes.length} bytes, el servidor respondió '
                '$status y $status2, y en la nube ${stored == null ? 'no hay nada' : 'hay $stored'} '
                'de $expected esperados ($key)',
              );
            }
          }
        }
        item.chunksDone = i + 1;
        notifyListeners();
      }

      item.state = BackupItemState.verifying;
      notifyListeners();
      var sum = 0;
      for (var i = 0; i < total; i++) {
        final size = await dav.propfindSize(_chunkKey(sha, i));
        final expected = _chunkLength(fileLength, i);
        if (size != expected) {
          throw DavException(
            null,
            'trozo ${i + 1} de $total al verificar: esperaba $expected y '
            '${size == null ? 'no existe' : 'hay $size'}',
          );
        }
        sum += size ?? 0;
      }
      if (sum != fileLength) {
        throw DavException(null, 'el tamaño en la nube no coincide: $sum de $fileLength');
      }

      final manifest = jsonEncode({
        'sha256': sha,
        'name': item.name,
        'size': fileLength,
        'mtime': item.mtimeMillis,
        'album': item.album,
        'chunks': total,
        'chunkSize': chunkSize,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await dav.putBytes(
        _manifestKey(sha),
        utf8.encode(manifest),
        contentType: 'application/json',
      );

      item.state = BackupItemState.done;
      item.chunksDone = total;
    } catch (e) {
      item.state = BackupItemState.failed;
      item.error = e is BackupFailure ? e.message : _plainError(e);
    } finally {
      await saveQueue();
      notifyListeners();
    }
  }

  /// Downloads one backed up file, verifies its content hash and writes it
  /// under the app's own folder. Returns the written path.
  Future<String> restoreItem(BackupItem item) async {
    final dav = client;
    if (dav == null) throw const BackupFailure('Falta configurar el servidor.');
    if (item.sha256.isEmpty) {
      throw BackupFailure('${item.name}: todavía no tiene huella guardada, no se puede verificar.');
    }

    final manifestBytes = await dav.getBytes(_manifestKey(item.sha256));
    if (manifestBytes == null) {
      throw BackupFailure('${item.name} no está en la nube: no se encontró su manifiesto.');
    }
    final manifest = jsonDecode(utf8.decode(manifestBytes)) as Map<String, Object?>;
    final sha = manifest['sha256'] as String? ?? item.sha256;
    final chunks = manifest['chunks'] as int? ?? 1;
    final name = manifest['name'] as String? ?? item.name;
    final expectedSize = manifest['size'] as int? ?? item.size;

    final builder = BytesBuilder(copy: false);
    for (var i = 0; i < chunks; i++) {
      final bytes = await dav.getBytes(_chunkKey(sha, i));
      if (bytes == null) {
        throw BackupFailure('$name: falta el trozo ${i + 1} de $chunks en la nube.');
      }
      builder.add(bytes);
    }
    final data = builder.takeBytes();
    if (data.length != expectedSize) {
      throw BackupFailure('$name: bajaron ${data.length} bytes y la nube dice $expectedSize.');
    }
    final digest = sha256.convert(data).toString();
    if (digest != sha) {
      throw BackupFailure('$name: la huella de lo bajado no coincide con la guardada.');
    }

    final outDir = Directory('${Directory.systemTemp.path}/Galeria Maiz');
    await outDir.create(recursive: true);
    final out = File('${outDir.path}/$name');
    await out.writeAsBytes(data, flush: true);
    lastMessage = 'Bajada y verificada: ${out.path}';
    notifyListeners();
    return out.path;
  }

  /// Removes exception class noise from a message meant for the screen.
  static String _plainError(Object e) {
    final text = e.toString();
    final marker = text.indexOf('): ');
    return marker >= 0 ? text.substring(marker + 3) : text;
  }

  String _chunkKey(String sha, int index) =>
      '${BackupConfig.namespace}/blobs/$sha/${index.toString().padLeft(5, '0')}';

  String _manifestKey(String sha) => '${BackupConfig.namespace}/manifiestos/$sha.json';

  int _chunkLength(int total, int index) {
    final start = index * chunkSize;
    final remaining = total - start;
    return remaining < chunkSize ? remaining : chunkSize;
  }

  Future<String> _hashFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<List<int>> _readChunk(File file, int index, int length) async {
    final raf = await file.open();
    try {
      await raf.setPosition(index * chunkSize);
      return await raf.read(length);
    } finally {
      await raf.close();
    }
  }

  Future<bool> _onWifi() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      return interfaces.any((v) => v.name.startsWith('wlan'));
    } catch (_) {
      return true;
    }
  }
}
