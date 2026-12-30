import 'dart:io';

import 'package:flutter/services.dart';

/// 在本地回环地址提供 foliate-js 静态资源与书籍文件，
/// 让 WebView 可以用标准 ES Module / fetch / Web Worker 加载它们。
class FoliateAssetServer {
  HttpServer? _server;
  final Map<String, String> _bookPaths = {};
  int _nextBookId = 0;

  String get baseUrl => 'http://127.0.0.1:${_server!.port}';

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle);
  }

  String registerBook(String path, String displayName) {
    final id = 'b${_nextBookId++}';
    _bookPaths[id] = path;
    return '$baseUrl/book/$id/${Uri.encodeComponent(displayName)}';
  }

  void unregisterBook(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.length < 3) return;
    if (uri.pathSegments[0] == 'book') {
      _bookPaths.remove(uri.pathSegments[1]);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final segments = request.uri.pathSegments;
      if (segments.isEmpty || segments.first == 'index.html') {
        await _sendAsset(request, 'assets/foliate/index.html');
        return;
      }
      if (segments.first == 'book' && segments.length >= 3) {
        final path = _bookPaths[segments[1]];
        if (path != null && File(path).existsSync()) {
          final bytes = await File(path).readAsBytes();
          request.response.headers.contentType = ContentType.binary;
          request.response.headers.set('Cache-Control', 'no-store');
          request.response.add(bytes);
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final assetPath = 'assets/foliate/${segments.join('/')}';
      await _sendAsset(request, assetPath);
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _sendAsset(HttpRequest request, String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      request.response.headers.contentType = _mimeOf(assetPath);
      request.response.headers.set('Cache-Control', 'public, max-age=3600');
      request.response.add(bytes);
    } catch (_) {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  }

  ContentType _mimeOf(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.html')) return ContentType('text', 'html', charset: 'utf-8');
    if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
      return ContentType('application', 'javascript', charset: 'utf-8');
    }
    if (lower.endsWith('.css')) return ContentType('text', 'css', charset: 'utf-8');
    if (lower.endsWith('.json')) return ContentType('application', 'json', charset: 'utf-8');
    if (lower.endsWith('.bcmap')) return ContentType('application', 'octet-stream');
    if (lower.endsWith('.png')) return ContentType('image', 'png');
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return ContentType('image', 'jpeg');
    }
    if (lower.endsWith('.svg')) return ContentType('image', 'svg+xml');
    if (lower.endsWith('.woff2')) return ContentType('font', 'woff2');
    if (lower.endsWith('.woff')) return ContentType('font', 'woff');
    if (lower.endsWith('.ttf')) return ContentType('font', 'ttf');
    return ContentType('application', 'octet-stream');
  }

  Future<void> dispose() async {
    await _server?.close(force: true);
    _server = null;
    _bookPaths.clear();
  }
}
