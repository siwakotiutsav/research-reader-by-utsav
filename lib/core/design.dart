import 'package:flutter/material.dart';

ThemeData design(Brightness light, {bool contrast = false}) {
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff13695d),
    brightness: light,
    contrastLevel: contrast ? 1 : 0,
  );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    dividerTheme: DividerThemeData(color: colors.outlineVariant, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

class ReaderApp extends StatelessWidget {
  const ReaderApp(this.home, {super.key, this.mode = ThemeMode.system});
  final Widget home;
  final ThemeMode mode;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Research Reader',
    debugShowCheckedModeBanner: false,
    themeMode: mode,
    theme: design(Brightness.light),
    darkTheme: design(Brightness.dark),
    highContrastTheme: design(Brightness.light, contrast: true),
    highContrastDarkTheme: design(Brightness.dark, contrast: true),
    home: home,
  );
}
