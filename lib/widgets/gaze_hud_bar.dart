import 'package:material_ui/material_ui.dart';

import '../gaze/gaze_controller.dart';
import '../gaze/gaze_fsm.dart';

class GazeHudBar extends StatelessWidget {
  const GazeHudBar({
    super.key,
    required this.gaze,
    required this.turnCount,
    required this.onChanged,
  });

  final GazeController gaze;
  final int turnCount;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return gaze.isSupported
        ? _ArkitHudBar(gaze: gaze, turnCount: turnCount)
        : _SimulatorBar(gaze: gaze, turnCount: turnCount, onChanged: onChanged);
  }
}

class _ArkitHudBar extends StatelessWidget {
  const _ArkitHudBar({required this.gaze, required this.turnCount});

  final GazeController gaze;
  final int turnCount;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([gaze.fsm, gaze.arkit]),
      builder: (context, _) {
        final statusText = !gaze.active
            ? '眼动休眠'
            : !gaze.enabled || !gaze.arkit.isRunning
            ? '已暂停'
            : !gaze.arkit.faceTracked
            ? '未检测到人脸'
            : switch (gaze.fsm.phase) {
                GazePhase.idle => '阅读中',
                GazePhase.armed => '请看顶部!',
                GazePhase.cooldown => '翻页冷却',
              };
        final dotColor = !gaze.active || !gaze.enabled || !gaze.arkit.isRunning
            ? Colors.grey
            : !gaze.arkit.faceTracked
            ? Colors.redAccent
            : switch (gaze.fsm.phase) {
                GazePhase.idle => Colors.lightGreenAccent,
                GazePhase.armed => Colors.tealAccent,
                GazePhase.cooldown => Colors.amberAccent,
              };
        final canCalibrate = gaze.active && gaze.arkit.isRunning;
        final horizontal = gaze.effectiveDirection.isHorizontal;
        final rawText = horizontal
            ? 'X=${gaze.fsm.smoothedY.toStringAsFixed(2)} raw=${gaze.arkit.lastRawX.toStringAsFixed(2)}'
            : 'Y=${gaze.fsm.smoothedY.toStringAsFixed(2)} raw=${gaze.arkit.lastRawY.toStringAsFixed(2)}';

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
                  gaze.arkit.errorMessage ??
                      (gaze.active
                          ? '$statusText (#$turnCount) $rawText'
                          : statusText),
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: canCalibrate
                    ? (horizontal ? gaze.arkit.calibrateLeft : gaze.arkit.calibrateTop)
                    : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: Text(
                  horizontal ? '看左校准' : '看顶校准',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              TextButton(
                onPressed: canCalibrate
                    ? (horizontal ? gaze.arkit.calibrateRight : gaze.arkit.calibrateBottom)
                    : null,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: Text(
                  horizontal ? '看右校准' : '看底校准',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SimulatorBar extends StatelessWidget {
  const _SimulatorBar({
    required this.gaze,
    required this.turnCount,
    required this.onChanged,
  });

  final GazeController gaze;
  final int turnCount;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gaze.fsm,
      builder: (context, _) {
        final phaseLabel = switch (gaze.fsm.phase) {
          GazePhase.idle => 'IDLE 正常阅读',
          GazePhase.armed => 'ARMED 等待抬头',
          GazePhase.cooldown => 'COOLDOWN 冷却',
        };
        final phaseColor = switch (gaze.fsm.phase) {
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
                  color: gaze.enabled ? phaseColor : Colors.grey,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 148,
                child: Text(
                  '$phaseLabel (#$turnCount)',
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                gaze.effectiveDirection.isHorizontal ? '左' : '顶',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              Expanded(
                child: Slider(
                  value: gaze.simGazeY,
                  min: 0.0,
                  max: 1.0,
                  onChanged: gaze.enabled
                      ? (v) {
                          gaze.setSimGazeY(v);
                          onChanged();
                        }
                      : null,
                ),
              ),
              Text(
                gaze.effectiveDirection.isHorizontal ? '右' : '底',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(width: 8),
              Text(
                '${gaze.effectiveDirection.isHorizontal ? 'X' : 'Y'}=${gaze.fsm.smoothedY.toStringAsFixed(2)}',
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
