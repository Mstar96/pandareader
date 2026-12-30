import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import 'data/shelf_repository.dart';
import 'reader/reader_screen.dart';
import 'settings/reader_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PandaReaderApp());
}

class PandaReaderApp extends StatelessWidget {
  const PandaReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PandaReader · 熊猫阅读',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const BookshelfPage(),
    );
  }
}

class BookshelfPage extends StatefulWidget {
  const BookshelfPage({super.key});

  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage> {
  final ShelfRepository _repository = ShelfRepository();
  ReaderSettings _settings = ReaderSettings();
  List<ShelfBook> _books = [];
  bool _loading = true;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    _settings = await ReaderSettings.load();
    await _refresh();
  }

  Future<void> _refresh() async {
    try {
      final books = await _repository.loadBooks();
      if (!mounted) return;
      setState(() {
        _books = books;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
      });
      _showMessage('读取书架失败：$e');
    }
  }

  Future<void> _importBooks() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'txt', 'epub', 'mobi', 'azw', 'azw3', 'fb2', 'fbz', 'cbz', 'pdf',
      ],
      dialogTitle: '选择本地电子书或漫画',
    );
    if (files.isEmpty) return;

    setState(() => _importing = true);
    var imported = 0;
    final failures = <String>[];
    for (final file in files) {
      final path = file.path;
      if (path == null) continue;
      try {
        await _repository.importFile(path);
        imported++;
      } catch (e) {
        failures.add('${file.name}: $e');
      }
    }
    if (!mounted) return;
    setState(() => _importing = false);
    await _refresh();
    if (!mounted) return;
    if (imported > 0) {
      _showMessage('已导入 $imported 本书');
    }
    if (failures.isNotEmpty) {
      _showMessage('部分文件导入失败：${failures.first}');
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openBook(ShelfBook book) async {
    final settings = _settings;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          book: book,
          settings: settings,
          repository: _repository,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _confirmDelete(ShelfBook book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除书籍'),
        content: Text('确定从书架移除《${book.title}》吗？本地文件将被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              '删除',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _repository.deleteBook(book);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final crossAxisCount = width >= 1100 ? 5 : width >= 720 ? 4 : 2;

    return Scaffold(
      backgroundColor: const Color(0xFF141414),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141414),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '熊猫阅读',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            Text(
              '本地书架 · 眼动翻页',
              style: TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ),
        actions: [
          if (_importing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            TextButton.icon(
              onPressed: _importBooks,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('导入书籍'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.tealAccent,
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _books.isEmpty
              ? _buildEmptyState()
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      mainAxisSpacing: 20,
                      crossAxisSpacing: 16,
                      childAspectRatio: 0.62,
                    ),
                    itemCount: _books.length,
                    itemBuilder: (context, index) =>
                        _buildBookCard(_books[index]),
                  ),
                ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: const Color(0xFF232323),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(
                Icons.menu_book_rounded,
                size: 44,
                color: Colors.tealAccent,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              '书架还是空的',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              '导入本地 TXT / EPUB / MOBI / AZW3 / FB2 / CBZ / PDF\n支持上下或左右视线翻页',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.white54, height: 1.6),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _importBooks,
              icon: const Icon(Icons.add_rounded),
              label: const Text('导入本地书籍'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBookCard(ShelfBook book) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: GestureDetector(
            onTap: () => _openBook(book),
            onLongPress: () => _confirmDelete(book),
            child: Stack(
              children: [
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _buildPlaceholderCover(book),
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      book.sourceFormat,
                      style: const TextStyle(fontSize: 9, color: Colors.white70),
                    ),
                  ),
                ),
                if (book.progress > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: book.progress.clamp(0.0, 1.0),
                      minHeight: 3,
                      backgroundColor: Colors.black26,
                      color: Colors.tealAccent,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          book.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              child: Text(
                book.author.isEmpty ? '本地导入' : book.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ),
            Text(
              '${(book.progress * 100).round()}%',
              style: const TextStyle(fontSize: 10, color: Colors.tealAccent),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPlaceholderCover(ShelfBook book) {
    final seed = book.title.codeUnits.fold<int>(0, (a, b) => a + b);
    final colors = [
      const Color(0xFF3A4D5C),
      const Color(0xFF5C4A3A),
      const Color(0xFF3E5A48),
      const Color(0xFF51435C),
      const Color(0xFF5C4349),
    ];
    final base = colors[seed % colors.length];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [base, Color.lerp(base, Colors.black, 0.35)!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          const Icon(Icons.auto_stories_rounded,
              size: 18, color: Colors.white54),
          const SizedBox(height: 12),
          Text(
            book.title,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              height: 1.4,
            ),
          ),
          const Spacer(),
          Text(
            book.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}
