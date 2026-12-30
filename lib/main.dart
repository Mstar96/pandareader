import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'gaze/arkit_gaze_source.dart';
import 'gaze/gaze_fsm.dart';
import 'settings/reader_settings.dart';
import 'weread/weread_scripts.dart';

WebViewEnvironment? webViewEnvironment;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    final availableVersion = await WebViewEnvironment.getAvailableVersion();
    if (availableVersion != null) {
      webViewEnvironment = await WebViewEnvironment.create();
    }
  }
  runApp(const PandaReaderApp());
}

class PandaReaderApp extends StatelessWidget {
  const PandaReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PandaReader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const ReaderHomePage(),
    );
  }
}

class ReaderHomePage extends StatefulWidget {
  const ReaderHomePage({super.key});

  @override
  State<ReaderHomePage> createState() => _ReaderHomePageState();
}

class _ReaderHomePageState extends State<ReaderHomePage>
    with WidgetsBindingObserver {
  InAppWebViewController? _webController;
  late final GazeFsm _fsm;
  late final ArkitGazeSource _arkit;
  ReaderSettings _settings = ReaderSettings();

  bool _immersiveMode = true;
  bool _arkitEnabled = true;

  // 仅在阅读页启用眼动；进入阅读页默认隐藏顶栏，点屏幕中间 50% 切换显隐
  bool _isReadingPage = false;
  bool _showReadingBar = false;
  bool _isAppResumed = true;

  // Windows 无摄像头时使用模拟滑块
  double _simGazeY = 0.5;
  int _turnCount = 0;
  Timer? _simTimer;

  // 自适应窗口防抖
  double _viewportWidth = 0;
  Timer? _resizeDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _fsm = GazeFsm(
      onTriggerTurnPage: () => _handleTurnPage(forward: true),
      onArmed: _handleArmedFeedback,
    );
    _arkit = ArkitGazeSource()..onCalibrationChanged = _persistCalibration;

    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final loaded = await ReaderSettings.load();
    if (!mounted) return;

    _settings = loaded;
    _applySettingsToRuntime();

    final supported = await _arkit.checkSupport();
    if (!mounted) return;

    if (supported) {
      await _syncArkitState();
    } else {
      _simTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
        if (_settings.showControlBar && _isReadingPage) {
          _fsm.processSample(GazeSample(verticalPosition: _simGazeY));
        }
      });
    }
    setState(() {});
  }

  void _applySettingsToRuntime() {
    _fsm.updateConfig(
      bottomThreshold: _settings.bottomThreshold,
      topThreshold: _settings.topThreshold,
      dwellDuration: Duration(milliseconds: _settings.dwellMs),
      cooldownDuration: Duration(milliseconds: _settings.cooldownMs),
    );
    _arkit.applySettings(
      topAnchor: _settings.topRawAnchor,
      bottomAnchor: _settings.bottomRawAnchor,
      autoAdapt: _settings.autoAdaptEnabled,
    );
  }

  void _persistCalibration() {
    _settings.topRawAnchor = _arkit.topRawAnchor;
    _settings.bottomRawAnchor = _arkit.bottomRawAnchor;
    _settings.save();
  }

  void _handleArmedFeedback() {
    if (!_settings.hapticOnArmed || kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android) {
      HapticFeedback.selectionClick();
    }
  }

  void _onGazeSample(GazeSample sample) {
    if (!_isReadingPage) return;
    _fsm.processSample(sample);
  }

  Future<void> _syncArkitState() async {
    if (!_arkit.isSupported) return;
    final shouldRun = _isAppResumed && _isReadingPage && _arkitEnabled;
    if (shouldRun) {
      if (!_arkit.isRunning) {
        _fsm.reset();
        _arkit.start(_onGazeSample);
      }
    } else {
      if (_arkit.isRunning) {
        await _arkit.stop();
      }
      _fsm.reset();
    }
  }

  void _updateReadingPageState(WebUri? url) {
    final isReader = url != null && url.toString().contains('/web/reader/');
    if (isReader == _isReadingPage) return;
    setState(() {
      _isReadingPage = isReader;
      // 进入正文自动收起顶栏，实现真全屏
      if (isReader) {
        _showReadingBar = false;
      }
    });
    if (!isReader) {
      _fsm.reset();
    }
    _syncArkitState();
  }

  void _handleCenterTap() {
    if (!_isReadingPage) return;
    setState(() => _showReadingBar = !_showReadingBar);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppResumed = true;
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _isAppResumed = false;
    }
    _syncArkitState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resizeDebounce?.cancel();
    _simTimer?.cancel();
    _arkit.dispose();
    _fsm.dispose();
    super.dispose();
  }

  void _onViewportResized(double width) {
    if ((width - _viewportWidth).abs() < 4) return;
    _viewportWidth = width;
    _resizeDebounce?.cancel();
    _resizeDebounce = Timer(const Duration(milliseconds: 150), () {
      _applyAdaptiveStyle();
    });
  }

  Future<void> _applyAdaptiveStyle() async {
    final controller = _webController;
    if (controller == null || _viewportWidth <= 0) return;
    await controller.evaluateJavascript(
      source: WeReadScripts.buildAdaptiveCssJs(
        enable: _immersiveMode,
        viewportWidth: _viewportWidth,
      ),
    );
  }

  Future<void> _handleTurnPage({bool forward = true}) async {
    if (!_isReadingPage) return;
    final controller = _webController;
    if (controller == null) return;
    // 翻页时如果悬浮顶栏正开着，自动收起回归沉浸阅读
    if (_showReadingBar && mounted) {
      setState(() => _showReadingBar = false);
    }
    await controller.evaluateJavascript(
      source: WeReadScripts.buildTurnPageJs(
        _settings.turnMode,
        forward: forward,
      ),
    );
    if (mounted && forward) {
      setState(() => _turnCount++);
    }
  }

  Future<void> _toggleArkit() async {
    setState(() => _arkitEnabled = !_arkitEnabled);
    await _syncArkitState();
  }

  void _openFeelSettingsSheet() {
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
            void updateAndSave(VoidCallback change) {
              setSheetState(change);
              setState(() {});
              _fsm.updateConfig(
                bottomThreshold: _settings.bottomThreshold,
                topThreshold: _settings.topThreshold,
                dwellDuration: Duration(milliseconds: _settings.dwellMs),
                cooldownDuration: Duration(milliseconds: _settings.cooldownMs),
              );
              _arkit.autoAdaptEnabled = _settings.autoAdaptEnabled;
              _settings.save();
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
                        const Text(
                          '眼动翻页手感设置',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setSheetState(() {
                              _settings.resetDefaults();
                            });
                            _applySettingsToRuntime();
                            _settings.save();
                            setState(() {});
                          },
                          child: const Text('恢复默认'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _buildSliderRow(
                      label: '底部停留时长',
                      valueText: '${_settings.dwellMs} ms',
                      hint: '看底行多久后出现「向上看翻页」提示',
                      value: _settings.dwellMs.toDouble(),
                      min: 200,
                      max: 1000,
                      divisions: 16,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.dwellMs = v.round()),
                    ),
                    _buildSliderRow(
                      label: '底区触发线',
                      valueText: _settings.bottomThreshold.toStringAsFixed(2),
                      hint: '数值越大，需看到越靠下才进入待命',
                      value: _settings.bottomThreshold,
                      min: 0.64,
                      max: 0.90,
                      divisions: 26,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.bottomThreshold = v),
                    ),
                    _buildSliderRow(
                      label: '顶区翻页线',
                      valueText: _settings.topThreshold.toStringAsFixed(2),
                      hint: '数值越小，需抬眼越靠顶才触发翻页',
                      value: _settings.topThreshold,
                      min: 0.16,
                      max: 0.45,
                      divisions: 29,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.topThreshold = v),
                    ),
                    _buildSliderRow(
                      label: '翻页冷却时间',
                      valueText:
                          '${(_settings.cooldownMs / 1000).toStringAsFixed(1)} s',
                      hint: '翻页后锁定时长，防止连续误翻',
                      value: _settings.cooldownMs.toDouble(),
                      min: 500,
                      max: 2500,
                      divisions: 20,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.cooldownMs = v.round()),
                    ),
                    const Divider(height: 16, color: Colors.white12),
                    SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '待命轻震动反馈',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: const Text(
                        '提示出现瞬间轻震一下（iPhone 支持）',
                        style: TextStyle(fontSize: 11, color: Colors.white54),
                      ),
                      value: _settings.hapticOnArmed,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.hapticOnArmed = v),
                    ),
                    SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '换姿势慢速自适应',
                        style: TextStyle(fontSize: 14),
                      ),
                      subtitle: const Text(
                        '后台缓慢修正坐姿/躺姿造成的基准漂移',
                        style: TextStyle(fontSize: 11, color: Colors.white54),
                      ),
                      value: _settings.autoAdaptEnabled,
                      onChanged: (v) =>
                          updateAndSave(() => _settings.autoAdaptEnabled = v),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '已保存校准基准：顶=${_settings.topRawAnchor.toStringAsFixed(2)}  底=${_settings.bottomRawAnchor.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: Colors.white54,
                      ),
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

  Widget _buildSliderRow({
    required String label,
    required String valueText,
    required String hint,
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
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hint,
                style: const TextStyle(fontSize: 11, color: Colors.white38),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 12,
                fontFamily: 'monospace',
                color: Colors.tealAccent,
              ),
            ),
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

  Widget _buildTopBar() {
    final isWide = MediaQuery.sizeOf(context).width >= 520;
    return Material(
      color: _isReadingPage ? const Color(0xEE181818) : const Color(0xFF181818),
      elevation: _isReadingPage ? 4 : 0,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: '返回微信读书首页',
              icon: const Icon(Icons.home_outlined, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() => _showReadingBar = false);
                _webController?.loadUrl(
                  urlRequest: URLRequest(url: WebUri(WeReadScripts.homeUrl)),
                );
              },
            ),
            if (isWide)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text('PandaReader', style: TextStyle(fontSize: 14)),
              ),
            SegmentedButton<WeReadTurnMode>(
              segments: const [
                ButtonSegment(value: WeReadTurnMode.scroll, label: Text('单栏')),
                ButtonSegment(value: WeReadTurnMode.paged, label: Text('双栏')),
              ],
              selected: {_settings.turnMode},
              onSelectionChanged: (v) {
                setState(() => _settings.turnMode = v.first);
                _settings.save();
              },
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const Spacer(),
            if (_arkit.isSupported)
              IconButton(
                tooltip: _arkitEnabled ? '暂停眼动追踪（省电）' : '开启眼动追踪',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _arkitEnabled ? Icons.remove_red_eye : Icons.visibility_off,
                  size: 20,
                  color: _arkitEnabled ? Colors.tealAccent : Colors.grey,
                ),
                onPressed: _toggleArkit,
              ),
            IconButton(
              tooltip: _immersiveMode ? '显示微信读书原菜单' : '开启纯净阅读',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                _immersiveMode ? Icons.fullscreen : Icons.fullscreen_exit,
                size: 20,
                color: _immersiveMode ? Colors.tealAccent : null,
              ),
              onPressed: () {
                setState(() => _immersiveMode = !_immersiveMode);
                _applyAdaptiveStyle();
              },
            ),
            IconButton(
              tooltip: '眼动手感设置',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: _openFeelSettingsSheet,
            ),
            IconButton(
              tooltip: _settings.showControlBar ? '隐藏底部校准/调试条' : '显示底部校准/调试条',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                _settings.showControlBar
                    ? Icons.bug_report
                    : Icons.bug_report_outlined,
                size: 20,
                color: _settings.showControlBar ? Colors.tealAccent : null,
              ),
              onPressed: () {
                setState(() {
                  _settings.showControlBar = !_settings.showControlBar;
                });
                _settings.save();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topBarVisible = !_isReadingPage || _showReadingBar;

    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // 非阅读页给顶栏留出 44px 空间防止遮挡首页；进入阅读页收回为 0 实现真全屏
                SizedBox(height: _isReadingPage ? 0 : 44),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _onViewportResized(constraints.maxWidth);
                      return Stack(
                        children: [
                          InAppWebView(
                            webViewEnvironment: webViewEnvironment,
                            initialUrlRequest: URLRequest(
                              url: WebUri(WeReadScripts.homeUrl),
                            ),
                            initialSettings: InAppWebViewSettings(
                              userAgent: WeReadScripts.desktopUserAgent,
                              javaScriptEnabled: true,
                              supportMultipleWindows: true,
                              javaScriptCanOpenWindowsAutomatically: true,
                              allowsBackForwardNavigationGestures: true,
                            ),
                            onWebViewCreated: (controller) {
                              _webController = controller;
                              controller.addJavaScriptHandler(
                                handlerName: 'edgeTurnPage',
                                callback: (args) {
                                  if (!_isReadingPage) return;
                                  final dir = args.isNotEmpty
                                      ? args.first.toString()
                                      : 'next';
                                  _handleTurnPage(forward: dir != 'prev');
                                },
                              );
                              controller.addJavaScriptHandler(
                                handlerName: 'centerTap',
                                callback: (_) => _handleCenterTap(),
                              );
                            },
                            onLoadStart: (controller, url) {
                              _updateReadingPageState(url);
                            },
                            onLoadStop: (controller, url) async {
                              _updateReadingPageState(url);
                              await controller.evaluateJavascript(
                                source: WeReadScripts.buildEdgeTapJs(),
                              );
                              await _applyAdaptiveStyle();
                            },
                            onUpdateVisitedHistory:
                                (controller, url, isReload) async {
                                  _updateReadingPageState(url);
                                  await _applyAdaptiveStyle();
                                },
                            onCreateWindow:
                                (controller, createWindowAction) async {
                                  if (createWindowAction.request.url != null) {
                                    await controller.loadUrl(
                                      urlRequest: createWindowAction.request,
                                    );
                                  }
                                  return false;
                                },
                          ),
                          // 华为阅读同款：底部极简小字纯淡入提示（仅在阅读页生效）
                          ListenableBuilder(
                            listenable: _fsm,
                            builder: (context, _) {
                              final isArmed =
                                  _isReadingPage &&
                                  _fsm.phase == GazePhase.armed;
                              return IgnorePointer(
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: AnimatedOpacity(
                                    opacity: isArmed ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeInOut,
                                    child: const Padding(
                                      padding: EdgeInsets.only(bottom: 10),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.keyboard_arrow_up_rounded,
                                            color: Color(0xCC8A8A8A),
                                            size: 16,
                                          ),
                                          SizedBox(width: 2),
                                          Text(
                                            '向上看翻页',
                                            style: TextStyle(
                                              color: Color(0xCC8A8A8A),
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
                        ],
                      );
                    },
                  ),
                ),
                if (_settings.showControlBar)
                  _arkit.isSupported
                      ? _buildArkitHudBar()
                      : _buildSimulatorBar(),
              ],
            ),
            // 统一顶部栏：非阅读页常驻；阅读页通过轻点屏幕中间呼出/隐藏，不触发画布重排
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !topBarVisible,
                child: AnimatedSlide(
                  offset: topBarVisible ? Offset.zero : const Offset(0, -1.1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: AnimatedOpacity(
                    opacity: topBarVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: _buildTopBar(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// iPhone 真机底部眼动状态与实时校准栏
  Widget _buildArkitHudBar() {
    return ListenableBuilder(
      listenable: Listenable.merge([_fsm, _arkit]),
      builder: (context, _) {
        final statusText = !_isReadingPage
            ? '非阅读页（眼动休眠）'
            : !_arkit.isRunning
            ? '已暂停'
            : !_arkit.faceTracked
            ? '未检测到人脸'
            : switch (_fsm.phase) {
                GazePhase.idle => '阅读中',
                GazePhase.armed => '请看顶部!',
                GazePhase.cooldown => '翻页冷却',
              };
        final dotColor = !_isReadingPage || !_arkit.isRunning
            ? Colors.grey
            : !_arkit.faceTracked
            ? Colors.redAccent
            : switch (_fsm.phase) {
                GazePhase.idle => Colors.lightGreenAccent,
                GazePhase.armed => Colors.tealAccent,
                GazePhase.cooldown => Colors.amberAccent,
              };
        final canCalibrate = _isReadingPage && _arkit.isRunning;

        return Container(
          color: const Color(0xFF1A1A1A),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _arkit.errorMessage ??
                      (_isReadingPage
                          ? '$statusText (#$_turnCount) Y=${_fsm.smoothedY.toStringAsFixed(2)} raw=${_arkit.lastRawY.toStringAsFixed(2)}'
                          : statusText),
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: canCalibrate ? _arkit.calibrateTop : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: const Text('看顶校准', style: TextStyle(fontSize: 12)),
              ),
              TextButton(
                onPressed: canCalibrate ? _arkit.calibrateBottom : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: const Text('看底校准', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Windows 无摄像头时的模拟滑块条
  Widget _buildSimulatorBar() {
    return ListenableBuilder(
      listenable: _fsm,
      builder: (context, _) {
        final phaseLabel = !_isReadingPage
            ? '非阅读页（已暂停）'
            : switch (_fsm.phase) {
                GazePhase.idle => 'IDLE 正常阅读',
                GazePhase.armed => 'ARMED 等待抬头',
                GazePhase.cooldown => 'COOLDOWN 冷却',
              };
        final phaseColor = !_isReadingPage
            ? Colors.grey
            : switch (_fsm.phase) {
                GazePhase.idle => Colors.grey,
                GazePhase.armed => Colors.tealAccent,
                GazePhase.cooldown => Colors.amberAccent,
              };

        return Container(
          color: const Color(0xFF1E1E1E),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: phaseColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 148,
                child: Text(
                  _isReadingPage ? '$phaseLabel (#$_turnCount)' : phaseLabel,
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Text(
                '顶',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              Expanded(
                child: Slider(
                  value: _simGazeY,
                  min: 0.0,
                  max: 1.0,
                  onChanged: _isReadingPage
                      ? (v) => setState(() => _simGazeY = v)
                      : null,
                ),
              ),
              const Text(
                '底',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(width: 8),
              Text(
                'Y=${_fsm.smoothedY.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
