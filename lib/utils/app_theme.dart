import 'package:flutter/material.dart';

import 'constants.dart';

/// ثيم التطبيق — فاتح دائماً، بخط Cairo المضمَّن.
class AppTheme {
  static ThemeData get lightTheme {
    final scheme = ColorScheme.fromSeed(seedColor: AppColors.ink).copyWith(
      primary: AppColors.ink,
      onPrimary: Colors.white,
      secondary: AppColors.go,
      onSecondary: AppColors.ink,
      surface: AppColors.surface,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.muted,
      outlineVariant: AppColors.line,
      error: AppColors.error,
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    const label = TextStyle(letterSpacing: 0, fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 15, height: 1.4);
    OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: color, width: width));

    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Cairo',
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.paper,
      splashFactory: InkSparkle.splashFactory,
      // letterSpacing صفرٌ صراحةً: افتراضي Material يباعد الحروف فيفكّ وصل العربية
      textTheme: const TextTheme(
        displaySmall: TextStyle(letterSpacing: 0, fontSize: 34, fontWeight: FontWeight.w900, height: 1.25),
        headlineSmall: TextStyle(letterSpacing: 0, fontSize: 22, fontWeight: FontWeight.w900, height: 1.4),
        titleLarge: TextStyle(letterSpacing: 0, fontSize: 18, fontWeight: FontWeight.w700, height: 1.45),
        titleMedium: TextStyle(letterSpacing: 0, fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.5),
        titleSmall: TextStyle(letterSpacing: 0, fontSize: 14, fontWeight: FontWeight.w700, height: 1.5),
        bodyLarge: TextStyle(letterSpacing: 0, fontSize: 15, height: 1.65),
        bodyMedium: TextStyle(letterSpacing: 0, fontSize: 14, height: 1.65),
        bodySmall: TextStyle(letterSpacing: 0, fontSize: 12.5, height: 1.6, color: AppColors.muted),
        labelLarge: TextStyle(letterSpacing: 0, fontSize: 14, fontWeight: FontWeight.w700),
      ).apply(bodyColor: AppColors.ink, displayColor: AppColors.ink, fontFamily: 'Cairo'),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.paper,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle:
            TextStyle(fontFamily: 'Cairo', fontSize: 20, fontWeight: FontWeight.w900, color: AppColors.ink),
      ),
      // 54 نقطة: السائق يضغط بإبهامه وهو واقف، وربما بقفّاز
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 54),
          shape: shape,
          textStyle: label,
          disabledBackgroundColor: AppColors.line,
          disabledForegroundColor: AppColors.muted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(56, 50),
          foregroundColor: AppColors.ink,
          side: const BorderSide(color: AppColors.line, width: 1.4),
          shape: shape,
          textStyle: label.copyWith(fontSize: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
            minimumSize: const Size(48, 48), foregroundColor: AppColors.ink, textStyle: label.copyWith(fontSize: 14)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
        labelStyle: const TextStyle(color: AppColors.muted),
        hintStyle: const TextStyle(color: AppColors.muted),
        border: border(AppColors.line),
        enabledBorder: border(AppColors.line),
        focusedBorder: border(AppColors.ink, 2),
        errorBorder: border(AppColors.error),
        focusedErrorBorder: border(AppColors.error, 2),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: AppColors.line,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: AppColors.go,
        labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
              letterSpacing: 0,
              fontFamily: 'Cairo',
              fontSize: 12,
              fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w400,
              color: states.contains(WidgetState.selected) ? AppColors.ink : AppColors.muted,
            )),
        iconTheme: WidgetStateProperty.resolveWith((states) =>
            IconThemeData(color: states.contains(WidgetState.selected) ? AppColors.ink : AppColors.muted)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
          side: const WidgetStatePropertyAll(BorderSide(color: AppColors.line)),
          backgroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? AppColors.ink : AppColors.surface),
          foregroundColor:
              WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : AppColors.ink),
          textStyle: const WidgetStatePropertyAll(
              TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 13.5)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.ink,
        shape: shape,
        contentTextStyle:
            const TextStyle(fontFamily: 'Cairo', fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle:
            const TextStyle(fontFamily: 'Cairo', fontSize: 19, height: 1.45, fontWeight: FontWeight.w700, color: AppColors.ink),
        contentTextStyle: const TextStyle(fontFamily: 'Cairo', fontSize: 14.5, height: 1.65, color: AppColors.ink),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.ink),
    );
  }
}
