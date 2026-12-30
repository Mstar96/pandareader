import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../settings/reader_settings.dart';
import 'arkit_gaze_source.dart';
import 'gaze_fsm.dart';

/// 把眼动输入源（iOS ARKit / 桌面模拟滑块）、状态机、设置持久化整合在一起。
class GazeController {
  GazeController({
    required this.settings,
    required this.onTriggerTurnPage,
    GazeDirection? directionOverride,
  }) : directionOverride = directionOverride {
    _fsm = GazeFsm(
      direction: directionOverride ?? settings.gazeDirection,
      onTriggerTurnPage: onTriggerTurnPage,
      onArmed: _handleArmedFeedback,
    );
    _arkit = ArkitGazeSource()..onCalibrationChanged = _persistCalibration;
    applySettings();
  }

  late final GazeFsm _fsm;
  late final ArkitGazeSource _arkit;
  final ReaderSettings settings;
  final VoidCallback onTriggerTurnPage;
  GazeDirection? directionOverride;

  GazeDirection get effectiveDirection =>
      directionOverride ?? settings.gazeDirection;

  bool enabled = true;
  bool active = false;
  bool appResumed = true;
  double simGazeY = 0.5;
  Timer? _simTimer;

  GazeFsm get fsm => _fsm;
  ArkitGazeSource get arkit => _arkit;
  bool get isSupported => _arkit.isSupported;

  void applySettings() {
    _fsm.updateConfig(
      direction: effectiveDirection,
      bottomThreshold: settings.bottomThreshold,
      topThreshold: settings.topThreshold,
      dwellDuration: Duration(milliseconds: settings.dwellMs),
      cooldownDuration: Duration(milliseconds: settings.cooldownMs),
    );
    _arkit.applySettings(
      topAnchor: settings.topRawAnchor,
      bottomAnchor: settings.bottomRawAnchor,
      leftAnchor: settings.leftRawAnchor,
      rightAnchor: settings.rightRawAnchor,
      autoAdapt: settings.autoAdaptEnabled,
    );
  }

  void _persistCalibration() {
    settings.topRawAnchor = _arkit.topRawAnchor;
    settings.bottomRawAnchor = _arkit.bottomRawAnchor;
    settings.leftRawAnchor = _arkit.leftRawAnchor;
    settings.rightRawAnchor = _arkit.rightRawAnchor;
    settings.save();
  }

  void _handleArmedFeedback() {
    if (!settings.hapticOnArmed || kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android) {
      HapticFeedback.selectionClick();
    }
  }

  void _onGazeSample(GazeSample sample) {
    if (!active) return;
    _fsm.processSample(sample);
  }

  Future<bool> initialize() async {
    final supported = await _arkit.checkSupport();
    if (!supported) {
      _simTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
        if (active && enabled && settings.showControlBar) {
          _fsm.processSample(
            effectiveDirection.isHorizontal
                ? GazeSample(
                    verticalPosition: 0.5,
                    horizontalPosition: simGazeY,
                  )
                : GazeSample(verticalPosition: simGazeY),
          );
        }
      });
    }
    syncState();
    return supported;
  }

  Future<void> syncState() async {
    final shouldRun = appResumed && active && enabled;
    if (_arkit.isSupported) {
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
    } else if (!shouldRun) {
      _fsm.reset();
    }
  }

  void setActive(bool value) {
    if (active == value) return;
    active = value;
    syncState();
  }

  void setEnabled(bool value) {
    enabled = value;
    syncState();
  }

  void onLifecycleChanged(AppLifecycleState state) {
    appResumed = state == AppLifecycleState.resumed;
    syncState();
  }

  void setDirection(GazeDirection direction, {bool forBook = false}) {
    if (forBook) {
      directionOverride = direction;
    } else {
      directionOverride = null;
      settings.gazeDirection = direction;
    }
    applySettings();
    simGazeY = 0.5;
    settings.save();
  }

  void setSimGazeY(double value) {
    simGazeY = value.clamp(0.0, 1.0);
  }

  void reset() => _fsm.reset();

  void dispose() {
    _simTimer?.cancel();
    _arkit.dispose();
    _fsm.dispose();
  }
}
