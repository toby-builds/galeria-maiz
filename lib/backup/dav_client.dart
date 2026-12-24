import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class DavException implements Exception {
  final int? statusCode;
  final String message;

  const DavException(this.statusCode, this.message);

  @override
  String toString() => 'DavException($statusCode): $message';
}

/// Minimal WebDAV client for the photo backup endpoint.
///
/// The endpoint is a Cloudflare Worker that proxies a private R2 bucket. The
/// app never holds R2 keys: it only holds the WebDAV credential the user
/// enters on the device, and the Worker is the one talking to R2.
class DavClient {
  final String baseUrl;
  final String user;
  final String pass;
  final Duration timeout;

  const DavClient({
    required this.baseUrl,
    required this.user,
    required this.pass,
    this.timeout = const Duration(seconds: 60),
  });

  Uri _uri(String path) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final clean = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse('$base/$clean');
  }

  Map<String, String> get _headers => {
    'Authorization': 'Basic ${base64Encode(utf8.encode('$user:$pass'))}',
  };

  /// Size of the stored object, or null when it does not exist.
  Future<int?> sizeOf(String path) async {
    final res = await http.head(_uri(path), headers: _headers).timeout(timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw DavException(res.statusCode, 'HEAD $path');
    }
    return res.contentLength;
  }

  Future<void> putBytes(String path, List<int> bytes, {String contentType = 'application/octet-stream'}) async {
    final res = await http
        .put(
          _uri(path),
          headers: {..._headers, 'Content-Type': contentType},
          body: Uint8List.fromList(bytes),
        )
        .timeout(timeout);
    if (res.statusCode != 201 && res.statusCode != 204 && res.statusCode != 200) {
      throw DavException(res.statusCode, 'PUT $path');
    }
  }

  Future<Uint8List?> getBytes(String path) async {
    final res = await http.get(_uri(path), headers: _headers).timeout(timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200 && res.statusCode != 206) {
      throw DavException(res.statusCode, 'GET $path');
    }
    return res.bodyBytes;
  }

  Future<void> delete(String path) async {
    final res = await http.delete(_uri(path), headers: _headers).timeout(timeout);
    if (res.statusCode != 204 && res.statusCode != 404) {
      throw DavException(res.statusCode, 'DELETE $path');
    }
  }

  /// Cheap connectivity and credential check.
  ///
  /// A 404 means the credential was accepted but the probe object is absent,
  /// which is the normal state, so only a 401 (or a transport error) fails.
  Future<bool> ping() async {
    try {
      await sizeOf('galeria-maiz/.ping');
      return true;
    } on DavException catch (e) {
      return e.statusCode != 401;
    } catch (_) {
      return false;
    }
  }
}
