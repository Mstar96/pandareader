import 'package:shared_preferences/shared_preferences.dart';

import '../weread/weread_scripts.dart';

class ReaderSettings {
  static const _kTurnMode = 'pr_turn_mode';
  static const _kTopRawAnchor = 'pr_top_raw_anchor';
  static const _kBottomRawAnchor = 'pr_bottom_raw_anchor';
  static const _kAutoAdapt = 'pr_auto_adapt';
  static const _kBottomThreshold = 'pr_bottom_threshold';
  static const _kTopThreshold = 'pr_top_threshold';
  static const _kDwellMs = 'pr_dwell_ms';
  static const _kCooldownMs = 'pr_cooldown_ms';
  static const _kHapticOnArmed = 'pr_haptic_on_armed';
  static const _kShowControlBar = 'pr_show_control_bar';

  WeReadTurnMode turnMode;
  double topRawAnchor;
  double bottomRawAnchor;
  bool autoAdaptEnabled;

  double bottomThreshold;
  double topThreshold;
  int dwellMs;
  int cooldownMs;
  bool hapticOnArmed;
  bool showControlBar;

  ReaderSettings({
    this.turnMode = WeReadTurnMode.scroll,
    this.topRawAnchor = 0.08,
    this.bottomRawAnchor = 0.52,
    this.autoAdaptEnabled = true,
    this.bottomThreshold = 0.76,
    this.topThreshold = 0.32,
    this.dwellMs = 450,
    this.cooldownMs = 1200,
    this.hapticOnArmed = true,
    this.showControlBar = true,
  });

  static Future<ReaderSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final modeStr = prefs.getString(_kTurnMode);
    final mode = modeStr == 'paged'
        ? WeReadTurnMode.paged
        : WeReadTurnMode.scroll;

    return ReaderSettings(
      turnMode: mode,
      topRawAnchor: prefs.getDouble(_kTopRawAnchor) ?? 0.08,
      bottomRawAnchor: prefs.getDouble(_kBottomRawAnchor) ?? 0.52,
      autoAdaptEnabled: prefs.getBool(_kAutoAdapt) ?? true,
      bottomThreshold: prefs.getDouble(_kBottomThreshold) ?? 0.76,
      topThreshold: prefs.getDouble(_kTopThreshold) ?? 0.32,
      dwellMs: prefs.getInt(_kDwellMs) ?? 450,
      cooldownMs: prefs.getInt(_kCooldownMs) ?? 1200,
      hapticOnArmed: prefs.getBool(_kHapticOnArmed) ?? true,
      showControlBar: prefs.getBool(_kShowControlBar) ?? true,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(
        _kTurnMode,
        turnMode == WeReadTurnMode.paged ? 'paged' : 'scroll',
      ),
      prefs.setDouble(_kTopRawAnchor, topRawAnchor),
      prefs.setDouble(_kBottomRawAnchor, bottomRawAnchor),
      prefs.setBool(_kAutoAdapt, autoAdaptEnabled),
      prefs.setDouble(_kBottomThreshold, bottomThreshold),
      prefs.setDouble(_kTopThreshold, topThreshold),
      prefs.setInt(_kDwellMs, dwellMs),
      prefs.setInt(_kCooldownMs, cooldownMs),
      prefs.setBool(_kHapticOnArmed, hapticOnArmed),
      prefs.setBool(_kShowControlBar, showControlBar),
    ]);
  }

  void resetDefaults() {
    topRawAnchor = 0.08;
    bottomRawAnchor = 0.52;
    autoAdaptEnabled = true;
    bottomThreshold = 0.76;
    topThreshold = 0.32;
    dwellMs = 450;
    cooldownMs = 1200;
    hapticOnArmed = true;
  }
}
