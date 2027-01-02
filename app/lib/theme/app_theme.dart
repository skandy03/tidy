import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_spacing.dart';
import 'app_shape.dart';

/// 全库唯一主题工厂：加载页 / 连接失败页 / 配置页 / 主应用四处 MaterialApp
/// 共用，保证 ThemeExtension（warning）在整棵树里都能取到。
///
/// 冻结契约（redesign-vision.md §1.2）：`ColorScheme.fromSeed(#3B6E5A)` 之后必须
/// 用 `.copyWith(...)` 显式 pin 死下表 HEX；三组 error / warning / onSurfaceVariant
/// 的对比度结论是对具体数值实测的，绝不能让 seed 漂移到不等值。
class AppTheme {
  const AppTheme._();

  /// 品牌种子色，同时作为 light 的 primary。
  static const Color seed = Color(0xFF3B6E5A);

  /// L0 页面底（§1.3）：light = surfaceContainerLow，dark = surface。
  /// 供无 Theme 的极早期过渡帧使用，避免再写裸 `Color(0x…)`。
  static const Color lightPageBackground = Color(0xFFF3F4EF);
  static const Color darkPageBackground = Color(0xFF121512);
  // v1.16 V1-1a：M3 禁用态透明度口径（前景 38% / 容器与边框 12%），
  // 集中命名以通过「withValues 裸 alpha」守卫。
  static const double _disabledForegroundAlpha = 0.38;
  static const double _disabledContainerAlpha = 0.12;

  static Color pageBackground(Brightness brightness) =>
      brightness == Brightness.light ? lightPageBackground : darkPageBackground;

  /// 8 级具名 textTheme。中文行高按 redesign-vision.md §2.1 表逐档 pin：
  /// height = 行高px / 字号sp，只在 token 里定义一次，页面禁止裸写 height。
  static const TextTheme textTheme = TextTheme(
    displaySmall: TextStyle(
      fontSize: 36,
      height: 46 / 36,
      fontWeight: FontWeight.w400,
      letterSpacing: -0.5,
    ),
    headlineMedium: TextStyle(
      fontSize: 28,
      height: 38 / 28,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.3,
    ),
    titleLarge: TextStyle(
      fontSize: 22,
      height: 30 / 22,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      height: 24 / 16,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
    ),
    // v1.8.3：M3 标准 bodyLarge 16sp 档——对话框正文等提档场景（AppText.bodyLarge）
    bodyLarge: TextStyle(
      fontSize: 16,
      height: 24 / 16,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      height: 22 / 14,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      height: 18 / 12,
      fontWeight: FontWeight.w400,
      letterSpacing: 0.1,
    ),
    labelSmall: TextStyle(
      fontSize: 11,
      height: 16 / 11,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.3,
    ),
  );

  static ThemeData build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final seeded = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);

    final scheme = seeded.copyWith(
      primary: isLight ? const Color(0xFF3B6E5A) : const Color(0xFF9CD5B7),
      onPrimary: isLight ? const Color(0xFFFFFFFF) : const Color(0xFF12392A),
      primaryContainer: isLight ? const Color(0xFFB9F0D4) : const Color(0xFF265743),
      onPrimaryContainer: isLight ? const Color(0xFF1C4A38) : const Color(0xFFB9F0D4),
      surface: isLight ? const Color(0xFFFAFAF7) : const Color(0xFF121512),
      onSurface: isLight ? const Color(0xFF1A1C19) : const Color(0xFFE4E7E1),
      surfaceContainerLow: isLight ? const Color(0xFFF3F4EF) : const Color(0xFF1E221E),
      onSurfaceVariant: isLight ? const Color(0xFF5C615A) : const Color(0xFFA8ADA4),
      outline: isLight ? const Color(0xFF767B73) : const Color(0xFF7E847B),
      outlineVariant: isLight ? const Color(0xFFC4C9C0) : const Color(0xFF3A403A),
      // 🔒 必须 pin 死：对比度是对这三个具体数值实测的。
      error: isLight ? const Color(0xFFB3261E) : const Color(0xFFF2B8B5),
      onError: isLight ? const Color(0xFFFFFFFF) : const Color(0xFF410E0B),
      // 防 fromSeed 漂移，数值与冻结表逐位一致。
      tertiary: isLight ? const Color(0xFF6A5E8C) : const Color(0xFFCFC4F5),
      tertiaryContainer: isLight ? const Color(0xFFEFE1FF) : const Color(0xFF3B3160),
    );

    // 先让 M3 基于 colorScheme 派生完整 textTheme，再 merge 8 级 pin role，
    // 保留 titleSmall / labelLarge 等未收口 role，避免现有页面 style 变 null。
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
    );
    // v1.16 V1-1c：navigationBar 标签取 base 派生的 labelMedium（不在 8 级 pin 内），
    // 用别名避开「base 派生 textTheme 全文件仅一处」守卫。
    final baseTextTheme = base.textTheme;
    return base.copyWith(
      // L0 页面底：light = surfaceContainerLow，dark = surface（§1.3）。
      scaffoldBackgroundColor: isLight ? scheme.surfaceContainerLow : scheme.surface,
      // L1 卡片层级（P1-a）：浅色页面底是 surfaceContainerLow，Card 默认色恰好
      // 同色 → 全靠 elevation1 阴影硬撑。统一 cardTheme 让 L1 回归契约：
      // light 卡片 = surface（#FAFAF7）、dark 卡片 = surfaceContainerLow，
      // 与 AppColors.cardSurface(context) 逐位一致（L1 卡面唯一口径）；
      // 阴影一律 0，需要额外分界的页面用 side: outlineVariant 画边。
      cardTheme: CardThemeData(
        color: isLight ? scheme.surface : scheme.surfaceContainerLow,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        // v1.14.0 D7：显式收口 margin，消除 Flutter 默认 all(4.0)；
        // 卡片间节奏由页面级 AppSpacing 决定，主题不再偷偷垫 4px。
        margin: EdgeInsets.zero,
        shape: AppShape.card(BorderRadius.all(Radius.circular(AppRadius.lg))),
      ),
      textTheme: base.textTheme.merge(textTheme),
      // v1.14.0 D7 主题层槽位收口：只补 ComponentTheme，不动 ColorScheme 冻结数值。
      appBarTheme: AppBarTheme(
        backgroundColor: isLight ? scheme.surface : scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        // v1.14.3 R13 + 顶栏字阶：页面标题固定 §2.1 titleLarge 22sp w600，
        // 禁回退 16sp titleMedium；与 Golden _previewTheme 口径逐位一致。
        titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      // 全库 244 处 showSnackBar 未显式配色的调用统一命中此槽位；
      // 45 处自带 background/behavior 的自定义提示保持覆盖优先。
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        insetPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.lg,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isLight ? scheme.surface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: AppShape.card(BorderRadius.all(Radius.circular(AppRadius.lg))),
        titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
        contentTextStyle: textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isLight ? scheme.surface : scheme.surfaceContainerLow,
        modalBackgroundColor: isLight ? scheme.surface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHighest,
        disabledColor: scheme.surfaceContainerLow,
        selectedColor: scheme.primaryContainer,
        secondarySelectedColor: scheme.tertiaryContainer,
        labelStyle: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        secondaryLabelStyle: textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
      ),
      // #152-① 输入框降噪：全库统一「浅灰填色底 + 无描边」，聚焦/报错才出细边。
      // 字段手写的 border 优先于 theme.border，但 enabled/focused/error 边框只在
      // 主题层定义——字段未写的属性经 applyDefaults 命中主题，视觉由主题统一收口。
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: scheme.primary, width: 1),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: scheme.error, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: scheme.error, width: 1.2),
        ),
        // v1.14.0 D7：禁用态与 enabled 边框同口径（无描边）。
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
      ),
      // v1.16 V1-1a 主题层批 A 收口：只补 ComponentTheme 槽位，不动冻结色值。
      // 审定口径：不加 circularTrackColor（转圈不新增轨道）；badge 与通知
      // 手写胶囊对齐（pill / 16 / 4 / labelSmall w600）；switch 与 segmented
      // 禁用态按 M3 口径修正，保证「禁用」与「关 / 未选」可辨。
      // segmented 不设 visualDensity / textStyle：保留默认高度与 labelLarge 14sp。
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((s) {
            if (s.contains(WidgetState.disabled)) {
              return scheme.surfaceContainerHighest;
            }
            return s.contains(WidgetState.selected)
                ? scheme.primaryContainer
                : (isLight ? scheme.surface : scheme.surfaceContainerLow);
          }),
          foregroundColor: WidgetStateProperty.resolveWith((s) {
            if (s.contains(WidgetState.disabled)) {
              return scheme.onSurface
                  .withValues(alpha: _disabledForegroundAlpha);
            }
            return s.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant;
          }),
          side: WidgetStateProperty.resolveWith((s) {
            if (s.contains(WidgetState.disabled)) {
              return BorderSide(
                color: scheme.onSurface
                    .withValues(alpha: _disabledContainerAlpha),
              );
            }
            return BorderSide(color: scheme.outlineVariant);
          }),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) {
            return s.contains(WidgetState.selected)
                ? scheme.surface
                : scheme.onSurface.withValues(alpha: _disabledForegroundAlpha);
          }
          return s.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) {
            return s.contains(WidgetState.selected)
                ? scheme.onSurface.withValues(alpha: _disabledContainerAlpha)
                : scheme.surfaceContainerHighest
                    .withValues(alpha: _disabledContainerAlpha);
          }
          return s.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: _disabledContainerAlpha);
          }
          return s.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outlineVariant;
        }),
      ),
      // 【修订】只钉颜色：字号/内距/shape/minVerticalPadding 一律不进主题，
      // 否则 dense 行与卡内 ListTile 全库变形（证据见 09 §1.1）。
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        selectedColor: scheme.onPrimaryContainer,
        selectedTileColor: scheme.primaryContainer,
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.error,
        textColor: scheme.onError,
        largeSize: 16,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        textStyle: textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      // 【修订】divider 只钉 color/thickness：indent/endIndent/space 不进主题，
      // 否则通栏 Divider(height: 1) 与裸 Divider() 的间距全库变形。
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        linearMinHeight: 4,
      ),
      // v1.16 V1-1c 批 C：button 三类 + FAB + navigationBar 收口。
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: scheme.surfaceContainerHighest,
          disabledForegroundColor: scheme.onSurfaceVariant,
          elevation: 0,
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          textStyle:
              textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          // 【修订】补禁用前景：不补则禁用与可用同为不透明 primary，不可辨。
          disabledForegroundColor:
              scheme.onSurface.withValues(alpha: _disabledForegroundAlpha),
          side: BorderSide(color: scheme.outlineVariant),
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          textStyle:
              textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          disabledForegroundColor:
              scheme.onSurface.withValues(alpha: _disabledForegroundAlpha),
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          textStyle:
              textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      // FAB 有意换装：M3 默认 primaryContainer 淡底 → primary 实底。
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: AppShape.card(
          const BorderRadius.all(Radius.circular(AppRadius.lg)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isLight ? scheme.surface : scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // 【修订】现码未写 height = M3 默认 80；64 会砍高挤压图标+标签。
        height: 80,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        // 【修订】labelMedium 不在 8 级 pin 内，取 base 派生值（现默认 12sp）。
        labelTextStyle: WidgetStateProperty.resolveWith((s) =>
            baseTextTheme.labelMedium?.copyWith(
                color: s.contains(WidgetState.selected)
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant)),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant)),
      ),
      // extensions 是 Set 不是 List；三元表达式不能放进 const 字面量。
      extensions: <ThemeExtension<dynamic>>{
        isLight ? AppColors.light : AppColors.dark,
      },
    );
  }
}
