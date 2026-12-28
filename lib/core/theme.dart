import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'tokens.dart';

ThemeData dayoraTheme(Palette p) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: p.primary,
        brightness: p.darkMode ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: p.primary,
        onPrimary: p.onPrimary,
        secondary: p.secondary,
        onSecondary: p.onSecondary,
        surface: p.surface,
        surfaceContainer: p.containerSurface,
        onSurface: p.ink,
        onSurfaceVariant: p.muted,
        outline: p.outline,
        outlineVariant: p.divider,
        error: p.error,
        onError: p.darkMode ? const Color(0xff191c1e) : p.onPrimary,
        errorContainer: p.container(p.error),
        onErrorContainer: p.error,
        secondaryContainer: p.selected,
        onSecondaryContainer: p.focus,
      );
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: Space.control,
        borderSide: BorderSide(color: color, width: width),
      );
  final text = typography(p.ink);
  return ThemeData(
    useMaterial3: true,
    extensions: [DayoraColors(p)],
    colorScheme: scheme,
    scaffoldBackgroundColor: p.background,
    fontFamily: 'DM Sans',
    textTheme: text,
    dividerColor: p.divider,
    disabledColor: p.disabled,
    focusColor: p.focus.withValues(alpha: .16),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _PageMotion(fallbackColor: p.background),
      },
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.action,
        foregroundColor: p.onAction,
        minimumSize: const Size(Space.target, Space.target),
        padding: const EdgeInsets.symmetric(horizontal: Space.page),
        shape: const RoundedRectangleBorder(borderRadius: Space.control),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.focus,
        side: BorderSide(color: p.divider),
        minimumSize: const Size(Space.target, Space.target),
        shape: const RoundedRectangleBorder(borderRadius: Space.control),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.focus,
        minimumSize: const Size(Space.target, Space.target),
        shape: const RoundedRectangleBorder(borderRadius: Space.control),
      ),
    ),
    iconTheme: IconThemeData(color: p.body, size: Space.section),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      side: BorderSide(color: p.outline, width: 2),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.action : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(p.onAction),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: const RoundedRectangleBorder(borderRadius: Space.card),
      labelTextStyle: WidgetStatePropertyAll(
        text.labelLarge!.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      backgroundColor: p.action,
      foregroundColor: p.onAction,
      shape: const RoundedRectangleBorder(borderRadius: Space.card),
    ),
    snackBarTheme: SnackBarThemeData(
      elevation: 0,
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.darkMode ? p.elevated : const Color(0xff191c1e),
      contentTextStyle: text.bodyMedium!.copyWith(color: Colors.white),
      actionTextColor: p.darkMode ? p.action : const Color(0xff91a7ff),
      shape: RoundedRectangleBorder(
        borderRadius: Space.control,
        side: p.darkMode ? BorderSide(color: p.divider) : BorderSide.none,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.surface,
      labelStyle: TextStyle(color: p.muted),
      floatingLabelStyle: TextStyle(color: p.ink),
      helperStyle: TextStyle(color: p.muted),
      errorMaxLines: 5,
      helperMaxLines: 5,
      border: border(p.outline),
      enabledBorder: border(p.outline),
      disabledBorder: border(p.disabled),
      focusedBorder: border(p.focus, 2),
      errorBorder: border(p.error),
      focusedErrorBorder: border(p.error, 2),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.elevated,
      elevation: 0,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium!.sized(14, 20).copyWith(color: p.body),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      modalBarrierColor: p.scrim,
      backgroundColor: p.sheet,
      elevation: 0,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(borderRadius: Space.sheet),
    ),
  );
}

/// Keeps the platform back gesture preview with the approved page duration.
class _PageMotion extends PredictiveBackPageTransitionsBuilder {
  const _PageMotion({super.fallbackColor});

  @override
  Duration get transitionDuration =>
      WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .disableAnimations
      ? Duration.zero
      : Motion.page;
}
