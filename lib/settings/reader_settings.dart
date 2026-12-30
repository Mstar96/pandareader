import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../gaze/gaze_fsm.dart';
import 'paper_themes.dart';

enum PageMode {
  paged, // 左右翻页
  scroll, // 上下滚动
}

enum ContentFont {
  serif, // 宋体 / 书卷风
  sans, // 黑体 / 无衬线
}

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

  static const _kPaperTheme = 'pr_paper_theme';
  static const _kFontSize = 'pr_font_size';
  static const _kLineHeight = 'pr_line_height';
  static const _kParagraphSpacing = 'pr_paragraph_spacing';
  static const _kTextIndent = 'pr_text_indent';
  static const _kHorizontalMargin = 'pr_horizontal_margin';
  static const _kFontFamily = 'pr_font_family';
  static const _kGazeDirection = 'pr_gaze_direction';
  static const _kLeftRawAnchor = 'pr_left_raw_anchor';
  static const _kRightRawAnchor = 'pr_right_raw_anchor';
  static const _kBookDirections = 'pr_book_directions';

  // 眼动追踪与校准
  GazeDirection gazeDirection;
  double topRawAnchor;
  double bottomRawAnchor;
  double leftRawAnchor;
  double rightRawAnchor;
  bool autoAdaptEnabled;
  Map<String, String> bookGazeDirections;
  double bottomThreshold;
  double topThreshold;
  int dwellMs;
  int cooldownMs;
  bool hapticOnArmed;
  bool showControlBar;

  // 阅读排版
  PageMode pageMode;
  int paperThemeIndex;
  double fontSize;
  double lineHeight;
  double paragraphSpacing;
  double textIndent;
  double horizontalMargin;
  ContentFont contentFont;

  ReaderSettings({
    this.gazeDirection = GazeDirection.downToUp,
    this.topRawAnchor = 0.08,
    this.bottomRawAnchor = 0.52,
    this.leftRawAnchor = -0.30,
    this.rightRawAnchor = 0.30,
    this.autoAdaptEnabled = true,
    this.bookGazeDirections = const {},
    this.bottomThreshold = 0.76,
    this.topThreshold = 0.32,
    this.dwellMs = 450,
    this.cooldownMs = 1200,
    this.hapticOnArmed = true,
    this.showControlBar = true,
    this.pageMode = PageMode.paged,
    this.paperThemeIndex = 1,
    this.fontSize = 18,
    this.lineHeight = 1.75,
    this.paragraphSpacing = 0.45,
    this.textIndent = 2.0,
    this.horizontalMargin = 24,
    this.contentFont = ContentFont.serif,
  });

  PaperTheme get paperTheme =>
      paperThemes[paperThemeIndex.clamp(0, paperThemes.length - 1).toInt()];

  GazeDirection directionFor(String fileName) {
    final name = bookGazeDirections[fileName];
    if (name != null) {
      for (final value in GazeDirection.values) {
        if (value.name == name) return value;
      }
    }
    return gazeDirection;
  }

  void setDirectionFor(String fileName, GazeDirection direction) {
    if (direction == gazeDirection) {
      bookGazeDirections.remove(fileName);
    } else {
      bookGazeDirections[fileName] = direction.name;
    }
  }

  static Future<ReaderSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final directionName = prefs.getString(_kGazeDirection);
    GazeDirection direction = GazeDirection.downToUp;
    for (final value in GazeDirection.values) {
      if (value.name == directionName) direction = value;
    }
    Map<String, String> bookDirections = {};
    try {
      final decoded = jsonDecode(prefs.getString(_kBookDirections) ?? '{}');
      if (decoded is Map<String, dynamic>) {
        bookDirections = decoded.map(
          (key, value) => MapEntry(key, value.toString()),
        );
      }
    } catch (_) {}

    return ReaderSettings(
      gazeDirection: direction,
      topRawAnchor: prefs.getDouble(_kTopRawAnchor) ?? 0.08,
      bottomRawAnchor: prefs.getDouble(_kBottomRawAnchor) ?? 0.52,
      leftRawAnchor: prefs.getDouble(_kLeftRawAnchor) ?? -0.30,
      rightRawAnchor: prefs.getDouble(_kRightRawAnchor) ?? 0.30,
      bookGazeDirections: bookDirections,
      autoAdaptEnabled: prefs.getBool(_kAutoAdapt) ?? true,
      bottomThreshold: prefs.getDouble(_kBottomThreshold) ?? 0.76,
      topThreshold: prefs.getDouble(_kTopThreshold) ?? 0.32,
      dwellMs: prefs.getInt(_kDwellMs) ?? 450,
      cooldownMs: prefs.getInt(_kCooldownMs) ?? 1200,
      hapticOnArmed: prefs.getBool(_kHapticOnArmed) ?? true,
      showControlBar: prefs.getBool(_kShowControlBar) ?? true,
      pageMode: prefs.getString(_kTurnMode) == 'scroll'
          ? PageMode.scroll
          : PageMode.paged,
      paperThemeIndex: prefs.getInt(_kPaperTheme) ?? 1,
      fontSize: prefs.getDouble(_kFontSize) ?? 18,
      lineHeight: prefs.getDouble(_kLineHeight) ?? 1.75,
      paragraphSpacing: prefs.getDouble(_kParagraphSpacing) ?? 0.45,
      textIndent: prefs.getDouble(_kTextIndent) ?? 2.0,
      horizontalMargin: prefs.getDouble(_kHorizontalMargin) ?? 24,
      contentFont: prefs.getString(_kFontFamily) == 'sans'
          ? ContentFont.sans
          : ContentFont.serif,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(
        _kTurnMode,
        pageMode == PageMode.scroll ? 'scroll' : 'paged',
      ),
      prefs.setString(_kGazeDirection, gazeDirection.name),
      prefs.setString(_kBookDirections, jsonEncode(bookGazeDirections)),
      prefs.setDouble(_kTopRawAnchor, topRawAnchor),
      prefs.setDouble(_kBottomRawAnchor, bottomRawAnchor),
      prefs.setDouble(_kLeftRawAnchor, leftRawAnchor),
      prefs.setDouble(_kRightRawAnchor, rightRawAnchor),
      prefs.setBool(_kAutoAdapt, autoAdaptEnabled),
      prefs.setDouble(_kBottomThreshold, bottomThreshold),
      prefs.setDouble(_kTopThreshold, topThreshold),
      prefs.setInt(_kDwellMs, dwellMs),
      prefs.setInt(_kCooldownMs, cooldownMs),
      prefs.setBool(_kHapticOnArmed, hapticOnArmed),
      prefs.setBool(_kShowControlBar, showControlBar),
      prefs.setInt(_kPaperTheme, paperThemeIndex),
      prefs.setDouble(_kFontSize, fontSize),
      prefs.setDouble(_kLineHeight, lineHeight),
      prefs.setDouble(_kParagraphSpacing, paragraphSpacing),
      prefs.setDouble(_kTextIndent, textIndent),
      prefs.setDouble(_kHorizontalMargin, horizontalMargin),
      prefs.setString(
        _kFontFamily,
        contentFont == ContentFont.sans ? 'sans' : 'serif',
      ),
    ]);
  }

  void resetGazeDefaults() {
    gazeDirection = GazeDirection.downToUp;
    topRawAnchor = 0.08;
    bottomRawAnchor = 0.52;
    leftRawAnchor = -0.30;
    rightRawAnchor = 0.30;
    autoAdaptEnabled = true;
    bottomThreshold = 0.76;
    topThreshold = 0.32;
    dwellMs = 450;
    cooldownMs = 1200;
    hapticOnArmed = true;
  }

  void resetTypographyDefaults() {
    pageMode = PageMode.paged;
    paperThemeIndex = 1;
    fontSize = 18;
    lineHeight = 1.75;
    paragraphSpacing = 0.45;
    textIndent = 2.0;
    horizontalMargin = 24;
    contentFont = ContentFont.serif;
  }
}
