import 'package:flutter/material.dart';

/// Matches TS `themeMode`: light | dark | system.
enum BlobThemeMode { light, dark, system }

/// Neutral colours of the editors, the same values as the Blob website.
///
/// The `glass…` names are from the first release, when panels were frosted. They are flat now.
class BlobChromeColors {
  const BlobChromeColors({
    required this.foreground,
    required this.muted,
    required this.glass,
    required this.glassSolid,
    required this.glassBorder,
    required this.btn,
    required this.btnBorder,
  });

  final Color foreground;
  final Color muted;
  final Color glass;
  final Color glassSolid;
  final Color glassBorder;
  final Color btn;
  final Color btnBorder;

  /// Panels.
  Color get surface => glass;

  /// Behind everything.
  Color get background => glassSolid;

  /// Buttons and swatches.
  Color get control => btn;

  /// Slider tracks and field borders.
  Color get line => btnBorder;

  bool get isDark =>
      ThemeData.estimateBrightnessForColor(glassSolid) == Brightness.dark;

  static const light = BlobChromeColors(
    foreground: Color(0xFF000000),
    muted: Color(0xFF595959),
    glass: Color(0xFFF5F5F5),
    glassSolid: Color(0xFFFFFFFF),
    glassBorder: Color(0x33000000),
    btn: Color(0xFFE8E8E8),
    btnBorder: Color(0x33000000),
  );

  static const dark = BlobChromeColors(
    foreground: Color(0xFFFFFFFF),
    muted: Color(0xB3FFFFFF),
    glass: Color(0xFF1A1A1A),
    glassSolid: Color(0xFF000000),
    glassBorder: Color(0x33FFFFFF),
    btn: Color(0xFF383838),
    btnBorder: Color(0x33FFFFFF),
  );

  static BlobChromeColors resolve(BlobThemeMode mode, Brightness platform) {
    final darkMode = mode == BlobThemeMode.dark ||
        (mode == BlobThemeMode.system && platform == Brightness.dark);
    return darkMode ? dark : light;
  }
}

/// Flat panel. The name is from the first release, when it was frosted.
class BlobGlass extends StatelessWidget {
  const BlobGlass({
    super.key,
    required this.colors,
    required this.borderRadius,
    required this.child,
    this.padding,
  });

  final BlobChromeColors colors;
  final BorderRadius borderRadius;
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: borderRadius,
        ),
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      );
}
