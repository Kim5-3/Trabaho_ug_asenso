import 'package:flutter/material.dart';

/// Design system for Trabaho ug Asenso: a public-service portal for Cabadbaran City.
///
/// Colour roles (from the project brief):
/// - navy `#073B4C`: primary actions, headings, brand.
/// - teal `#0B3D46`: the strong navigation surfaces (sidebar, hero, auth panel).
/// - blue `#1261A0`: links, information, secondary emphasis.
/// - green `#159957`: success and positive status (fills and icons; [AppColors.successText] for text).
/// - gold `#F4C542`: brand highlight and the current-page marker. Never used as text on white.
/// - white surfaces on a light `#F4F7FA` background; text `#172B3A`, muted `#64748B`.
///
/// Type: Archivo SemiExpanded for headings (wide, signage-like, readable at size), Atkinson Hyperlegible
/// for everything people read (designed for low-vision readers). Both are bundled (OFL), no font service.
class AppColors {
  static const navy = Color(0xFF073B4C);
  static const teal = Color(0xFF0B3D46);
  static const blue = Color(0xFF1261A0);
  static const green = Color(0xFF159957);
  static const gold = Color(0xFFF4C542);
  static const white = Colors.white;
  static const background = Color(0xFFF4F7FA);
  static const text = Color(0xFF172B3A);
  static const textMuted = Color(0xFF64748B);

  // Supporting shades derived from the palette.
  static const navyDark = Color(0xFF052C39); // pressed states, footer
  static const tealDark = Color(0xFF082E35); // sidebar
  static const blueSoft = Color(0xFFE7F0F8); // info backgrounds
  static const greenSoft = Color(0xFFE3F4EB); // success backgrounds
  static const goldSoft = Color(0xFFFDF5D9); // highlight backgrounds
  static const successText = Color(0xFF0E7A44); // green dark enough for text on white (5.4:1)
  static const border = Color(0xFFE2E8F0);
  static const borderStrong = Color(0xFFCBD5E1); // input outlines
  static const surface = white;
  static const surfaceAlt = Color(0xFFF8FAFC); // table headers, quiet panels

  static const amber = Color(0xFF8F5A06); // pending / needs attention, as text
  static const amberSoft = Color(0xFFFDF1DC);
  static const danger = Color(0xFFB42318);
  static const dangerSoft = Color(0xFFFDECEA);
  static const success = successText;

  // Earlier names, kept so every screen picks up the palette.
  static const ink = navy;
  static const inkDark = text;
  static const river = blue;
  static const signal = gold;
  static const mist = background;
  static const paper = white;
  static const rule = border;
}

class AppSpacing {
  static const xs = 4.0, sm = 8.0, md = 16.0, lg = 24.0, xl = 32.0, xxl = 48.0, xxxl = 72.0;
  static const radius = 12.0; // cards, panels, dialogs
  static const radiusControl = 8.0; // buttons, inputs, chips
}

class AppFonts {
  static const heading = 'ArchivoSemiExpanded';
  static const display = heading;
  static const body = 'Atkinson';
}

/// Soft card shadow used by every raised surface.
const appShadow = [
  BoxShadow(color: Color(0x0F0F2A3A), blurRadius: 3, offset: Offset(0, 1)),
  BoxShadow(color: Color(0x0A0F2A3A), blurRadius: 12, offset: Offset(0, 4)),
];
const appShadowRaised = [
  BoxShadow(color: Color(0x140F2A3A), blurRadius: 6, offset: Offset(0, 2)),
  BoxShadow(color: Color(0x140F2A3A), blurRadius: 24, offset: Offset(0, 10)),
];

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.navy,
    primary: AppColors.navy,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFFD6E6EC),
    onPrimaryContainer: AppColors.navy,
    secondary: AppColors.blue,
    onSecondary: Colors.white,
    secondaryContainer: const Color(0xFFDCE9F5), // tonal buttons, selected chips
    onSecondaryContainer: AppColors.navy,
    tertiary: AppColors.green,
    surface: AppColors.surface,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.textMuted,
    outline: AppColors.borderStrong,
    outlineVariant: AppColors.border,
    error: AppColors.danger,
  );
  final radius = BorderRadius.circular(AppSpacing.radius);
  final control = BorderRadius.circular(AppSpacing.radiusControl);
  const heading = TextStyle(fontFamily: AppFonts.heading, color: AppColors.text, letterSpacing: -0.2);
  const buttonText = TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 15, letterSpacing: 0.1);
  final focusRing = WidgetStateProperty.resolveWith<BorderSide?>(
    (s) => s.contains(WidgetState.focused) ? const BorderSide(color: AppColors.gold, width: 3) : null,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: AppFonts.body,
    scaffoldBackgroundColor: AppColors.background,
    visualDensity: VisualDensity.standard,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.navy,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: AppColors.border)),
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: AppFonts.heading, fontWeight: FontWeight.w700, fontSize: 18, color: AppColors.text),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x400F2A3A),
      elevation: 0.6,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius, side: const BorderSide(color: AppColors.border)),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.border, space: 1),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.navy,
      titleTextStyle: TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 15.5, color: AppColors.text),
      subtitleTextStyle: TextStyle(fontFamily: AppFonts.body, fontSize: 14, color: AppColors.textMuted, height: 1.4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      labelStyle: const TextStyle(color: AppColors.textMuted),
      floatingLabelStyle: WidgetStateTextStyle.resolveWith((s) => TextStyle(
            color: s.contains(WidgetState.error) ? AppColors.danger : (s.contains(WidgetState.focused) ? AppColors.navy : AppColors.textMuted),
            fontWeight: FontWeight.w700,
          )),
      hintStyle: const TextStyle(color: Color(0xFF8A97A8)),
      prefixIconColor: AppColors.textMuted,
      suffixIconColor: AppColors.textMuted,
      border: OutlineInputBorder(borderRadius: control, borderSide: const BorderSide(color: AppColors.borderStrong)),
      enabledBorder: OutlineInputBorder(borderRadius: control, borderSide: const BorderSide(color: AppColors.borderStrong)),
      focusedBorder: OutlineInputBorder(borderRadius: control, borderSide: const BorderSide(color: AppColors.navy, width: 2)),
      errorBorder: OutlineInputBorder(borderRadius: control, borderSide: const BorderSide(color: AppColors.danger)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: control, borderSide: const BorderSide(color: AppColors.danger, width: 2)),
      errorStyle: const TextStyle(color: AppColors.danger, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: RoundedRectangleBorder(borderRadius: control),
        textStyle: buttonText,
        disabledBackgroundColor: const Color(0xFFE2E8F0),
        disabledForegroundColor: const Color(0xFF7B8798),
      ).copyWith(side: focusRing),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(64, 48),
        elevation: 0,
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.navy,
        shape: RoundedRectangleBorder(borderRadius: control, side: const BorderSide(color: AppColors.borderStrong)),
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        foregroundColor: AppColors.navy,
        shape: RoundedRectangleBorder(borderRadius: control),
        textStyle: buttonText,
      ).copyWith(
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused)
            ? const BorderSide(color: AppColors.blue, width: 2)
            : BorderSide(color: s.contains(WidgetState.hovered) ? AppColors.navy : AppColors.borderStrong)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.blue, textStyle: buttonText, shape: RoundedRectangleBorder(borderRadius: control)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: AppColors.navy,
        selectedForegroundColor: Colors.white,
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.borderStrong),
        shape: RoundedRectangleBorder(borderRadius: control),
        textStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: const Color(0xFFDCE9F5),
      side: const BorderSide(color: AppColors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusControl)),
      labelStyle: const TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.text),
      iconTheme: const IconThemeData(color: AppColors.navy, size: 18),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: AppColors.navy,
      unselectedLabelColor: AppColors.textMuted,
      indicatorColor: AppColors.navy,
      dividerColor: AppColors.border,
      labelStyle: TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 15),
      unselectedLabelStyle: TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w400, fontSize: 15),
    ),
    dataTableTheme: const DataTableThemeData(
      headingRowColor: WidgetStatePropertyAll(AppColors.surfaceAlt),
      headingTextStyle: TextStyle(fontFamily: AppFonts.body, fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.textMuted),
      dataTextStyle: TextStyle(fontFamily: AppFonts.body, fontSize: 14.5, color: AppColors.text),
      headingRowHeight: 46,
      dataRowMinHeight: 52,
      dataRowMaxHeight: 64,
      horizontalMargin: 16,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: radius),
      titleTextStyle: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 20),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: control, side: const BorderSide(color: AppColors.border)),
    ),
    drawerTheme: const DrawerThemeData(backgroundColor: AppColors.tealDark, surfaceTintColor: Colors.transparent),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.navy, linearTrackColor: Color(0xFFE2E8F0)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.green : null),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.navy : null),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: AppColors.text, borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(fontFamily: AppFonts.body, color: Colors.white, fontSize: 13),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.text,
      shape: RoundedRectangleBorder(borderRadius: control),
      contentTextStyle: const TextStyle(fontFamily: AppFonts.body, color: Colors.white, fontSize: 15),
    ),
    textTheme: TextTheme(
      displayLarge: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 52, height: 1.08, letterSpacing: -1),
      displayMedium: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 42, height: 1.1, letterSpacing: -0.8),
      displaySmall: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 34, height: 1.12, letterSpacing: -0.6),
      headlineMedium: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 28, height: 1.18),
      headlineSmall: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 23, height: 1.22),
      titleLarge: heading.copyWith(fontWeight: FontWeight.w700, fontSize: 19),
      titleMedium: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppColors.text),
      titleSmall: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: AppColors.text),
      bodyLarge: const TextStyle(height: 1.55, fontSize: 16, color: AppColors.text),
      bodyMedium: const TextStyle(height: 1.5, fontSize: 15, color: AppColors.text),
      bodySmall: const TextStyle(height: 1.45, fontSize: 13.5, color: AppColors.textMuted),
      labelLarge: const TextStyle(fontWeight: FontWeight.w700),
    ),
  );
}
