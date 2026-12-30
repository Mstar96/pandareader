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
  double leftRawAnchor = -0.30;
  double rightRawAnchor = 0.30;
  double _lastRawY = 0.28;
  double _lastRawX = 0.0;

  bool autoAdaptEnabled = true;
  bool _dirtyFromAutoAdapt = false;
  final List<double> _recentRawY = [];
  final List<double> _recentRawX = [];
  int _validFrameCounter = 0;

  /// 当校准锚点被手动更新或暂停时同步落盘
  VoidCallback? onCalibrationChanged;

  bool get isSupported => _isSupported;
  bool get isRunning => _isRunning;
  bool get faceTracked => _faceTracked;
  double get lastRawY => _lastRawY;
  double get lastRawX => _lastRawX;
  String? get errorMessage => _errorMessage;

  /// 启动或重置时从本地存储恢复校准参数
  void applySettings({
    required double topAnchor,
    required double bottomAnchor,
    required double leftAnchor,
    required double rightAnchor,
    required bool autoAdapt,
  }) {
    topRawAnchor = topAnchor;
    bottomRawAnchor = bottomAnchor;
    leftRawAnchor = leftAnchor;
    rightRawAnchor = rightAnchor;
    autoAdaptEnabled = autoAdapt;
    _recentRawY.clear();
    _recentRawX.clear();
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
        final rawX = (event['rawX'] as num?)?.toDouble() ?? _lastRawX;
        final blink = (event['blink'] as num?)?.toDouble() ?? 0.0;

        _faceTracked = tracked;
        _lastRawY = rawY;
        _lastRawX = rawX;
        notifyListeners();

        if (!tracked) return;

        if (autoAdaptEnabled && blink < 0.30) {
          _updateAutoCalibration(rawY, rawX);
        }

        final spanY = (bottomRawAnchor - topRawAnchor).clamp(0.18, 1.5);
        final normalizedY = ((rawY - topRawAnchor) / spanY).clamp(0.0, 1.0);
        final spanX = (rightRawAnchor - leftRawAnchor).clamp(0.18, 1.5);
        final normalizedX = ((rawX - leftRawAnchor) / spanX).clamp(0.0, 1.0);
        onSample(
          GazeSample(
            verticalPosition: normalizedY,
            horizontalPosition: normalizedX,
            blink: blink,
          ),
        );
      },
      onError: (Object error) {
        _errorMessage = error.toString();
        _isRunning = false;
        _faceTracked = false;
        notifyListeners();
      },
    );
  }

  void _updateAutoCalibration(double rawY, double rawX) {
    _validFrameCounter++;
    if (_validFrameCounter % 5 != 0) return;

    _recentRawY.add(rawY);
    _recentRawX.add(rawX);
    if (_recentRawY.length > 80) {
      _recentRawY.removeAt(0);
      _recentRawX.removeAt(0);
    }

    if (_recentRawY.length < 40 || _validFrameCounter % 40 != 0) return;

    final sortedY = List<double>.from(_recentRawY)..sort();
    final observedSpanY = sortedY[(sortedY.length * 0.90).floor()] -
        sortedY[(sortedY.length * 0.10).floor()];
    if (observedSpanY >= 0.26 && observedSpanY <= 0.95) {
      final p10 = sortedY[(sortedY.length * 0.10).floor()];
      final p90 = sortedY[(sortedY.length * 0.90).floor()];
      topRawAnchor = topRawAnchor * 0.95 + p10 * 0.05;
      bottomRawAnchor = bottomRawAnchor * 0.95 + p90 * 0.05;
      if (bottomRawAnchor - topRawAnchor < 0.24) {
        bottomRawAnchor = topRawAnchor + 0.24;
      }
      _dirtyFromAutoAdapt = true;
    }

    final sortedX = List<double>.from(_recentRawX)..sort();
    final observedSpanX = sortedX[(sortedX.length * 0.90).floor()] -
        sortedX[(sortedX.length * 0.10).floor()];
    if (observedSpanX >= 0.20 && observedSpanX <= 0.95) {
      final p10 = sortedX[(sortedX.length * 0.10).floor()];
      final p90 = sortedX[(sortedX.length * 0.90).floor()];
      leftRawAnchor = leftRawAnchor * 0.95 + p10 * 0.05;
      rightRawAnchor = rightRawAnchor * 0.95 + p90 * 0.05;
      if (rightRawAnchor - leftRawAnchor < 0.20) {
        rightRawAnchor = leftRawAnchor + 0.20;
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

  void _clearWindows() {
    _recentRawY.clear();
    _recentRawX.clear();
    _dirtyFromAutoAdapt = false;
    onCalibrationChanged?.call();
    notifyListeners();
  }

  void calibrateTop() {
    topRawAnchor = _lastRawY;
    if (bottomRawAnchor <= topRawAnchor + 0.18) {
      bottomRawAnchor = topRawAnchor + 0.36;
    }
    _clearWindows();
  }

  void calibrateBottom() {
    bottomRawAnchor = _lastRawY;
    if (bottomRawAnchor <= topRawAnchor + 0.18) {
      topRawAnchor = bottomRawAnchor - 0.36;
    }
    _clearWindows();
  }

  void calibrateLeft() {
    leftRawAnchor = _lastRawX;
    if (rightRawAnchor <= leftRawAnchor + 0.18) {
      rightRawAnchor = leftRawAnchor + 0.36;
    }
    _clearWindows();
  }

  void calibrateRight() {
    rightRawAnchor = _lastRawX;
    if (rightRawAnchor <= leftRawAnchor + 0.18) {
      leftRawAnchor = rightRawAnchor - 0.36;
    }
    _clearWindows();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
