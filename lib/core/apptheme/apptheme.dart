import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Static brand & status color constants.
class AppColors {
  const AppColors._();

  // ── Brand colors ────────────────────────────────────────────────────────
  // Business blue palette: trustworthy and B2B-appropriate, with strong
  // contrast for the app's data-dense ledger and report screens. The modern
  // structural styling (pill buttons, rounded cards, floating nav) is kept.
  static const Color primary = Color(0xFF0D47A1);
  static const Color primaryDark = Color(0xFF093378);
  static const Color primaryLight = Color(0xFF1976D2);
  static const Color accent = Color(0xFF1E88E5);

  /// Pale tint used behind headers / branded surfaces.
  static const Color brandSoft = Color(0xFFE8F0FB);
  static const Color brandSofter = Color(0xFFF4F7FC);

  // ── Status colors ───────────────────────────────────────────────────────
  static const Color warn = Color(0xFFDC2626);
  static const Color ok = Color(0xFF15803D);
  static const Color error = Color(0xFFEF4444);
  static const Color success = Color(0xFF10B981);
  static const Color info = Color(0xFF3B82F6);
  static const Color warning = Color(0xFFF59E0B);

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

  static const AppThemeColors light = AppThemeColors(
    background: Color(0xFFF4F7F6),
    card: Colors.white,
    surfaceLight: Color(0xFFF8FAFC),
    border: Color(0xFFE2E8F0),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF64748B),
    textTertiary: Color(0xFF94A3B8),
  );

  static const AppThemeColors dark = AppThemeColors(
    background: Color(0xFF0E1116),
    card: Color(0xFF1A1F27),
    surfaceLight: Color(0xFF232A34),
    border: Color(0xFF2C333E),
    textPrimary: Color(0xFFE8EDF3),
    textSecondary: Color(0xFF9AA6B2),
    textTertiary: Color(0xFF6C7684),
  );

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

/// Builds the light and dark [ThemeData] used by the root [MaterialApp].
class AppTheme {
  const AppTheme._();

  static ThemeData get light => _build(Brightness.light, AppThemeColors.light);
  static ThemeData get dark => _build(Brightness.dark, AppThemeColors.dark);

  static ThemeData _build(Brightness brightness, AppThemeColors colors) {
    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: brightness,
        ).copyWith(
          primary: AppColors.primary,
          // White text/icons sit on the brand blue.
          onPrimary: Colors.white,
          secondary: AppColors.accent,
          surface: colors.card,
          onSurface: colors.textPrimary,
          error: AppColors.error,
          outline: colors.border,
        );

    final base = ThemeData(brightness: brightness, useMaterial3: true);

    return base.copyWith(
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[colors],
      scaffoldBackgroundColor: colors.background,
      canvasColor: colors.background,
      dividerColor: colors.border,
      textTheme: GoogleFonts.poppinsTextTheme(
        base.textTheme,
      ).apply(bodyColor: colors.textPrimary, displayColor: colors.textPrimary),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.background,
        surfaceTintColor: colors.background,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        // Status-bar icon contrast. On iOS statusBarBrightness drives the
        // icon color; on a light background we want dark icons and vice versa.
        systemOverlayStyle: brightness == Brightness.light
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
      dialogTheme: DialogThemeData(backgroundColor: colors.card),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: colors.card),
      drawerTheme: DrawerThemeData(backgroundColor: colors.card),
      iconTheme: IconThemeData(color: colors.textPrimary),
      popupMenuTheme: PopupMenuThemeData(color: colors.card),

      // ── Component themes ──────────────────────────────────────────────
      // Pill-shaped buttons with white text on the brand blue. The rounded,
      // modern control shape is retained from the design refresh.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          side: const BorderSide(color: AppColors.primary, width: 1.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.primary,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      // Soft, borderless filled inputs with a pill-ish radius.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceLight,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.error, width: 1.5),
        ),
        hintStyle: TextStyle(color: colors.textTertiary),
        labelStyle: TextStyle(color: colors.textSecondary),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.surfaceLight,
        side: BorderSide.none,
        labelStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      // Floating nav bar with a blue active indicator pill (white icon when
      // selected, muted icon otherwise).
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
