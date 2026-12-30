import 'package:flutter_test/flutter_test.dart';
import 'package:pandareader/gaze/gaze_fsm.dart';

void main() {
  test('底部停留后出现待命提示，抬头确认后触发翻页', () {
    var turns = 0;
    var armed = 0;
    final fsm = GazeFsm(
      onTriggerTurnPage: () => turns++,
      onArmed: () => armed++,
      dwellDuration: const Duration(milliseconds: 400),
      topConfirmDuration: const Duration(milliseconds: 80),
      cooldownDuration: const Duration(milliseconds: 500),
    );
    var now = DateTime(2026, 1, 1);

    GazeSample sample(double y, {double blink = 0}) {
      now = now.add(const Duration(milliseconds: 50));
      return GazeSample(verticalPosition: y, blink: blink, timestamp: now);
    }

    for (var i = 0; i < 12; i++) {
      fsm.processSample(sample(0.9));
    }
    expect(armed, 1);
    expect(fsm.phase, GazePhase.armed);
    expect(turns, 0);

    for (var i = 0; i < 8; i++) {
      fsm.processSample(sample(0.15));
    }
    expect(turns, 1);
    expect(fsm.phase, GazePhase.cooldown);
  });

  test('眨眼保护窗内的视线跳变不会误触发', () {
    var turns = 0;
    final fsm = GazeFsm(
      onTriggerTurnPage: () => turns++,
      dwellDuration: const Duration(milliseconds: 300),
      topConfirmDuration: const Duration(milliseconds: 80),
    );
    var now = DateTime(2026, 1, 1);

    GazeSample sample(double y, {double blink = 0}) {
      now = now.add(const Duration(milliseconds: 50));
      return GazeSample(verticalPosition: y, blink: blink, timestamp: now);
    }

    for (var i = 0; i < 10; i++) {
      fsm.processSample(sample(0.9));
    }
    fsm.processSample(sample(0.1, blink: 0.9));
    for (var i = 0; i < 5; i++) {
      fsm.processSample(sample(0.1, blink: 0.5));
    }
    expect(turns, 0);
  });

  test('横向视线：看左待命、看右翻页', () {
    var turns = 0;
    final fsm = GazeFsm(
      direction: GazeDirection.leftToRight,
      onTriggerTurnPage: () => turns++,
      dwellDuration: const Duration(milliseconds: 300),
      topConfirmDuration: const Duration(milliseconds: 50),
    );
    var now = DateTime(2026, 1, 1);
    GazeSample sample(double x) {
      now = now.add(const Duration(milliseconds: 50));
      return GazeSample(
        verticalPosition: 0.5,
        horizontalPosition: x,
        timestamp: now,
      );
    }

    for (var i = 0; i < 12; i++) {
      fsm.processSample(sample(0.05));
    }
    expect(fsm.phase, GazePhase.armed);
    for (var i = 0; i < 8; i++) {
      fsm.processSample(sample(0.95));
    }
    expect(turns, 1);
  });

  test('横向视线：看右待命、看左翻页（日漫右→左）', () {
    var turns = 0;
    final fsm = GazeFsm(
      direction: GazeDirection.rightToLeft,
      onTriggerTurnPage: () => turns++,
      dwellDuration: const Duration(milliseconds: 300),
      topConfirmDuration: const Duration(milliseconds: 50),
    );
    var now = DateTime(2026, 1, 1);
    GazeSample sample(double x) {
      now = now.add(const Duration(milliseconds: 50));
      return GazeSample(
        verticalPosition: 0.5,
        horizontalPosition: x,
        timestamp: now,
      );
    }

    for (var i = 0; i < 12; i++) {
      fsm.processSample(sample(0.95));
    }
    expect(fsm.phase, GazePhase.armed);
    for (var i = 0; i < 8; i++) {
      fsm.processSample(sample(0.05));
    }
    expect(turns, 1);
  });
}
