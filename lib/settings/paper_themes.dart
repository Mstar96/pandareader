/// 纸张配色（ARGB 颜色值）
class PaperColors {
  const PaperColors({
    required this.background,
    required this.text,
    required this.link,
  });

  final int background;
  final int text;
  final int link;
}

/// 仿华为阅读的纸张配色方案
class PaperTheme {
  const PaperTheme({
    required this.name,
    required this.colors,
    required this.barColor,
    required this.isDark,
  });

  final String name;
  final PaperColors colors;
  final int barColor;
  final bool isDark;
}

const List<PaperTheme> paperThemes = [
  PaperTheme(
    name: '纸白',
    colors: PaperColors(
      background: 0xFFFFFFFF,
      text: 0xFF2C2C2C,
      link: 0xFF1A73E8,
    ),
    barColor: 0xFFF7F7F7,
    isDark: false,
  ),
  PaperTheme(
    name: '羊皮纸',
    colors: PaperColors(
      background: 0xFFF5EAD6,
      text: 0xFF4A3B2C,
      link: 0xFF8B5A2B,
    ),
    barColor: 0xFFEFE2CB,
    isDark: false,
  ),
  PaperTheme(
    name: '护眼绿',
    colors: PaperColors(
      background: 0xFFE2EFDE,
      text: 0xFF2E4030,
      link: 0xFF2E7D32,
    ),
    barColor: 0xFFD7E8D2,
    isDark: false,
  ),
  PaperTheme(
    name: '浅粉',
    colors: PaperColors(
      background: 0xFFF8E8E8,
      text: 0xFF4A3030,
      link: 0xFFA03E4A,
    ),
    barColor: 0xFFF2DADA,
    isDark: false,
  ),
  PaperTheme(
    name: '深夜',
    colors: PaperColors(
      background: 0xFF1A1A1A,
      text: 0xFFB8B8B8,
      link: 0xFF66B2FF,
    ),
    barColor: 0xFF242424,
    isDark: true,
  ),
];
