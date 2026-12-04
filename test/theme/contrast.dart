import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

double _linearise(double channel) {
  return channel <= 0.04045
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}

/// WCAG 2.x relative luminance of [color].
double relativeLuminance(Color color) {
  return 0.2126 * _linearise(color.r) +
      0.7152 * _linearise(color.g) +
      0.0722 * _linearise(color.b);
}

/// WCAG 2.x contrast ratio between [a] and [b], from 1.0 up to 21.0.
double contrastRatio(Color a, Color b) {
  final double la = relativeLuminance(a);
  final double lb = relativeLuminance(b);
  final double lighter = math.max(la, lb);
  final double darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}
