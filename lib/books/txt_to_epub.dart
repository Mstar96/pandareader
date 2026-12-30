import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chinese_codec/chinese_codec.dart';

class TxtChapter {
  const TxtChapter({required this.title, required this.paragraphs});

  final String title;
  final List<String> paragraphs;
}

/// 将常见编码的 TXT 小说解码为 UTF-8 文本。
/// 支持 UTF-8 / UTF-16 BOM、GB18030(GBK/GB2312)、Big5。
String decodeTxtBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes.sublist(2), Endian.little);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes.sublist(2), Endian.big);
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    // 中文 TXT 下载站常见 GBK/GB18030 与繁体 Big5
    try {
      return gb18030.decode(bytes);
    } on FormatException {
      try {
        return big5.decode(bytes);
      } on FormatException {
        return utf8.decode(bytes, allowMalformed: true);
      }
    }
  }
}

final RegExp _chapterHeading = RegExp(
  r'^\s*('
  r'第[零〇一二三四五六七八九十百千万两\d]+[章节回卷集部篇折][^\n]{0,60}'
  r'|[序楔尾后番外][章言记记曲]?[^\n]{0,60}'
  r'|Chapter\s+\d+[^\n]{0,60}'
  r'|CHAPTER\s+\d+[^\n]{0,60}'
  r')\s*$',
);

/// 按常见网文章节标题切分，未识别到章节时作为单章处理。
List<TxtChapter> splitTxtChapters(String rawText, String fallbackTitle) {
  final text = rawText
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u0000', '')
      .trim();
  if (text.isEmpty) {
    return [TxtChapter(title: fallbackTitle, paragraphs: const [])];
  }

  final lines = text.split('\n');
  final chapters = <TxtChapter>[];
  String? currentTitle;
  final currentParagraphs = <String>[];

  void flush() {
    final cleaned = _cleanParagraphs(currentParagraphs);
    if (cleaned.isNotEmpty || currentTitle != null) {
      chapters.add(
        TxtChapter(
          title: (currentTitle ?? fallbackTitle).trim(),
          paragraphs: cleaned,
        ),
      );
    }
    currentParagraphs.clear();
  }

  for (final line in lines) {
    final trimmed = line.trim();
    final isHeading = trimmed.isNotEmpty &&
        trimmed.length <= 70 &&
        _chapterHeading.hasMatch(trimmed);
    if (isHeading) {
      flush();
      currentTitle = trimmed;
      continue;
    }
    if (trimmed.isEmpty) continue;
    currentParagraphs.add(trimmed);
  }
  flush();

  if (chapters.isEmpty) {
    return [TxtChapter(title: fallbackTitle, paragraphs: const [])];
  }
  return chapters;
}

List<String> _cleanParagraphs(List<String> paragraphs) =>
    paragraphs.where((p) => p.isNotEmpty).toList();

String _decodeUtf16(List<int> bytes, Endian endian) {
  final length = bytes.length - bytes.length % 2;
  final units = <int>[];
  for (var i = 0; i < length; i += 2) {
    units.add(endian == Endian.little
        ? bytes[i] | (bytes[i + 1] << 8)
        : (bytes[i] << 8) | bytes[i + 1]);
  }
  return String.fromCharCodes(units);
}

String escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// 把 TXT 章节打包成最小 EPUB 3，交给 Galley 原生排版渲染。
Uint8List buildEpubFromTxt(
  Uint8List bytes, {
  required String title,
  String? author,
}) {
  final bookTitle = title.trim().isEmpty ? '未命名书籍' : title.trim();
  final chapters = splitTxtChapters(decodeTxtBytes(bytes), bookTitle);

  final archive = Archive();
  void addFile(String name, String content, {bool compress = true}) {
    final data = utf8.encode(content);
    final file = ArchiveFile(name, data.length, data);
    file.compress = compress;
    archive.addFile(file);
  }

  // EPUB 规范：mimetype 必须是第一个且未压缩的条目
  addFile('mimetype', 'application/epub+zip', compress: false);
  addFile(
    'META-INF/container.xml',
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
    '  <rootfiles>\n'
    '    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>\n'
    '  </rootfiles>\n'
    '</container>',
  );

  final manifest = <String>[];
  final spine = <String>[];
  final navItems = <String>[];

  for (var i = 0; i < chapters.length; i++) {
    final chapter = chapters[i];
    final fileName = 'chapter${i.toString().padLeft(4, '0')}.xhtml';
    final id = 'ch$i';
    manifest.add(
      '<item id="$id" href="$fileName" media-type="application/xhtml+xml"/>',
    );
    spine.add('<itemref idref="$id"/>');
    navItems.add(
      '<li><a href="$fileName">${escapeXml(chapter.title)}</a></li>',
    );

    final body = StringBuffer()
      ..writeln('<h1>${escapeXml(chapter.title)}</h1>');
    for (final paragraph in chapter.paragraphs) {
      if (paragraph.isEmpty) continue;
      body.writeln('<p>${escapeXml(paragraph)}</p>');
    }

    addFile(
      'OEBPS/$fileName',
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<!DOCTYPE html>\n'
      '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">\n'
      '<head>\n'
      '  <meta charset="utf-8"/>\n'
      '  <title>${escapeXml(chapter.title)}</title>\n'
      '  <style type="text/css">\n'
      '    body { font-family: serif; line-height: 1.75; margin: 0; }\n'
      '    h1 { font-size: 1.35em; text-align: center; margin: 0.6em 0 1.2em; }\n'
      '    p { text-indent: 2em; margin: 0 0 0.45em; }\n'
      '  </style>\n'
      '</head>\n'
      '<body>\n$body</body>\n'
      '</html>',
    );
  }

  manifest.add(
    '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
  );
  addFile(
    'OEBPS/nav.xhtml',
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">\n'
    '<head><meta charset="utf-8"/><title>目录</title></head>\n'
    '<body><nav epub:type="toc" id="toc"><h1>目录</h1><ol>\n'
    '${navItems.join('\n')}\n'
    '</ol></nav></body>\n'
    '</html>',
  );

  final uid = 'pr-${DateTime.now().microsecondsSinceEpoch}';
  final modified = DateTime.now().toUtc().toIso8601String();
  addFile(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
    'unique-identifier="bookid" xml:lang="zh-CN">\n'
    '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
    '    <dc:identifier id="bookid">urn:uuid:$uid</dc:identifier>\n'
    '    <dc:title>${escapeXml(bookTitle)}</dc:title>\n'
    '    ${author == null || author.trim().isEmpty ? '' : '<dc:creator>${escapeXml(author.trim())}</dc:creator>'}\n'
    '    <dc:language>zh-CN</dc:language>\n'
    '    <meta property="dcterms:modified">$modified</meta>\n'
    '  </metadata>\n'
    '  <manifest>\n    ${manifest.join('\n    ')}\n  </manifest>\n'
    '  <spine>\n    ${spine.join('\n    ')}\n  </spine>\n'
    '</package>',
  );

  return Uint8List.fromList(ZipEncoder().encode(archive) ?? const []);
}

/// 将本地 TXT 文件转换为 EPUB 并写入 [targetPath]。
Future<void> writeTxtAsEpub(
  String sourcePath,
  String targetPath, {
  required String title,
  String? author,
}) async {
  final bytes = await File(sourcePath).readAsBytes();
  final epub = buildEpubFromTxt(bytes, title: title, author: author);
  await File(targetPath).writeAsBytes(epub, flush: true);
}
