import 'package:arcana_ebook_reader/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

/// Legacy colour constants, kept until each screen reads the theme instead.
///
/// A `static const` cannot read the theme, so every member keeps today's
/// value and names the [ColorScheme] role its callers move to.
class CustomColors {
  // ─────────────────── Brand colors ───────────────────

  /// Deep‑navy shown in the logo’s backdrop; the theme seed.
  @Deprecated('Use Theme.of(context).colorScheme.primary')
  static const Color primary = kSeed;

  @Deprecated('Use Theme.of(context).colorScheme.primaryContainer')
  static const Color primaryDark = Color(0xFF1A2840);

  /// Sparkle blue for info states / interactive focus
  @Deprecated('Use Theme.of(context).colorScheme.secondary')
  static const Color info = Color(0xFFA1D4F9);

  // ─────────────────── Surfaces & backgrounds ───────────────────

  @Deprecated('Use Theme.of(context).colorScheme.surface')
  static const Color background = Color(0xFFFFFFFF);

  @Deprecated('Use Theme.of(context).colorScheme.surfaceContainerLow')
  static const Color backgroundSecondary = Color(0xFFF9FAFB);

  // ─────────────────── Text ───────────────────

  @Deprecated('Use Theme.of(context).colorScheme.onSurface')
  static const Color textPrimary = Color(0xFF111827);

  @Deprecated('Use Theme.of(context).colorScheme.onSurfaceVariant')
  static const Color textSecondary = Color(0xFF6B7280);

  @Deprecated('Use Theme.of(context).colorScheme.onSurfaceVariant')
  static const Color textTertiary = Color(0xFF9CA3AF);

  @Deprecated('Use Theme.of(context).colorScheme.onPrimary')
  static const Color textOnPrimary = Color(0xFFFFFFFF);

  // ─────────────────── Semantic states ───────────────────

  @Deprecated(
    'Use Theme.of(context).colorScheme.primary, with an icon or label '
    '(ColorScheme has no success role)',
  )
  static const Color success = Color(0xFF10B981);

  @Deprecated('Use Theme.of(context).colorScheme.onErrorContainer')
  static const Color warning = Color(0xFFF59E0B);

  @Deprecated('Use Theme.of(context).colorScheme.error')
  static const Color error = Color(0xFFEF4444);

  // ─────────────────── Cards / elevation ───────────────────

  /// Parchment tone from the scroll
  @Deprecated('Use Theme.of(context).colorScheme.surfaceContainerLow')
  static const Color cardBackground = Color(0xFFF4E9DC);

  @Deprecated('Use Theme.of(context).colorScheme.shadow')
  static const Color cardShadow = Color(0x1A000000);

  @Deprecated('Use Theme.of(context).colorScheme.outlineVariant')
  static const Color divider = Color(0xFFE5E7EB);

  // ─────────────────── Helper methods ───────────────────
  static Color _withOpacity(Color c, double opacity) =>
      c.withValues(alpha: opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.primary.withValues(alpha: opacity)',
  )
  static Color primaryWithOpacity(double opacity) =>
      _withOpacity(primary, opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.onPrimary.withValues(alpha: opacity)',
  )
  static Color textOnPrimaryWithOpacity(double opacity) =>
      _withOpacity(textOnPrimary, opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.surfaceContainerLow'
    '.withValues(alpha: opacity)',
  )
  static Color backgroundSecondaryWithOpacity(double opacity) =>
      _withOpacity(backgroundSecondary, opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.outlineVariant'
    '.withValues(alpha: opacity)',
  )
  static Color dividerWithOpacity(double opacity) =>
      _withOpacity(divider, opacity);

  @Deprecated('Use Theme.of(context).colorScheme.errorContainer')
  static Color warningWithOpacity(double opacity) =>
      _withOpacity(warning, opacity);

  @Deprecated('Use Theme.of(context).colorScheme.secondaryContainer')
  static Color infoWithOpacity(double opacity) => _withOpacity(info, opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.onSurfaceVariant'
    '.withValues(alpha: opacity)',
  )
  static Color textTertiaryWithOpacity(double opacity) =>
      _withOpacity(textTertiary, opacity);

  @Deprecated(
    'Use Theme.of(context).colorScheme.shadow.withValues(alpha: opacity)',
  )
  static Color blackWithOpacity(double opacity) =>
      _withOpacity(Colors.black, opacity);

  @Deprecated(
    'Use color.withValues(alpha: opacity) on a colorScheme role, '
    'e.g. Theme.of(context).colorScheme.primary',
  )
  static Color dynamicWithOpacity(Color? color, double opacity) =>
      _withOpacity(color ?? primary, opacity);
}
