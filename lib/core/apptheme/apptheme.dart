import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Static brand & status color constants for the Quarry Manager design system.
///
/// High-contrast, outdoor-ready Material 3 palette: deep slate primary,
/// safety-amber accent, over a cool light-gray ground with white cards.
class AppColors {
  const AppColors._();

  // ── Brand colors ────────────────────────────────────────────────────────
  /// Deep slate/charcoal — app bars, headings, structural anchors.
  static const Color primary = Color(0xFF2B3036);

  /// Darkest charcoal — pressed/contrast foreground on amber.
  static const Color primaryDark = Color(0xFF171C22);

  /// Tonal slate container (primary-container).
  static const Color primaryLight = Color(0xFF42474E);

  /// Safety amber — primary CTAs, FAB, emphasized Load tab.
  static const Color accent = Color(0xFFF5A623);

  /// Deep charcoal text that sits on the amber accent (on-accent).
  static const Color onAccent = Color(0xFF171C22);

  /// Soft amber container behind branded surfaces / badges (accent-container).
  static const Color brandSoft = Color(0xFFFFEEDD);

  /// Lowest tonal surface for subtle branded fills (surface-container-low).
  static const Color brandSofter = Color(0xFFF3F4F5);

  // ── Status colors ───────────────────────────────────────────────────────
  /// Due / Cash Out / Delete.
  static const Color warn = Color(0xFFBF0715);

  /// Paid / Cash In.
  static const Color ok = Color(0xFF006E2D);

  /// Destructive / error red.
  static const Color error = Color(0xFFBF0715);

  /// Success green (Paid / inflow).
  static const Color success = Color(0xFF006E2D);

  /// Informational blue (e.g. UPI collection accents).
  static const Color info = Color(0xFF3B82F6);

  /// Partial / warning amber-brown (on-warning / secondary).
  static const Color warning = Color(0xFF835500);

  // ── Semantic containers (soft tinted backgrounds for chips/badges) ──────
  static const Color successContainer = Color(0xFFC5FFC8);
  static const Color onSuccessContainer = Color(0xFF002109);
  static const Color warningContainer = Color(0xFFFFEEDD);
  static const Color onWarningContainer = Color(0xFF452B00);
  static const Color errorContainer = Color(0xFFFFDAD6);
  static const Color onErrorContainer = Color(0xFF93000B);
  static const Color accentContainer = Color(0xFFFFEEDD);
  static const Color onAccentContainer = Color(0xFF452B00);
  static const Color secondary = Color(0xFF835500);
  static const Color secondaryContainer = Color(0xFFFFDDB4);
  static const Color onSecondaryContainer = Color(0xFF452B00);

  // ── Reference list / form tokens (Trucks redesign) ──────────────────────
  // Only the values the existing palette has no visual equivalent for.
  /// Soft 1px outline of reference cards.
  static const Color cardOutline = Color(0xFFD0D4DA);

  /// Dark 1px outline of reference form inputs (darker than cards).
  static const Color inputOutline = Color(0xFF3A3F47);

  /// Hairline divider inside reference cards.
  static const Color cardDivider = Color(0xFFE6E8EC);

  /// Muted secondary text on reference cards.
  static const Color textMuted = Color(0xFF5F6670);

  /// Input placeholder text.
  static const Color placeholder = Color(0xFF8A9099);

  /// Background of the "Service" status pill.
  static const Color serviceContainer = Color(0xFFFDE9DA);

  /// Muted text on the slate header, e.g. "12 vehicles".
  static const Color onPrimaryMuted = Color(0xFFB4B9C0);

  // ── Common status chip colors ─────────────────────────────────────────
  static const Color statusDraft = Color(0xFF9E9E9E);
  static const Color statusCancelled = Color(0xFF94A3B8);
}

/// Theme-aware semantic colors exposed via [ThemeExtension].
@immutable
class AppThemeColors extends ThemeExtension<AppThemeColors> {
  final Color background;
  final Color card;
  final Color surfaceLight;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;

  const AppThemeColors({
    required this.background,
    required this.card,
    required this.surfaceLight,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
  });

  // Light: cool light-gray ground, white cards, tonal input/chip containers,
  // crisp 1px outline-variant borders for outdoor separation.
  static const AppThemeColors light = AppThemeColors(
    background: Color(0xFFF5F6F7), // surface / page ground
    card: Color(0xFFFFFFFF), // surface-bright / elevated cards
    surfaceLight: Color(0xFFEDEEEF), // surface-container (inputs, chips)
    border: Color(0xFFC5C6CB), // outline-variant
    textPrimary: Color(0xFF191C1D), // on-surface
    textSecondary: Color(0xFF44474B), // on-surface-variant
    textTertiary: Color(0xFF5C5E62), // outline (hints)
  );

  // The Quarry Manager system is a light, outdoor-first design. Dark mode
  // intentionally mirrors the light palette so the look stays consistent
  // whichever mode the device requests.
  static const AppThemeColors dark = light;

  @override
  AppThemeColors copyWith({
    Color? background,
    Color? card,
    Color? surfaceLight,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
  }) {
    return AppThemeColors(
      background: background ?? this.background,
      card: card ?? this.card,
      surfaceLight: surfaceLight ?? this.surfaceLight,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
    );
  }

  @override
  AppThemeColors lerp(ThemeExtension<AppThemeColors>? other, double t) {
    if (other is! AppThemeColors) return this;
    return AppThemeColors(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      surfaceLight: Color.lerp(surfaceLight, other.surfaceLight, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
    );
  }
}

/// Convenient access to the app's semantic colors: `context.colors.card`.
extension AppThemeColorsContext on BuildContext {
  AppThemeColors get colors => Theme.of(this).extension<AppThemeColors>()!;
}

/// Shared corner radii from the design system (12px structural default).
class AppRadii {
  const AppRadii._();

  static const double sm = 8;
  static const double md = 12; // cards, inputs, buttons
  static const double lg = 16;
  static const double xl = 24; // bottom sheet top corners
  static const double full = 9999;
}

/// Builds the light and dark [ThemeData] used by the root [MaterialApp].
class AppTheme {
  const AppTheme._();

  /// Bundled in assets/fonts/inter (see pubspec `fonts:`).
  static const String _fontFamily = 'Inter';

  static ThemeData get light => _build(Brightness.light, AppThemeColors.light);

  /// Dark mode mirrors the light theme — same palette and light-brightness
  /// chrome — so the outdoor-first look is identical in either mode.
  static ThemeData get dark => _build(Brightness.light, AppThemeColors.light);

  static ThemeData _build(Brightness brightness, AppThemeColors colors) {
    final bool isLight = brightness == Brightness.light;

    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: brightness,
        ).copyWith(
          primary: AppColors.primary,
          onPrimary: Colors.white,
          primaryContainer: AppColors.primaryLight,
          onPrimaryContainer: Colors.white,
          secondary: AppColors.secondary,
          onSecondary: Colors.white,
          secondaryContainer: AppColors.secondaryContainer,
          onSecondaryContainer: AppColors.onSecondaryContainer,
          // Safety amber lives on the tertiary slot so M3 components that
          // reach for an accent pick up the brand amber.
          tertiary: AppColors.accent,
          onTertiary: AppColors.onAccent,
          tertiaryContainer: AppColors.accentContainer,
          onTertiaryContainer: AppColors.onAccentContainer,
          surface: colors.card,
          onSurface: colors.textPrimary,
          onSurfaceVariant: colors.textSecondary,
          error: AppColors.error,
          onError: Colors.white,
          errorContainer: AppColors.errorContainer,
          onErrorContainer: AppColors.onErrorContainer,
          outline: colors.textTertiary,
          outlineVariant: colors.border,
        );

    // fontFamily here also reaches text that does not come from textTheme
    // (buttons, chips, inputs), so every widget renders in Inter.
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: _fontFamily,
    );

    return base.copyWith(
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[colors],
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      dividerColor: colors.border,
      // Inter is bundled (pubspec fonts:), so no download is ever needed.
      textTheme: base.textTheme.apply(
        fontFamily: _fontFamily,
        bodyColor: colors.textPrimary,
        displayColor: colors.textPrimary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.background,
        surfaceTintColor: colors.background,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: _fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.15,
          color: colors.textPrimary,
        ),
        systemOverlayStyle: isLight
            ? const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.dark,
                statusBarBrightness: Brightness.light,
              )
            : const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
                statusBarBrightness: Brightness.dark,
              ),
      ),
      cardColor: colors.card,
      cardTheme: CardThemeData(
        color: colors.card,
        surfaceTintColor: colors.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(color: colors.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.card,
        surfaceTintColor: colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.card,
        surfaceTintColor: colors.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xl),
          ),
        ),
      ),
      drawerTheme: DrawerThemeData(backgroundColor: colors.card),
      iconTheme: IconThemeData(color: colors.textPrimary),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.card,
        surfaceTintColor: colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
      ),

      // ── Component themes ──────────────────────────────────────────────
      // Primary CTA = safety amber with deep charcoal text for sunlight
      // legibility. 12px corners, 48px min tap target.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.45),
          disabledForegroundColor: AppColors.onAccent.withValues(alpha: 0.6),
          elevation: 1,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          side: const BorderSide(color: AppColors.primary, width: 1.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.primary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
      ),
      // Filled inputs on a tonal container with a crisp 1px border; focus
      // reads in deep slate, errors in the status red. 12px corners.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceLight,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: const BorderSide(color: AppColors.error, width: 1.5),
        ),
        hintStyle: TextStyle(color: colors.textTertiary),
        labelStyle: TextStyle(color: colors.textSecondary),
      ),
      // Status/filter chips use full pill rounding.
      chipTheme: ChipThemeData(
        backgroundColor: colors.surfaceLight,
        side: BorderSide.none,
        labelStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        shape: const StadiumBorder(),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.card,
        indicatorColor: AppColors.primary,
        elevation: 0,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? Colors.white : colors.textSecondary,
            size: 24,
          );
        }),
      ),
    );
  }
}
