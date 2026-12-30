import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'gaze_fsm.dart';

class ArkitGazeSource extends ChangeNotifier {
  static const _controlChannel = MethodChannel(
    'com.mstar96.pandareader/gaze_control',
  );
  static const _streamChannel = EventChannel(
    'com.mstar96.pandareader/gaze_stream',
  );

  StreamSubscription<dynamic>? _sub;

  bool _isSupported = false;
  bool _isRunning = false;
  bool _faceTracked = false;
  String? _errorMessage;

  double topRawAnchor = 0.08;
  double bottomRawAnchor = 0.52;
  double _lastRawY = 0.28;

  bool autoAdaptEnabled = true;
  bool _dirtyFromAutoAdapt = false;
  final List<double> _recentRawSamples = [];
  int _validFrameCounter = 0;

  /// 当校准锚点被手动更新或暂停时同步落盘
  VoidCallback? onCalibrationChanged;

  bool get isSupported => _isSupported;
  bool get isRunning => _isRunning;
  bool get faceTracked => _faceTracked;
  double get lastRawY => _lastRawY;
  String? get errorMessage => _errorMessage;

  /// 启动或重置时从本地存储恢复校准参数
  void applySettings({
    required double topAnchor,
    required double bottomAnchor,
    required bool autoAdapt,
  }) {
    topRawAnchor = topAnchor;
    bottomRawAnchor = bottomAnchor;
    autoAdaptEnabled = autoAdapt;
    _recentRawSamples.clear();
    _dirtyFromAutoAdapt = false;
    notifyListeners();
  }

  Future<bool> checkSupport() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      _isSupported = false;
      return false;
    }
    try {
      final supported =
          await _controlChannel.invokeMethod<bool>('isSupported') ?? false;
      _isSupported = supported;
    } catch (e) {
      _isSupported = false;
      _errorMessage = '检测 ARKit 失败: $e';
    }
    notifyListeners();
    return _isSupported;
  }

  void start(void Function(GazeSample sample) onSample) {
    if (!_isSupported || _isRunning) return;
    _errorMessage = null;
    _isRunning = true;
    notifyListeners();

    _sub = _streamChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (event is! Map) return;
        final tracked = event['tracked'] == true;
        final rawY = (event['rawY'] as num?)?.toDouble() ?? _lastRawY;
        final blink = (event['blink'] as num?)?.toDouble() ?? 0.0;

        _faceTracked = tracked;
        _lastRawY = rawY;
        notifyListeners();

        if (!tracked) return;

        if (autoAdaptEnabled && blink < 0.30) {
          _updateAutoCalibration(rawY);
        }

        final span = (bottomRawAnchor - topRawAnchor).clamp(0.18, 1.5);
        final normalizedY = ((rawY - topRawAnchor) / span).clamp(0.0, 1.0);
        onSample(GazeSample(verticalPosition: normalizedY, blink: blink));
      },
      onError: (Object error) {
        _errorMessage = error.toString();
        _isRunning = false;
        _faceTracked = false;
        notifyListeners();
      },
    );
  }

  void _updateAutoCalibration(double rawY) {
    _validFrameCounter++;
    if (_validFrameCounter % 5 != 0) return;

    _recentRawSamples.add(rawY);
    if (_recentRawSamples.length > 80) {
      _recentRawSamples.removeAt(0);
    }

    if (_recentRawSamples.length < 40 || _validFrameCounter % 40 != 0) return;

    final sorted = List<double>.from(_recentRawSamples)..sort();
    final p10 = sorted[(sorted.length * 0.10).floor()];
    final p90 = sorted[(sorted.length * 0.90).floor()];
    final observedSpan = p90 - p10;

    if (observedSpan >= 0.26 && observedSpan <= 0.95) {
      topRawAnchor = topRawAnchor * 0.95 + p10 * 0.05;
      bottomRawAnchor = bottomRawAnchor * 0.95 + p90 * 0.05;
      if (bottomRawAnchor - topRawAnchor < 0.24) {
        bottomRawAnchor = topRawAnchor + 0.24;
      }
      _dirtyFromAutoAdapt = true;
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _isRunning = false;
    _faceTracked = false;
    if (_dirtyFromAutoAdapt) {
      _dirtyFromAutoAdapt = false;
      onCalibrationChanged?.call();
    }
    notifyListeners();
  }

  void calibrateTop() {
    topRawAnchor = _lastRawY;
    if (bottomRawAnchor <= topRawAnchor + 0.18) {
      bottomRawAnchor = topRawAnchor + 0.36;
    }
    _recentRawSamples.clear();
    _dirtyFromAutoAdapt = false;
    onCalibrationChanged?.call();
    notifyListeners();
  }

  void calibrateBottom() {
    bottomRawAnchor = _lastRawY;
    if (bottomRawAnchor <= topRawAnchor + 0.18) {
      topRawAnchor = bottomRawAnchor - 0.36;
    }
    _recentRawSamples.clear();
    _dirtyFromAutoAdapt = false;
    onCalibrationChanged?.call();
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
