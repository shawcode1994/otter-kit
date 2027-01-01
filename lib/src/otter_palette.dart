import 'package:flutter/widgets.dart';

/// 水獭家族共享中性色令牌（v5.0.0，与 `otter-gametime` 的 `GtColors` 1:1 对齐）。
///
/// 各 App 在此中性骨架上叠加自己的品牌主色（Git 琥珀金 / GameTime 磁青 / Link 翡翠绿）。
@immutable
class OtterPalette {
  const OtterPalette({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.line,
    required this.hi,
    required this.mid,
    required this.lo,
  });

  final Brightness brightness;
  final Color canvas;
  final Color surface;
  final Color raised;
  final Color line;
  final Color hi;
  final Color mid;
  final Color lo;

  /// 深色底实心亮色块（青 / 金 / 薄荷）上的深墨字。
  static const ctaInk = Color(0xFF06141B);

  /// 亮色主题主文字墨色。
  static const ink = Color(0xFF1A1726);

  /// 暗色主题纸白字 / 深底实心色块上的反白字。
  static const paper = Color(0xFFF4F2FA);

  static const dark = OtterPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF0B0A14),
    surface: Color(0xFF13111E),
    raised: Color(0xFF1B1829),
    line: Color(0x12FFFFFF),
    hi: Color(0xFFF4F2FA),
    mid: Color(0xFFA09BB4),
    lo: Color(0xFF7F7A93),
  );

  static const light = OtterPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFF5F4F8),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    line: Color(0x1F17151F),
    hi: ink,
    mid: Color(0xFF4A4560),
    lo: Color(0xFF6A6580),
  );

  static OtterPalette of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  bool get isDark => brightness == Brightness.dark;

  /// 亮信号色作**文字 / 线条**压在主题底上时：亮色向 [ink] 压一档（40%）。
  /// 实心色块上的字请用 [onSolid]。
  Color inkOn(Color c) => isDark ? c : Color.lerp(c, ink, .4)!;

  /// 实心色块上的字 / 图标：亮底用 [ctaInk]，深底用 [paper]。
  Color onSolid(Color fill) =>
      fill.computeLuminance() > .45 ? ctaInk : paper;

  /// 无色相薄底 / 薄圈：夜 白 [dark] · 日 墨 `#17151F` [light]。
  Color veil(double dark, double light) => isDark
      ? Color.fromRGBO(255, 255, 255, dark)
      : Color.fromRGBO(23, 21, 31, light);

  /// 凸起控件的柔影：夜里靠亮度分层不投影，日里紫灰柔影。
  List<BoxShadow> get raiseShadow => isDark
      ? const []
      : const [
          BoxShadow(
            color: Color(0x383C3260),
            offset: Offset(0, 4),
            blurRadius: 10,
            spreadRadius: -6,
          ),
        ];

  /// 柔影色：夜 黑 [dark] · 日 紫灰 `60,50,96` [light]。
  Color shade(double dark, double light) => isDark
      ? Color.fromRGBO(0, 0, 0, dark)
      : Color.fromRGBO(60, 50, 96, light);
}
