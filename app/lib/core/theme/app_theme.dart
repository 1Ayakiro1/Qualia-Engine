import 'app_icons.dart';

import 'package:flutter/material.dart';

import 'app_palette.dart';
import 'desktop_metrics.dart';

/// Shared visual language of the engine shell (dark-first, minimal).
///
/// Both appearances are generated from a single [AppPalette], so Material
/// widgets (dialogs, text fields, chips) and the hand-drawn shell surfaces
/// never drift apart when the theme changes.
class AppTheme {
  const AppTheme._();

  /// Duration and curve shared by the MaterialApp theme animation and the
  /// palette cross-fade, keeping every surface in sync during a switch.
  static const Duration transitionDuration = Duration(milliseconds: 260);
  static const Curve transitionCurve = Curves.easeOutCubic;

  /// Shared hover transition: every interactive element cross-fades its
  /// hover highlight over the same short interval, so nothing snaps in.
  static const Duration hoverDuration = Duration(milliseconds: 140);
  static const Curve hoverCurve = Curves.easeOut;

  /// Action controls share the desktop toolbar's radius, never M3 pills/circles.
  static const controlBorderRadius = DesktopMetrics.controlRadius;
  static const controlShape = RoundedRectangleBorder(
    borderRadius: controlBorderRadius,
  );

  static final ThemeData _darkTheme = _build(AppPalette.dark);
  static final ThemeData _lightTheme = _build(AppPalette.light);

  static ThemeData dark() => _darkTheme;

  static ThemeData light() => _lightTheme;

  static ThemeData _build(AppPalette palette) {
    final base = ThemeData(brightness: palette.brightness, useMaterial3: true);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: palette.text,
          brightness: palette.brightness,
        ).copyWith(
          primary: palette.text,
          onPrimary: palette.background,
          secondary: palette.mutedText,
          onSecondary: palette.background,
          surface: palette.panel,
          onSurface: palette.text,
          onSurfaceVariant: palette.mutedText,
          surfaceContainerLowest: palette.background,
          surfaceContainerLow: palette.panel,
          surfaceContainer: palette.panel,
          surfaceContainerHigh: palette.panel,
          surfaceContainerHighest: palette.panel,
          outline: palette.hover,
          outlineVariant: palette.hover,
          inverseSurface: palette.panel,
          onInverseSurface: palette.text,
        );
    final action =
        const ButtonStyle(
          shape: WidgetStatePropertyAll(controlShape),
          minimumSize: WidgetStatePropertyAll(Size(64, DesktopMetrics.control)),
          padding: WidgetStatePropertyAll(DesktopMetrics.controlPadding),
          iconSize: WidgetStatePropertyAll(DesktopMetrics.icon),
          textStyle: WidgetStatePropertyAll(DesktopMetrics.actionLabel),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(color: palette.mutedText, width: 2)
                : null,
          ),
        );
    const fieldBorder = OutlineInputBorder(
      borderRadius: controlBorderRadius,
      borderSide: BorderSide.none,
    );
    TextStyle type(double size, double line, {FontWeight? weight}) => TextStyle(
      fontSize: size,
      height: line / size,
      letterSpacing: 0,
      fontWeight: weight ?? FontWeight.w400,
      color: palette.text,
    );
    final body = type(DesktopMetrics.body, 20);
    final heading = type(DesktopMetrics.heading, 24, weight: FontWeight.w600);
    final title = type(DesktopMetrics.pageTitle, 32, weight: FontWeight.w600);
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.background,
      canvasColor: palette.background,
      dividerColor: palette.hover,
      textButtonTheme: TextButtonThemeData(style: action),
      filledButtonTheme: FilledButtonThemeData(style: action),
      elevatedButtonTheme: ElevatedButtonThemeData(style: action),
      outlinedButtonTheme: OutlinedButtonThemeData(style: action),
      iconButtonTheme: IconButtonThemeData(
        style: action.copyWith(
          minimumSize: const WidgetStatePropertyAll(
            Size.square(DesktopMetrics.control),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.black
              : Colors.white,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : const Color(0xFF454545),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbIcon: const WidgetStatePropertyAll(
          Icon(AppIcons.circleFilled, size: 0),
        ),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: EdgeInsets.zero,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(3),
        radius: const Radius.circular(3),
        trackVisibility: const WidgetStatePropertyAll(false),
        thumbColor: WidgetStatePropertyAll(palette.mutedText.withAlpha(100)),
      ),
      textTheme: base.textTheme
          .apply(bodyColor: palette.text, displayColor: palette.text)
          .copyWith(
            headlineSmall: title,
            titleLarge: title,
            titleMedium: heading,
            titleSmall: type(
              DesktopMetrics.subheading,
              22,
              weight: FontWeight.w600,
            ),
            bodyLarge: body,
            bodyMedium: body,
            bodySmall: type(DesktopMetrics.secondary, 18),
            labelLarge: DesktopMetrics.actionLabel.copyWith(
              color: palette.text,
            ),
            labelMedium: type(
              DesktopMetrics.secondary,
              18,
              weight: FontWeight.w500,
            ),
            labelSmall: type(
              DesktopMetrics.caption,
              16,
              weight: FontWeight.w500,
            ),
          ),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.background,
        foregroundColor: palette.text,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: DesktopMetrics.control,
        titleTextStyle: heading,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: palette.panel,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: DesktopMetrics.panelRadius,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 0, vertical: 8),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.panel,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: DesktopMetrics.panelRadius,
        ),
        titleTextStyle: heading,
        contentTextStyle: body,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: palette.background,
        selectedIconTheme: IconThemeData(color: palette.text),
        selectedLabelTextStyle: TextStyle(color: palette.text),
        indicatorColor: palette.panel,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: palette.panel,
        shape: controlShape,
        labelStyle: type(DesktopMetrics.secondary, 18),
      ),
      inputDecorationTheme: InputDecorationTheme(
        // Borderless filled fields: the fill contrast replaces outlines.
        filled: true,
        fillColor: palette.background,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: palette.mutedText, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DesktopMetrics.inset,
          vertical: DesktopMetrics.gap,
        ),
        prefixIconConstraints: const BoxConstraints.tightFor(
          width: DesktopMetrics.control,
          height: DesktopMetrics.control,
        ),
        suffixIconConstraints: const BoxConstraints.tightFor(
          width: DesktopMetrics.control,
          height: DesktopMetrics.control,
        ),
        isDense: true,
        hintStyle: body.copyWith(color: palette.mutedText),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.text,
        selectionColor: palette.text.withAlpha(60),
        selectionHandleColor: palette.text,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(seconds: 1),
        showDuration: const Duration(seconds: 4),
        textStyle: type(DesktopMetrics.secondary, 18),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
