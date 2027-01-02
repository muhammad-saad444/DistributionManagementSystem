// The app's one design system: colours, type and how every standard widget looks.
// Screens get these looks for free through the MaterialApp theme; use AppColors for anything custom.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The brand's own colours, the same in light and dark: for things drawn on navy (the sidebar, the
/// start-up page) and for shadows.
class Brand {
  static const navy = Color(0xFF1F3A5F);
  static const navyDark = Color(0xFF15263F);
  static const navyMid = Color(0xFF2E5584);
  static const brass = Color(0xFFB7862C);
}

/// Every colour in the app, for light and dark. Screens use these names, so the whole app's look
/// changes here. A classic, quiet scheme: deep navy, a muted brass accent used sparingly, soft
/// greys, and calm status colours.
///
/// The plain names (navy, red, …) are for text, icons, lines and light washes. A button, bar or badge
/// filled with the colour, with white text on it, uses the name ending in Fill.
///
/// They change with the mode, so they can't be used in a `const`.
class AppColors {
  /// Set by MyApp when the user changes the mode.
  static bool dark = false;
  static Color _of(int light, int darkOne) => Color(dark ? darkOne : light);

  // Brand
  static Color get navy => _of(0xFF1F3A5F, 0xFF9DBFE8); // main colour: links, icons, selected things
  static Color get navyFill => _of(0xFF1F3A5F, 0xFF3A669B); // main buttons
  static Color get navyDark => _of(0xFF15263F, 0xFFDCE7F5); // strong headings, and text on brass
  static Color get navyDarkFill => _of(0xFF15263F, 0xFF2A3C57); // dashboard header, messages
  static Color get navyMid => _of(0xFF2E5584, 0xFF7FA8D9); // charts
  static Color get brandSoft => _of(0xFFEDF2F8, 0xFF23344B); // navy wash for selected rows and chips
  static Color get amber => _of(0xFFB7862C, 0xFFD9A94A); // muted brass accent: active marker
  static Color get amberFill => _of(0xFFB7862C, 0xFF7E5C18); // main floating button
  static Color get amberBg => _of(0xFFF8F1E3, 0xFF3A2F18);
  static Color get amberDark => _of(0xFF8A6418, 0xFFE3BC6C); // brass text

  // Surfaces and text
  static Color get bg => _of(0xFFF4F5F7, 0xFF0F151D);
  static Color get surface => _of(0xFFFFFFFF, 0xFF1A222D);
  static Color get border => _of(0xFFE2E5EA, 0xFF2E3947);
  static Color get outline => _of(0xFFCBD2DE, 0xFF445164); // button and checkbox edges
  static Color get text => _of(0xFF1F2933, 0xFFE6EAF0);
  static Color get muted => _of(0xFF6B7280, 0xFF9AA6B5);
  static Color get hint => _of(0xFF9AA3B2, 0xFF77849A);

  // Meaning
  static Color get green => _of(0xFF2F7D4F, 0xFF6CC492);
  static Color get greenFill => _of(0xFF2F7D4F, 0xFF2F7D4F);
  static Color get greenBg => _of(0xFFEAF4EE, 0xFF18352A);
  static Color get red => _of(0xFFB42318, 0xFFF2897E);
  static Color get redFill => _of(0xFFB42318, 0xFFB5382D);
  static Color get redBg => _of(0xFFFCECEA, 0xFF42211F);
  static Color get blue => _of(0xFF2B5C9E, 0xFF8AB4F0);
  static Color get blueBg => _of(0xFFECF2FA, 0xFF1D3049);
  static Color get purple => _of(0xFF7C4DBA, 0xFFC3A5EC);
  static Color get purpleBg => _of(0xFFF0E8FA, 0xFF33264A);
}

class AppRadius {
  static const field = 8.0;
  static const card = 10.0;
  static const sheet = 14.0;
}

class AppTheme {
  /// The theme for the mode AppColors is in now.
  static ThemeData current() {
    final brightness = AppColors.dark ? Brightness.dark : Brightness.light;
    final onPrimary = AppColors.dark ? Brand.navyDark : Colors.white;
    final scheme = ColorScheme.fromSeed(
      seedColor: Brand.navy,
      brightness: brightness,
    ).copyWith(
      primary: AppColors.navy,
      onPrimary: onPrimary,
      primaryContainer: AppColors.brandSoft,
      onPrimaryContainer: AppColors.navyDark,
      secondary: AppColors.amber,
      onSecondary: AppColors.navyDark,
      secondaryContainer: AppColors.amberBg,
      onSecondaryContainer: AppColors.dark ? AppColors.amberDark : const Color(0xFF6B4A0E),
      tertiary: AppColors.green,
      error: AppColors.red,
      surface: AppColors.surface,
      onSurface: AppColors.text,
      onSurfaceVariant: AppColors.muted,
      outline: AppColors.outline,
      outlineVariant: AppColors.border,
      surfaceTint: Colors.transparent,
    );

    final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness);
    final text = GoogleFonts.interTextTheme(base.textTheme).apply(
      bodyColor: AppColors.text,
      displayColor: AppColors.text,
    );

    OutlineInputBorder line(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: BorderSide(color: c, width: w),
        );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field));
    const buttonPad = EdgeInsets.symmetric(horizontal: 18, vertical: 14);
    final buttonText = GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600);

    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bg,
      textTheme: text,
      primaryTextTheme: GoogleFonts.interTextTheme(base.primaryTextTheme),
      dividerColor: AppColors.border,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,

      // Page headers are the colour of cards with a hairline, like the rest of the page; the sidebar carries the colour.
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 60,
        shape: Border(bottom: BorderSide(color: AppColors.border)),
        iconTheme: IconThemeData(color: AppColors.text, size: 22),
        actionsIconTheme: IconThemeData(color: AppColors.muted, size: 22),
        titleTextStyle: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text, letterSpacing: -0.2),
      ),

      cardTheme: CardThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: BorderSide(color: AppColors.border),
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        labelStyle: GoogleFonts.inter(fontSize: 13, color: AppColors.muted),
        floatingLabelStyle: GoogleFonts.inter(fontSize: 13, color: AppColors.navy, fontWeight: FontWeight.w500),
        hintStyle: GoogleFonts.inter(fontSize: 13, color: AppColors.hint),
        helperStyle: GoogleFonts.inter(fontSize: 11.5, color: AppColors.muted),
        errorStyle: GoogleFonts.inter(fontSize: 11.5, color: AppColors.red),
        prefixIconColor: AppColors.muted,
        suffixIconColor: AppColors.muted,
        border: line(AppColors.border),
        enabledBorder: line(AppColors.border),
        focusedBorder: line(AppColors.navy, 1.6),
        errorBorder: line(AppColors.red),
        focusedErrorBorder: line(AppColors.red, 1.6),
        disabledBorder: line(AppColors.border.withValues(alpha: 0.6)),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.navyFill,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.border,
          disabledForegroundColor: AppColors.muted,
          elevation: 0,
          shadowColor: Colors.transparent,
          padding: buttonPad,
          shape: shape,
          textStyle: buttonText,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.navyFill,
          foregroundColor: Colors.white,
          padding: buttonPad,
          shape: shape,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          side: BorderSide(color: AppColors.outline),
          padding: buttonPad,
          shape: shape,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.navy,
          shape: shape,
          textStyle: buttonText,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(shape: shape),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.navyFill,
        foregroundColor: Colors.white,
        elevation: 2,
        focusElevation: 2,
        hoverElevation: 4,
        highlightElevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
        extendedTextStyle: buttonText,
      ),

      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surface,
        selectedColor: AppColors.brandSoft,
        checkmarkColor: AppColors.navy,
        side: BorderSide(color: AppColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: GoogleFonts.inter(fontSize: 12.5, color: AppColors.text),
        secondaryLabelStyle: GoogleFonts.inter(fontSize: 12.5, color: AppColors.navy, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),

      tabBarTheme: TabBarThemeData(
        labelColor: AppColors.navy,
        unselectedLabelColor: AppColors.muted,
        indicatorColor: AppColors.navy,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: Colors.transparent,
        labelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sheet)),
        titleTextStyle: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text),
        contentTextStyle: GoogleFonts.inter(fontSize: 14, height: 1.45, color: AppColors.text),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: AppColors.border,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.navyDarkFill,
        contentTextStyle: GoogleFonts.inter(fontSize: 13.5, color: Colors.white),
        actionTextColor: AppColors.amber,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          side: BorderSide(color: AppColors.border),
        ),
        textStyle: GoogleFonts.inter(fontSize: 13.5, color: AppColors.text),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        textStyle: GoogleFonts.inter(fontSize: 13.5, color: AppColors.text),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(AppColors.surface),
          surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.muted,
        titleTextStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.text),
        subtitleTextStyle: GoogleFonts.inter(fontSize: 12.5, color: AppColors.muted),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.field)),
      ),
      dividerTheme: DividerThemeData(color: AppColors.border, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: AppColors.navy,
        linearTrackColor: AppColors.border,
        circularTrackColor: Colors.transparent,
      ),
      // Toggles: navy with a white knob when on, grey with a grey knob when off.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.hint),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.navyFill : AppColors.border),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.transparent : AppColors.outline),
        thumbIcon: const WidgetStatePropertyAll(null),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.navyFill : null),
        checkColor: const WidgetStatePropertyAll(Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: BorderSide(color: AppColors.hint, width: 1.4),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.navy : null),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: AppColors.navyFill,
        headerForegroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sheet)),
        todayBorder: BorderSide(color: AppColors.amber),
        todayForegroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? onPrimary : AppColors.navy),
        dayBackgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.navy : null),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: AppColors.navyDarkFill, borderRadius: BorderRadius.circular(6)),
        textStyle: GoogleFonts.inter(fontSize: 12, color: Colors.white),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(AppColors.muted.withValues(alpha: 0.35)),
        radius: const Radius.circular(8),
        thickness: const WidgetStatePropertyAll(6),
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: Brand.navy,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }
}
