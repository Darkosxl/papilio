import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Two typefaces, ground, ink, nothing else: as in the design.
///
/// The inks are the prototype's oklch(L 0.015 250), turned into sRGB once with
/// the standard OKLab matrices (oklab -> linear sRGB -> gamma).
const ground = Color(0xFFDFE4D8);
const ink = Color(0xFF151B21); // L 0.22
const ink2 = Color(0xFF3C434A); // L 0.38, second voice: the lines under the titles
const ink3 = Color(0xFF555C63); // L 0.47, third voice: small labels
const rule = Color(0x29151B21); // ink at 16%
const paper = Color(0xFFFFFFFF); // under the pages of a PDF, which are printed for white

/// Jost. Without [height] the line is as high as the font asks, as in the CSS.
TextStyle sans(double size, {double? height, Color color = ink, double weight = 400, double spacing = 0}) => TextStyle(
      fontFamily: 'Jost',
      fontSize: size,
      height: height,
      color: color,
      fontWeight: _weight(weight),
      fontVariations: [FontVariation('wght', weight)],
      letterSpacing: spacing * size,
      leadingDistribution: TextLeadingDistribution.even,
      decoration: TextDecoration.none,
    );

/// Literata, with the optical size the prototype sets.
TextStyle serif(double size,
        {double? height, Color color = ink, double weight = 400, double optical = 14, double spacing = 0, bool oldNumbers = false}) =>
    TextStyle(
      fontFamily: 'Literata',
      fontSize: size,
      height: height,
      color: color,
      fontWeight: _weight(weight),
      fontVariations: [FontVariation('wght', weight), FontVariation('opsz', optical)],
      fontFeatures: oldNumbers ? const [FontFeature.oldstyleFigures()] : const [],
      letterSpacing: spacing * size,
      leadingDistribution: TextLeadingDistribution.even,
      decoration: TextDecoration.none,
    );

/// A variable font is steered by its axis; the plain weight is told too, for
/// the system's bold-text setting and for fallback fonts.
FontWeight _weight(double w) => FontWeight.values[(w / 100).round() - 1];

TextStyle heavier(TextStyle s, double weight) => s.copyWith(
      fontWeight: _weight(weight),
      fontVariations: [
        FontVariation('wght', weight),
        for (final v in s.fontVariations ?? const <FontVariation>[])
          if (v.axis != 'wght') v,
      ],
    );

final kicker = sans(13, color: ink2, spacing: .1);
final small = sans(11, color: ink3, spacing: .09);
final label = sans(12, weight: 500, spacing: .1);
final reading = serif(17.5, height: 1.64, oldNumbers: true);
final rowTitle = serif(16.5, height: 1.27, weight: 500, optical: 18, spacing: -.003);

final theme = ThemeData(
  brightness: Brightness.light,
  scaffoldBackgroundColor: ground,
  canvasColor: ground,
  splashFactory: NoSplash.splashFactory,
  highlightColor: const Color(0x00000000),
  colorScheme: const ColorScheme.light(primary: ink, onPrimary: ground, surface: ground, onSurface: ink),
  textSelectionTheme: const TextSelectionThemeData(cursorColor: ink, selectionColor: Color(0x33151B21), selectionHandleColor: ink),
  cupertinoOverrideTheme: const CupertinoThemeData(primaryColor: ink, scaffoldBackgroundColor: ground),
);

const statusBar = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarBrightness: Brightness.light,
  statusBarIconBrightness: Brightness.dark,
  systemNavigationBarColor: ground,
  systemNavigationBarIconBrightness: Brightness.dark,
);
