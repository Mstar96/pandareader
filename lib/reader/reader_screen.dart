import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../data/shelf_repository.dart';
import '../gaze/gaze_controller.dart';
import '../gaze/gaze_fsm.dart';
import '../settings/paper_themes.dart';
import '../settings/reader_settings.dart';
import '../widgets/gaze_hud_bar.dart';
import '../widgets/gaze_settings_sheet.dart';
import 'foliate_asset_server.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.book,
    required this.settings,
    required this.repository,
  });

  final ShelfBook book;
  final ReaderSettings settings;
  final ShelfRepository repository;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  final FoliateAssetServer _server = FoliateAssetServer();
  InAppWebViewController? _web;
  late final GazeController _gaze;
  late final GazeDirection _direction;

  bool _showBars = false;
  bool _gazeEnabled = true;
  bool _bridgeReady = false;
  bool _isFixedLayout = false;
  String _bookDir = 'ltr';
  String? _error;
  int _turnCount = 0;
  double _progress = 0;
  String? _chapterTitle;
  String? _latestPositionJson;
  List<Map<String, String>> _toc = [];
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _direction = widget.settings.directionFor(widget.book.fileName);
    _gaze = GazeController(
      settings: widget.settings,
      directionOverride: _direction,
      onTriggerTurnPage: _handleGazeTurnPage,
    );
    _startServer();
  }

  Future<void> _startServer() async {
    try {
      await _server.start();
      _gaze.initialize();
    } catch (e) {
      if (mounted) setState(() => _error = '启动本地阅读服务失败：$e');
    }
  }

  String get _readingDir => switch (_direction) {
    GazeDirection.rightToLeft => 'rtl',
    GazeDirection.leftToRight => 'ltr',
    _ => _bookDir,
  };

  Map<String, Object?> _appearance() {
    final s = widget.settings;
    final paper = s.paperTheme.colors;
    String hex(int argb) =>
        '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final fontFamily = s.contentFont == ContentFont.serif
        ? _serifFontFamily()
        : _sansFontFamily();
    return {
      'background': hex(paper.background),
      'text': hex(paper.text),
      'link': hex(paper.link),
      'fontSize': s.fontSize,
      'lineHeight': s.lineHeight,
      'paragraphSpacing': s.paragraphSpacing,
      'textIndent': s.textIndent,
      'fontFamily': fontFamily,
      'flow': s.pageMode == PageMode.scroll ? 'scrolled' : 'paginated',
    };
  }

  static String _serifFontFamily() {
    if (kIsWeb) return 'serif';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'Songti SC',
      TargetPlatform.android => 'Noto Serif CJK SC',
      TargetPlatform.windows => 'SimSun',
      _ => 'serif',
    };
  }

  static String _sansFontFamily() {
    if (kIsWeb) return 'sans-serif';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'PingFang SC',
      TargetPlatform.android => 'Noto Sans CJK SC',
      TargetPlatform.windows => 'Microsoft YaHei',
      _ => 'sans-serif',
    };
  }

  Future<void> _eval(String source) async {
    final controller = _web;
    if (controller == null || !mounted) return;
    await controller.evaluateJavascript(source: source);
  }

  Future<void> _applyAppearance() async {
    await _eval(
      'window.pandaReader?.setAppearance(${jsonEncode(_appearance())})',
    );
    widget.settings.save();
  }

  Future<void> _openBookInWebView() async {
    final bookUrl = _server.registerBook(widget.book.path, widget.book.fileName);
    final saved = widget.book.positionJson;
    await _eval(
      'window.pandaReader?.open(${jsonEncode(bookUrl)}, ${jsonEncode(saved)})',
    );
  }

  void _onBridgeReady() {
    _bridgeReady = true;
    _applyAppearance();
    _openBookInWebView();
  }

  void _onReady(String raw) {
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final title = data['title'] as String?;
      final author = data['author'] as String?;
      if (title != null || author != null) {
        widget.repository.updateMeta(
          fileName: widget.book.fileName,
          title: title,
          author: author,
        );
      }
      final toc = <Map<String, String>>[];
      for (final item in (data['toc'] as List<dynamic>?) ?? const []) {
        if (item is Map<String, dynamic>) {
          toc.add({
            'href': (item['href'] as String?) ?? '',
            'label': (item['label'] as String?) ?? '',
          });
        }
      }
      if (!mounted) return;
      setState(() {
        _bookDir = data['dir'] == 'rtl' ? 'rtl' : 'ltr';
        _isFixedLayout = data['isFixedLayout'] == true;
        _toc = toc;
      });
      _eval('window.pandaReader?.setReadingDirection(${jsonEncode(_readingDir)})');
    } catch (e) {
      debugPrint('pandareader onReady: $e');
    }
  }

  void _onRelocate(String raw) {
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final fraction = (data['fraction'] as num?)?.toDouble() ?? 0;
      final position = jsonEncode({
        'fraction': fraction,
        'cfi': data['cfi'],
      });
      _latestPositionJson = position;
      _saveDebounce?.cancel();
      _saveDebounce = Timer(const Duration(milliseconds: 400), () {
        widget.repository.saveProgress(
          fileName: widget.book.fileName,
          positionJson: position,
          progress: fraction,
        );
      });
      if (mounted) {
        setState(() {
          _progress = fraction;
          _chapterTitle = data['tocTitle'] as String?;
        });
      }
    } catch (e) {
      debugPrint('pandareader onRelocate: $e');
    }
  }

  void _persistProgress() {
    final position = _latestPositionJson;
    if (position == null) return;
    widget.repository.saveProgress(
      fileName: widget.book.fileName,
      positionJson: position,
      progress: _progress,
    );
  }

  Future<void> _turnPage({required bool forward}) async {
    if (!_bridgeReady) return;
    if (_showBars && mounted) setState(() => _showBars = false);
    await _eval(forward
        ? 'window.pandaReader?.next()'
        : 'window.pandaReader?.prev()');
    if (mounted && forward) setState(() => _turnCount++);
  }

  void _handleGazeTurnPage() => _turnPage(forward: true);

  void _toggleBars() {
    if (mounted) setState(() => _showBars = !_showBars);
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final rtl = _readingDir == 'rtl';
    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.pageDown ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _turnPage(forward: !rtl);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.pageUp) {
      _turnPage(forward: rtl);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _gaze.onLifecycleChanged(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _persistProgress();
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _persistProgress();
    WidgetsBinding.instance.removeObserver(this);
    _gaze.setActive(false);
    _gaze.dispose();
    _server.dispose();
    super.dispose();
  }

  String get _armedHint => switch (_direction) {
    GazeDirection.downToUp => '向上看翻页',
    GazeDirection.upToDown => '向下看翻页',
    GazeDirection.leftToRight => '向右看翻页',
    GazeDirection.rightToLeft => '向左看翻页',
  };

  @override
  Widget build(BuildContext context) {
    final paper = widget.settings.paperTheme;
    final barColor = Color(paper.barColor);
    final foreground = Color(paper.colors.text);

    return Scaffold(
      backgroundColor: Color(paper.colors.background),
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKeyEvent,
        child: Stack(
          children: [
            SafeArea(
              child: InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri('${_server.baseUrl}/index.html'),
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  allowsBackForwardNavigationGestures: false,
                  useShouldOverrideUrlLoading: true,
                  mediaPlaybackRequiresUserGesture: false,
                ),
                onWebViewCreated: (controller) {
                  _web = controller;
                  controller.addJavaScriptHandler(
                    handlerName: 'onBridgeReady',
                    callback: (_) => _onBridgeReady(),
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'onReady',
                    callback: (args) =>
                        _onReady(args.isNotEmpty ? args.first.toString() : '{}'),
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'onRelocate',
                    callback: (args) =>
                        _onRelocate(args.isNotEmpty ? args.first.toString() : '{}'),
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'onCenterTap',
                    callback: (_) => _toggleBars(),
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'onError',
                    callback: (args) {
                      if (mounted) {
                        setState(() {
                          _error = args.isNotEmpty ? args.first.toString() : '加载失败';
                        });
                      }
                    },
                  );
                },
                shouldOverrideUrlLoading: (controller, navigationAction) async {
                  final uri = navigationAction.request.url;
                  if (uri == null) return NavigationActionPolicy.CANCEL;
                  final base = Uri.parse(_server.baseUrl);
                  if (uri.host == base.host && uri.port == base.port) {
                    return NavigationActionPolicy.ALLOW;
                  }
                  return NavigationActionPolicy.CANCEL;
                },
                onReceivedError: (controller, request, error) {
                  if (mounted) {
                    setState(() => _error = 'WebView 加载失败：${error.description}');
                  }
                },
              ),
            ),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              ),
            // 华为阅读同款：眼动待命淡入提示
            ListenableBuilder(
              listenable: _gaze.fsm,
              builder: (context, _) {
                final isArmed =
                    _gaze.enabled && _gaze.fsm.phase == GazePhase.armed;
                return IgnorePointer(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedOpacity(
                      opacity: isArmed && !_showBars ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: widget.settings.showControlBar ? 52 : 14,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.keyboard_arrow_up_rounded,
                              color:
                                  Color(paper.colors.text).withValues(alpha: 0.55),
                              size: 16,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              _armedHint,
                              style: TextStyle(
                                color:
                                    Color(paper.colors.text).withValues(alpha: 0.55),
                                fontSize: 12,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showBars,
                child: AnimatedSlide(
                  offset: _showBars ? Offset.zero : const Offset(0, -1.1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: AnimatedOpacity(
                    opacity: _showBars ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: _buildTopBar(barColor, foreground),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: widget.settings.showControlBar ? 44 : 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showBars,
                child: AnimatedSlide(
                  offset: _showBars ? Offset.zero : const Offset(0, 1.1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: AnimatedOpacity(
                    opacity: _showBars ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: _buildBottomBar(barColor, foreground),
                  ),
                ),
              ),
            ),
            if (widget.settings.showControlBar)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: GazeHudBar(
                  gaze: _gaze,
                  turnCount: _turnCount,
                  onChanged: () => setState(() {}),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(Color barColor, Color foreground) {
    return Material(
      color: barColor,
      elevation: 2,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              IconButton(
                tooltip: '返回书架',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Text(
                  widget.book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
              if (_toc.isNotEmpty)
                IconButton(
                  tooltip: '目录',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.list_alt_rounded, size: 20),
                  onPressed: _openCatalogSheet,
                ),
              if (!_isFixedLayout)
                IconButton(
                  tooltip: '阅读设置',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.text_fields_rounded, size: 20),
                  onPressed: _openTypographySheet,
                ),
              IconButton(
                tooltip: '视线翻页方向：${_direction.label}',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                onPressed: _openGazeDirectionSheet,
              ),
              IconButton(
                tooltip: '眼动手感设置',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.tune_rounded, size: 20),
                onPressed: () => showGazeSettingsSheet(
                  context: context,
                  gaze: _gaze,
                  onChanged: () => setState(() {}),
                ),
              ),
              if (_gaze.isSupported)
                IconButton(
                  tooltip: _gazeEnabled ? '暂停眼动追踪（省电）' : '开启眼动追踪',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _gazeEnabled ? Icons.remove_red_eye : Icons.visibility_off,
                    size: 20,
                    color: _gazeEnabled ? Colors.tealAccent : Colors.grey,
                  ),
                  onPressed: () {
                    setState(() => _gazeEnabled = !_gazeEnabled);
                    _gaze.setEnabled(_gazeEnabled);
                  },
                ),
              IconButton(
                tooltip: widget.settings.showControlBar
                    ? '隐藏底部校准/调试条'
                    : '显示底部校准/调试条',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  widget.settings.showControlBar
                      ? Icons.bug_report
                      : Icons.bug_report_outlined,
                  size: 20,
                  color:
                      widget.settings.showControlBar ? Colors.tealAccent : null,
                ),
                onPressed: () {
                  setState(() {
                    widget.settings.showControlBar =
                        !widget.settings.showControlBar;
                  });
                  widget.settings.save();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(Color barColor, Color foreground) {
    final rtl = _readingDir == 'rtl';
    return Material(
      color: barColor,
      elevation: 2,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _chapterTitle ?? widget.book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: foreground),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${(_progress * 100).round()}%',
                    style: TextStyle(fontSize: 12, color: foreground),
                  ),
                ],
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () => _turnPage(forward: rtl),
                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                    label: Text(rtl ? '下一页' : '上一页',
                        style: const TextStyle(fontSize: 12)),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: LinearProgressIndicator(
                        value: _progress.clamp(0.0, 1.0),
                        minHeight: 3,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _turnPage(forward: !rtl),
                    label: Text(rtl ? '上一页' : '下一页',
                        style: const TextStyle(fontSize: 12)),
                    icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openGazeDirectionSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '视线翻页方向（仅本书）',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              const Text(
                '上下方向适合文字书与竖版漫画；左右方向适合横版漫画，按你的阅读顺序选。',
                style: TextStyle(fontSize: 12, color: Colors.white54),
              ),
              const SizedBox(height: 12),
              for (final dir in GazeDirection.values)
                ListTile(
                  dense: true,
                  selected: _direction == dir,
                  title: Text(dir.label),
                  subtitle: Text(
                    switch (dir) {
                      GazeDirection.downToUp => '低头看底待命 → 抬头翻下一页',
                      GazeDirection.upToDown => '抬头看顶待命 → 低头翻下一页',
                      GazeDirection.leftToRight => '看左待命 → 看右翻下一页（左→右漫画）',
                      GazeDirection.rightToLeft => '看右待命 → 看左翻下一页（日漫右→左）',
                    },
                    style: const TextStyle(fontSize: 11, color: Colors.white54),
                  ),
                  trailing: _direction == dir
                      ? const Icon(Icons.check, color: Colors.tealAccent)
                      : null,
                  onTap: () {
                    widget.settings.setDirectionFor(widget.book.fileName, dir);
                    widget.settings.save();
                    _gaze.setDirection(dir, forBook: true);
                    _eval(
                      'window.pandaReader?.setReadingDirection(${jsonEncode(_readingDir)})',
                    );
                    if (mounted) setState(() {});
                    Navigator.of(ctx).pop();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openCatalogSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  Text('目录（${_toc.length}）',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Expanded(
              child: ListView.builder(
                itemCount: _toc.length,
                itemBuilder: (context, index) {
                  final entry = _toc[index];
                  return ListTile(
                    dense: true,
                    title: Text(
                      entry['label'] ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _eval(
                        'window.pandaReader?.goToToc(${jsonEncode(entry['href'])})',
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openTypographySheet() {
    final s = widget.settings;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void update(VoidCallback change) {
              setSheetState(change);
              _applyAppearance();
            }

            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('阅读设置',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setSheetState(() => s.resetTypographyDefaults());
                            _applyAppearance();
                          },
                          child: const Text('恢复默认'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text('纸张', style: TextStyle(fontSize: 12)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < paperThemes.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: GestureDetector(
                                onTap: () => update(() => s.paperThemeIndex = i),
                                child: Container(
                                  height: 54,
                                  decoration: BoxDecoration(
                                    color:
                                        Color(paperThemes[i].colors.background),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: s.paperThemeIndex == i
                                          ? Colors.tealAccent
                                          : Colors.white24,
                                      width: s.paperThemeIndex == i ? 2 : 1,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    paperThemes[i].name,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Color(paperThemes[i].colors.text),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text('翻页方式', style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        SizedBox(
                          width: 210,
                          child: SegmentedButton<PageMode>(
                            segments: const [
                              ButtonSegment(
                                  value: PageMode.paged, label: Text('左右翻页')),
                              ButtonSegment(
                                  value: PageMode.scroll, label: Text('上下滚动')),
                            ],
                            selected: {s.pageMode},
                            onSelectionChanged: (v) =>
                                update(() => s.pageMode = v.first),
                            style: const ButtonStyle(
                                visualDensity: VisualDensity.compact),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('正文字体', style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        SizedBox(
                          width: 210,
                          child: SegmentedButton<ContentFont>(
                            segments: const [
                              ButtonSegment(
                                  value: ContentFont.serif, label: Text('宋体')),
                              ButtonSegment(
                                  value: ContentFont.sans, label: Text('黑体')),
                            ],
                            selected: {s.contentFont},
                            onSelectionChanged: (v) =>
                                update(() => s.contentFont = v.first),
                            style: const ButtonStyle(
                                visualDensity: VisualDensity.compact),
                          ),
                        ),
                      ],
                    ),
                    _buildSlider(
                      label: '字号',
                      valueText: '${s.fontSize.round()} px',
                      value: s.fontSize,
                      min: 14,
                      max: 30,
                      divisions: 16,
                      onChanged: (v) => update(() => s.fontSize = v),
                    ),
                    _buildSlider(
                      label: '行距',
                      valueText: s.lineHeight.toStringAsFixed(2),
                      value: s.lineHeight,
                      min: 1.3,
                      max: 2.3,
                      divisions: 10,
                      onChanged: (v) => update(() => s.lineHeight = v),
                    ),
                    _buildSlider(
                      label: '段距',
                      valueText: '${s.paragraphSpacing.toStringAsFixed(2)} em',
                      value: s.paragraphSpacing,
                      min: 0,
                      max: 1.2,
                      divisions: 12,
                      onChanged: (v) => update(() => s.paragraphSpacing = v),
                    ),
                    _buildSlider(
                      label: '首行缩进',
                      valueText: '${s.textIndent.toStringAsFixed(1)} em',
                      value: s.textIndent,
                      min: 0,
                      max: 3,
                      divisions: 6,
                      onChanged: (v) => update(() => s.textIndent = v),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSlider({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 13)),
            const Spacer(),
            Text(valueText,
                style: const TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: Colors.tealAccent)),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
