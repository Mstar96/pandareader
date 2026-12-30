import 'package:flutter/foundation.dart';

/// 视线翻页的检测轴与触发方向
enum GazeDirection {
  downToUp, // 低头待命，抬头翻页（普通文字书、上下方向漫画）
  upToDown, // 抬头待命，低头翻页
  leftToRight, // 看左待命，看右翻页（左→右阅读的漫画）
  rightToLeft; // 看右待命，看左翻页（日漫右→左）

  bool get isHorizontal =>
      this == GazeDirection.leftToRight || this == GazeDirection.rightToLeft;

  String get label => switch (this) {
    GazeDirection.downToUp => '低头→抬头',
    GazeDirection.upToDown => '抬头→低头',
    GazeDirection.leftToRight => '看左→看右',
    GazeDirection.rightToLeft => '看右→看左',
  };
}

/// 统一的视线输入数据结构（ARKit / MediaPipe / 滑块共用）
class GazeSample {
  /// 归一化垂直视线位置：0.0 = 屏幕顶部，1.0 = 屏幕底部
  final double verticalPosition;

  /// 归一化水平视线位置：0.0 = 屏幕左侧，1.0 = 屏幕右侧
  final double? horizontalPosition;

  /// 眨眼强度：0.0 = 睁眼，1.0 = 完全闭合
  final double blink;

  final DateTime timestamp;

  GazeSample({
    required this.verticalPosition,
    this.horizontalPosition,
    this.blink = 0.0,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();
}

enum GazePhase {
  idle, // 正常阅读
  armed, // 已在底部停留达标，提示「向上看翻页」
  cooldown, // 刚触发完翻页，短暂锁定防连翻
}

class GazeFsm extends ChangeNotifier {
  GazeDirection direction;
  double bottomThreshold;
  double topThreshold;
  double minUpwardJump;
  final double blinkThreshold;
  final Duration blinkGuardDuration;
  Duration dwellDuration;
  final Duration topConfirmDuration;
  final Duration armTimeout;
  Duration cooldownDuration;
  final double emaAlpha;

  /// 状态机判定触发翻页时的回调
  final VoidCallback onTriggerTurnPage;

  /// 进入「待抬头翻页」瞬间的回调（可用于触发手机轻震动）
  final VoidCallback? onArmed;

  GazePhase _phase = GazePhase.idle;
  double? _smoothedY;
  double? _armedY;
  DateTime? _bottomEnterAt;
  DateTime? _topEnterAt;
  DateTime? _blinkGuardUntil;
  DateTime? _lastValidAt;
  DateTime _phaseChangedAt = DateTime.now();

  final List<double> _medianWindow = [];

  GazeFsm({
    required this.onTriggerTurnPage,
    this.onArmed,
    this.direction = GazeDirection.downToUp,
    this.bottomThreshold = 0.76,
    this.topThreshold = 0.32,
    this.minUpwardJump = 0.42,
    this.blinkThreshold = 0.35,
    this.blinkGuardDuration = const Duration(milliseconds: 160),
    this.dwellDuration = const Duration(milliseconds: 450),
    this.topConfirmDuration = const Duration(milliseconds: 90),
    this.armTimeout = const Duration(milliseconds: 2400),
    this.cooldownDuration = const Duration(milliseconds: 1200),
    this.emaAlpha = 0.35,
  });

  GazePhase get phase => _phase;
  double get smoothedY => _smoothedY ?? 0.5;

  /// 从设置面板实时热更新参数，无需重建状态机
  void updateConfig({
    GazeDirection? direction,
    double? bottomThreshold,
    double? topThreshold,
    Duration? dwellDuration,
    Duration? cooldownDuration,
  }) {
    if (direction != null && direction != this.direction) {
      this.direction = direction;
      reset();
    }
    if (bottomThreshold != null) this.bottomThreshold = bottomThreshold;
    if (topThreshold != null) this.topThreshold = topThreshold;
    if (dwellDuration != null) this.dwellDuration = dwellDuration;
    if (cooldownDuration != null) this.cooldownDuration = cooldownDuration;

    // 相对跃升跨度随上下阈值自动联动，保证手感一致
    minUpwardJump = ((this.bottomThreshold - this.topThreshold) * 0.90).clamp(
      0.25,
      0.52,
    );
    notifyListeners();
  }

  /// 底部停留充能进度（0.0 ~ 1.0）
  double get dwellProgress {
    if (_phase == GazePhase.armed) return 1.0;
    if (_phase != GazePhase.idle || _bottomEnterAt == null) return 0.0;
    final elapsed = DateTime.now().difference(_bottomEnterAt!).inMilliseconds;
    return (elapsed / dwellDuration.inMilliseconds).clamp(0.0, 1.0);
  }

  /// 把任意方向的视线映射成统一坐标：高值 = 待命区，低值 = 触发区
  double? _primaryOf(GazeSample sample) {
    return switch (direction) {
      GazeDirection.downToUp => sample.verticalPosition,
      GazeDirection.upToDown => 1.0 - sample.verticalPosition,
      GazeDirection.leftToRight =>
        sample.horizontalPosition == null ? null : 1.0 - sample.horizontalPosition!,
      GazeDirection.rightToLeft => sample.horizontalPosition,
    };
  }

  void processSample(GazeSample sample) {
    final now = sample.timestamp;
    final primary = _primaryOf(sample);
    if (primary == null) return;

    // 1. 眨眼及睁眼回弹保护窗：彻底拦截眼睑运动造成的假跳变
    if (sample.blink >= blinkThreshold) {
      _blinkGuardUntil = now.add(blinkGuardDuration);
      _medianWindow.clear();
      return;
    }
    if (_blinkGuardUntil != null && now.isBefore(_blinkGuardUntil!)) {
      return;
    }

    // 长时间闭眼或丢失人脸超过 600ms，重置未完成的停留计时
    if (_lastValidAt != null &&
        now.difference(_lastValidAt!) > const Duration(milliseconds: 600)) {
      _bottomEnterAt = null;
      _topEnterAt = null;
      _medianWindow.clear();
    }
    _lastValidAt = now;

    // 2. 3 帧中值滤波（削掉单帧毛刺）+ EMA 平滑
    final raw = primary.clamp(0.0, 1.0);
    _medianWindow.add(raw);
    if (_medianWindow.length > 3) {
      _medianWindow.removeAt(0);
    }
    final filtered = _median3(_medianWindow);

    final prevY = _smoothedY;
    _smoothedY = prevY == null
        ? filtered
        : emaAlpha * filtered + (1 - emaAlpha) * prevY;

    final prevPhase = _phase;

    switch (_phase) {
      case GazePhase.cooldown:
        if (now.difference(_phaseChangedAt) >= cooldownDuration) {
          _phase = GazePhase.idle;
          _bottomEnterAt = null;
          _topEnterAt = null;
          _armedY = null;
          _phaseChangedAt = now;
        }
        break;

      case GazePhase.idle:
        if (_smoothedY! >= bottomThreshold) {
          _bottomEnterAt ??= now;
          if (now.difference(_bottomEnterAt!) >= dwellDuration) {
            _phase = GazePhase.armed;
            _armedY = _smoothedY;
            _topEnterAt = null;
            _phaseChangedAt = now;
            onArmed?.call();
          }
        } else if (_smoothedY! < bottomThreshold - 0.08) {
          _bottomEnterAt = null;
        }
        break;

      case GazePhase.armed:
        final reachedAbsoluteTop = _smoothedY! <= topThreshold;
        final reachedRelativeJump =
            _armedY != null &&
            (_armedY! - _smoothedY!) >= minUpwardJump &&
            _smoothedY! <= (topThreshold + 0.14).clamp(0.30, 0.55);

        if (reachedAbsoluteTop || reachedRelativeJump) {
          _topEnterAt ??= now;
          if (now.difference(_topEnterAt!) >= topConfirmDuration) {
            _phase = GazePhase.cooldown;
            _phaseChangedAt = now;
            _bottomEnterAt = null;
            _topEnterAt = null;
            _armedY = null;
            onTriggerTurnPage();
          }
        } else {
          _topEnterAt = null;
          if (now.difference(_phaseChangedAt) >= armTimeout) {
            _phase = GazePhase.idle;
            _bottomEnterAt = null;
            _armedY = null;
            _phaseChangedAt = now;
          }
        }
        break;
    }

    final yChanged = prevY == null || (_smoothedY! - prevY).abs() > 0.002;
    if (prevPhase != _phase || _bottomEnterAt != null || yChanged) {
      notifyListeners();
    }
  }

  double _median3(List<double> values) {
    if (values.length == 1) return values[0];
    if (values.length == 2) return (values[0] + values[1]) * 0.5;
    final a = values[0], b = values[1], c = values[2];
    if ((a <= b && b <= c) || (c <= b && b <= a)) return b;
    if ((b <= a && a <= c) || (c <= a && a <= b)) return a;
    return c;
  }

  void reset() {
    _phase = GazePhase.idle;
    _bottomEnterAt = null;
    _topEnterAt = null;
    _armedY = null;
    _blinkGuardUntil = null;
    _medianWindow.clear();
    _phaseChangedAt = DateTime.now();
    notifyListeners();
  }
}
