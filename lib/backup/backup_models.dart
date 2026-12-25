import 'dart:convert';

enum BackupItemState { pending, hashing, uploading, verifying, done, failed, missing }

class BackupItem {
  String sha256;
  final String path;
  final String name;
  final String album;
  final int size;
  final int mtimeMillis;
  final int chunksTotal;

  BackupItemState state;
  int chunksDone;
  String? error;

  /// Copy session this item belongs to. Not persisted: the status list only
  /// shows what this visit to the screen did.
  int session = 0;

  BackupItem({
    required this.sha256,
    required this.path,
    required this.name,
    required this.album,
    required this.size,
    required this.mtimeMillis,
    required this.chunksTotal,
    this.state = BackupItemState.pending,
    this.chunksDone = 0,
    this.error,
  });

  bool get isDone => state == BackupItemState.done;

  bool get isMissing => state == BackupItemState.missing;

  Map<String, Object?> toJson() => {
    'sha256': sha256,
    'path': path,
    'name': name,
    'album': album,
    'size': size,
    'mtime': mtimeMillis,
    'chunks': chunksTotal,
    'state': state.name,
    'done': chunksDone,
    if (error != null) 'error': error,
  };

  static BackupItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final sha = raw['sha256'];
    final path = raw['path'];
    if (sha is! String || path is! String) return null;
    final stateName = raw['state'];
    return BackupItem(
      sha256: sha,
      path: path,
      name: raw['name'] is String ? raw['name'] as String : path.split('/').last,
      album: raw['album'] is String ? raw['album'] as String : '',
      size: raw['size'] is int ? raw['size'] as int : 0,
      mtimeMillis: raw['mtime'] is int ? raw['mtime'] as int : 0,
      chunksTotal: raw['chunks'] is int ? raw['chunks'] as int : 0,
      state: BackupItemState.values.firstWhere(
        (v) => v.name == stateName,
        orElse: () => BackupItemState.pending,
      ),
      chunksDone: raw['done'] is int ? raw['done'] as int : 0,
      error: raw['error'] is String ? raw['error'] as String : null,
    );
  }
}

/// One file that exists in the cloud, as its manifest describes it.
class CloudItem {
  final String sha256;
  final String name;
  final String album;
  final int size;
  final int chunks;
  final DateTime? savedAt;

  const CloudItem({
    required this.sha256,
    required this.name,
    required this.album,
    required this.size,
    required this.chunks,
    this.savedAt,
  });

  static CloudItem? fromManifest(String sha, Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    if (name is! String) return null;
    return CloudItem(
      sha256: raw['sha256'] is String ? raw['sha256'] as String : sha,
      name: name,
      album: raw['album'] is String ? raw['album'] as String : '',
      size: raw['size'] is int ? raw['size'] as int : 0,
      chunks: raw['chunks'] is int ? raw['chunks'] as int : 1,
      savedAt: raw['savedAt'] is String ? DateTime.tryParse(raw['savedAt'] as String) : null,
    );
  }
}

class BackupConfig {
  static const defaultServerUrl = 'https://galeria-webdav.cesarronier.workers.dev/dav';
  static const namespace = 'galeria-maiz';

  bool mobileData;
  bool videos;
  bool newOnly;
  String serverUrl;
  String serverUser;
  String serverPass;
  Set<String> albums;

  /// Albumes de la app (los que se definen con un filtro) marcados para subir.
  Set<String> albumesApp;

  BackupConfig({
    this.mobileData = false,
    this.videos = false,
    this.newOnly = true,
    this.serverUrl = defaultServerUrl,
    this.serverUser = '',
    this.serverPass = '',
    Set<String>? albums,
    Set<String>? albumesApp,
  })  : albums = albums ?? <String>{},
        albumesApp = albumesApp ?? <String>{};

  bool get isServerConfigured => serverUrl.isNotEmpty && serverUser.isNotEmpty && serverPass.isNotEmpty;

  BackupConfig copy() => BackupConfig(
    mobileData: mobileData,
    videos: videos,
    newOnly: newOnly,
    serverUrl: serverUrl,
    serverUser: serverUser,
    serverPass: serverPass,
    albums: {...albums},
    albumesApp: {...albumesApp},
  );

  Map<String, Object?> toJson() => {
    'mobileData': mobileData,
    'videos': videos,
    'newOnly': newOnly,
    'serverUrl': serverUrl,
    'serverUser': serverUser,
    'serverPass': serverPass,
    'albums': albums.toList()..sort(),
    'albumesApp': albumesApp.toList()..sort(),
  };

  static BackupConfig fromJson(Object? raw) {
    final c = BackupConfig();
    if (raw is! Map) return c;
    c.mobileData = raw['mobileData'] == true;
    c.videos = raw['videos'] == true;
    c.newOnly = raw['newOnly'] != false;
    if (raw['serverUrl'] is String && (raw['serverUrl'] as String).isNotEmpty) {
      c.serverUrl = raw['serverUrl'] as String;
    }
    if (raw['serverUser'] is String) c.serverUser = raw['serverUser'] as String;
    if (raw['serverPass'] is String) c.serverPass = raw['serverPass'] as String;
    final albums = raw['albums'];
    if (albums is List) {
      c.albums = albums.whereType<String>().toSet();
    }
    final app = raw['albumesApp'];
    if (app is List) {
      c.albumesApp = app.whereType<String>().toSet();
    }
    return c;
  }

  String encode() => jsonEncode(toJson());
}
