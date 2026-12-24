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
  ///
  /// Some proxies drop the `Content-Length` header of a HEAD response, so when
  /// it comes back empty or zero the size is read from a PROPFIND answer
  /// instead, which carries the same number in the body.
  Future<int?> sizeOf(String path) async {
    final res = await http.head(_uri(path), headers: _headers).timeout(timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw DavException(res.statusCode, 'HEAD $path');
    }
    final length = res.contentLength;
    if (length != null && length > 0) return length;
    final propSize = await propfindSize(path);
    return propSize ?? length;
  }

  /// Size reported by a PROPFIND (Depth 0) answer, or null when the object is
  /// not there. Used when a HEAD answer carries no usable length.
  Future<int?> propfindSize(String path) async {
    final request = http.Request('PROPFIND', _uri(path));
    request.headers.addAll({..._headers, 'Depth': '0'});
    final streamed = await request.send().timeout(timeout);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 207 && res.statusCode != 200) {
      throw DavException(res.statusCode, 'PROPFIND $path');
    }
    final match = RegExp(r'<d:getcontentlength>(\d+)</d:getcontentlength>').firstMatch(res.body) ??
        RegExp(r'<getcontentlength>(\d+)</getcontentlength>').firstMatch(res.body);
    return match != null ? int.tryParse(match.group(1)!) : null;
  }

  Future<int> putBytes(String path, List<int> bytes, {String contentType = 'application/octet-stream'}) async {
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
    return res.statusCode;
  }

  /// Same upload, sent as a stream instead of a single buffer. Used as a
  /// second path when the first one does not leave the object in the store.
  Future<int> putStream(String path, List<int> bytes, {String contentType = 'application/octet-stream'}) async {
    final request = http.Request('PUT', _uri(path));
    request.headers.addAll({..._headers, 'Content-Type': contentType});
    request.bodyBytes = Uint8List.fromList(bytes);
    final streamed = await request.send().timeout(timeout);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode != 201 && res.statusCode != 204 && res.statusCode != 200) {
      throw DavException(res.statusCode, 'PUT(stream) $path');
    }
    return res.statusCode;
  }

  Future<Uint8List?> getBytes(String path) async {
    final res = await http.get(_uri(path), headers: _headers).timeout(timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200 && res.statusCode != 206) {
      throw DavException(res.statusCode, 'GET $path');
    }
    return res.bodyBytes;
  }

  /// Lists the file names inside a collection (PROPFIND Depth 1).
  Future<List<String>> listFiles(String path) async {
    final request = http.Request('PROPFIND', _uri(path));
    request.headers.addAll({..._headers, 'Depth': '1'});
    final streamed = await request.send().timeout(timeout);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode == 404) return const [];
    if (res.statusCode != 207 && res.statusCode != 200) {
      throw DavException(res.statusCode, 'PROPFIND $path');
    }
    final hrefs = RegExp(r'<d:href>([^<]+)</d:href>').allMatches(res.body).map((m) => m.group(1)!).toList();
    final names = <String>[];
    for (final href in hrefs) {
      final decoded = Uri.decodeFull(href);
      if (decoded.endsWith('/')) continue;
      names.add(decoded.split('/').last);
    }
    return names;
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
