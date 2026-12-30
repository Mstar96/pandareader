import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chinese_codec/chinese_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pandareader/books/txt_to_epub.dart';

void main() {
  const sample = '''
第一章 初见

今天天气很好。
他走进图书馆。


第二章 再会

窗外下起了雨。
她合上书，轻声说：「再见」。
''';

  test('解码 UTF-8、GBK 与 UTF-16 BOM', () {
    expect(decodeTxtBytes(Uint8List.fromList(utf8.encode(sample))), sample);

    final gbkBytes = gb18030.encode(sample);
    expect(decodeTxtBytes(Uint8List.fromList(gbkBytes)), sample);

    final units = Uint16List.fromList(sample.codeUnits);
    final utf16Le = Uint8List(2 + units.lengthInBytes);
    utf16Le[0] = 0xFF;
    utf16Le[1] = 0xFE;
    for (var i = 0; i < units.length; i++) {
      utf16Le[2 + i * 2] = units[i] & 0xFF;
      utf16Le[3 + i * 2] = units[i] >> 8;
    }
    expect(decodeTxtBytes(utf16Le), sample);
  });

  test('按中文章节标题切分正文', () {
    final chapters = splitTxtChapters(sample, '测试书');
    expect(chapters.length, 2);
    expect(chapters[0].title, '第一章 初见');
    expect(chapters[0].paragraphs, ['今天天气很好。', '他走进图书馆。']);
    expect(chapters[1].title, '第二章 再会');
    expect(chapters[1].paragraphs.join(''), contains('窗外下起了雨。'));
  });

  test('无章节标题时作为单章处理', () {
    final chapters = splitTxtChapters('只有一段文字。\n\n第二段。', '单章书');
    expect(chapters.length, 1);
    expect(chapters.single.title, '单章书');
    expect(chapters.single.paragraphs, ['只有一段文字。', '第二段。']);
  });

  test('生成的 EPUB 具备完整目录与章节结构', () {
    final bytes = buildEpubFromTxt(
      Uint8List.fromList(utf8.encode(sample)),
      title: '测试小说',
      author: '作者甲',
    );

    final archive = ZipDecoder().decodeBytes(bytes);
    final names = archive.files.map((f) => f.name).toList();
    expect(names.first, 'mimetype');
    expect(utf8.decode(archive.files.first.content as List<int>),
        'application/epub+zip');
    expect(names, contains('META-INF/container.xml'));
    expect(names, contains('OEBPS/content.opf'));
    expect(names, contains('OEBPS/nav.xhtml'));
    expect(names, contains('OEBPS/chapter0000.xhtml'));
    expect(names, contains('OEBPS/chapter0001.xhtml'));

    String read(String name) => utf8.decode(
          archive.files.firstWhere((f) => f.name == name).content as List<int>,
        );
    expect(read('OEBPS/content.opf'), contains('<dc:title>测试小说</dc:title>'));
    expect(read('OEBPS/content.opf'), contains('<dc:creator>作者甲</dc:creator>'));
    expect(read('OEBPS/nav.xhtml'), contains('第一章 初见'));
    expect(read('OEBPS/chapter0001.xhtml'), contains('窗外下起了雨。'));
  });
}
