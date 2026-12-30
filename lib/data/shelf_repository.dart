import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../books/txt_to_epub.dart';

const List<String> supportedExtensions = [
  '.txt',
  '.epub',
  '.mobi',
  '.azw',
  '.azw3',
  '.fb2',
  '.fbz',
  '.cbz',
  '.pdf',
];

class ShelfBook {
  const ShelfBook({
    required this.id,
    required this.fileName,
    required this.path,
    required this.title,
    required this.author,
    required this.sourceFormat,
    required this.fileSize,
    required this.addedAt,
    this.progress = 0,
    this.positionJson,
    this.lastReadAt,
  });

  final String id;
  final String fileName;
  final String path;
  final String title;
  final String author;
  final String sourceFormat;
  final int fileSize;
  final DateTime addedAt;
  final double progress;
  final String? positionJson;
  final DateTime? lastReadAt;
}

class ShelfRepository {
  Directory? _booksDir;
  Directory? _metaDirCache;
  Map<String, Map<String, Object?>> _meta = {};
  Map<String, Map<String, Object?>> _progress = {};

  Future<Directory> get booksDir async {
    if (_booksDir != null) return _booksDir!;
    final appDir = await getApplicationDocumentsDirectory();
    _booksDir = Directory('${appDir.path}${Platform.pathSeparator}books')
      ..createSync(recursive: true);
    return _booksDir!;
  }

  Future<Directory> get _metaDir async {
    final dir = _metaDirCache;
    if (dir != null) return dir;
    final appDir = await getApplicationDocumentsDirectory();
    final created = Directory('${appDir.path}${Platform.pathSeparator}.shelf')
      ..createSync(recursive: true);
    _metaDirCache = created;
    return created;
  }

  Future<void> _loadIndexes() async {
    final dir = await _metaDir;
    try {
      final decoded = jsonDecode(
        await File('${dir.path}${Platform.pathSeparator}meta.json').readAsString(),
      );
      if (decoded is Map<String, dynamic>) {
        _meta = decoded.map(
          (key, value) => MapEntry(key, value as Map<String, Object?>),
        );
      }
    } catch (_) {
      _meta = {};
    }
    try {
      final decoded = jsonDecode(
        await File('${dir.path}${Platform.pathSeparator}progress.json')
            .readAsString(),
      );
      if (decoded is Map<String, dynamic>) {
        _progress = decoded.map(
          (key, value) => MapEntry(key, value as Map<String, Object?>),
        );
      }
    } catch (_) {
      _progress = {};
    }
  }

  Future<void> _saveIndexes() async {
    final dir = await _metaDir;
    await Future.wait([
      File('${dir.path}${Platform.pathSeparator}meta.json')
          .writeAsString(jsonEncode(_meta)),
      File('${dir.path}${Platform.pathSeparator}progress.json')
          .writeAsString(jsonEncode(_progress)),
    ]);
  }

  Future<List<ShelfBook>> loadBooks() async {
    await _loadIndexes();
    final books = await booksDir;
    final files = books
        .listSync()
        .whereType<File>()
        .where((f) => supportedExtensions.contains(_extension(f.path).toLowerCase()))
        .toList();

    final result = <ShelfBook>[];
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final stat = file.statSync();
      final info = _meta[name] ?? const <String, Object?>{};
      final saved = _progress[name];
      final double progress = (saved?['progress'] as num?)?.toDouble() ?? 0;
      final String? position = saved?['position'] as String?;
      final DateTime? lastReadAt = DateTime.tryParse(
        (saved?['lastReadAt'] as String?) ?? '',
      );

      result.add(
        ShelfBook(
          id: name,
          fileName: name,
          path: file.path,
          title: (info['title'] as String?)?.trim().isNotEmpty == true
              ? info['title']! as String
              : _stripExtension(name),
          author: (info['author'] as String?) ?? '',
          sourceFormat: ((info['sourceFormat'] as String?) ??
                  _extension(name).replaceFirst('.', '').toUpperCase())
              .toUpperCase(),
          fileSize: stat.size,
          addedAt: DateTime.tryParse((info['addedAt'] as String?) ?? '') ??
              stat.changed,
          progress: progress,
          positionJson: position,
          lastReadAt: lastReadAt,
        ),
      );
    }

    result.sort(
      (a, b) => (b.lastReadAt ?? b.addedAt).compareTo(a.lastReadAt ?? a.addedAt),
    );
    return result;
  }

  Future<ShelfBook> importFile(String sourcePath) async {
    await _loadIndexes();
    final books = await booksDir;
    final sourceFile = File(sourcePath);
    if (!sourceFile.existsSync()) {
      throw const FormatException('文件不存在');
    }
    final sourceName = sourceFile.uri.pathSegments.last;
    final ext = _extension(sourceName).toLowerCase();
    if (!supportedExtensions.contains(ext)) {
      throw const FormatException('不支持的格式，仅支持 TXT / EPUB / MOBI / AZW3 / FB2 / CBZ / PDF');
    }

    final baseTitle = _stripExtension(sourceName);
    String targetName;
    String sourceFormat = ext.replaceFirst('.', '').toUpperCase();

    if (ext == '.txt') {
      targetName = _uniqueName(books, '$baseTitle.epub');
      await writeTxtAsEpub(sourcePath, '${books.path}${Platform.pathSeparator}$targetName',
          title: baseTitle);
      sourceFormat = 'TXT';
    } else {
      targetName = _uniqueName(books, sourceName);
      await sourceFile.copy('${books.path}${Platform.pathSeparator}$targetName');
    }

    _meta[targetName] = {
      'title': baseTitle,
      'author': '',
      'sourceFormat': sourceFormat,
      'addedAt': DateTime.now().toIso8601String(),
    };
    await _saveIndexes();

    final stat = File('${books.path}${Platform.pathSeparator}$targetName').statSync();
    return ShelfBook(
      id: targetName,
      fileName: targetName,
      path: '${books.path}${Platform.pathSeparator}$targetName',
      title: baseTitle,
      author: '',
      sourceFormat: sourceFormat,
      fileSize: stat.size,
      addedAt: DateTime.now(),
    );
  }

  Future<void> updateMeta({
    required String fileName,
    String? title,
    String? author,
  }) async {
    await _loadIndexes();
    final entry = Map<String, Object?>.from(_meta[fileName] ?? {});
    if (title != null && title.trim().isNotEmpty) entry['title'] = title.trim();
    if (author != null && author.trim().isNotEmpty) entry['author'] = author.trim();
    _meta[fileName] = entry;
    await _saveIndexes();
  }

  Future<void> saveProgress({
    required String fileName,
    required String positionJson,
    required double progress,
  }) async {
    await _loadIndexes();
    _progress[fileName] = {
      'position': positionJson,
      'progress': progress.clamp(0.0, 1.0),
      'lastReadAt': DateTime.now().toIso8601String(),
    };
    await _saveIndexes();
  }

  Future<void> deleteBook(ShelfBook book) async {
    await _loadIndexes();
    try {
      File(book.path).deleteSync();
    } catch (_) {}
    _meta.remove(book.fileName);
    _progress.remove(book.fileName);
    await _saveIndexes();
  }

  String _uniqueName(Directory dir, String desired) {
    final dot = desired.lastIndexOf('.');
    final stem = dot > 0 ? desired.substring(0, dot) : desired;
    final ext = dot > 0 ? desired.substring(dot) : '';
    var candidate = desired;
    var index = 2;
    while (File('${dir.path}${Platform.pathSeparator}$candidate').existsSync()) {
      candidate = '$stem ($index)$ext';
      index++;
    }
    return candidate;
  }
}

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot);
}

String _stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? name : name.substring(0, dot);
}
