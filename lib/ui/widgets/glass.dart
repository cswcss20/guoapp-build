import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 液態玻璃表面（手機版專用）：半透明漸層＋背景模糊＋頂部高光邊。
///
/// 呼叫端必須位於 Navigator 子樹內（一般頁面皆是），且 [child] 內若有
/// InkWell/Tooltip，須自行包 Material（見 [GlassCircleButton] 做法）。
/// BackdropFilter 只用喺細面積元素（tab bar、圓掣、操作列），唔好用喺
/// 全屏列表，否則低端機捲動會卡。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(28)),
    this.blurSigma = 18,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final gradient = dark
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x66282A22),
              Color(0x40181913),
              Color(0x5222241C),
            ],
            stops: [0, 0.55, 1],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x4DFFFFFF),
              Color(0x14FFFFFF),
              Color(0x21FFFFFF),
            ],
            stops: [0, 0.55, 1],
          );
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.45);
    final highlight = dark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.white.withValues(alpha: 0.65);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
            blurRadius: 28,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: gradient,
              borderRadius: borderRadius,
              border: Border.all(color: borderColor),
            ),
            child: Stack(
              children: [
                // 頂部高光邊（specular edge）：1px 漸層線，兩端淡出。
                Positioned(
                  top: 0,
                  left: 12,
                  right: 12,
                  height: 1,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            highlight.withValues(alpha: 0),
                            highlight,
                            highlight.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 玻璃 chip（手機版分類／篩選列用）：半透明漸層＋1px 高光邊，
/// 同 [GlassSurface] 同一語言，但**唔用 BackdropFilter**——chip 喺橫向
/// 捲動列入面逐粒模糊會食效能，底色係實色背景，半透明漸層已夠通透感。
class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
    this.fontSize = 13,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.height = 34,
  });

  final String label;

  /// 標籤右邊嘅次要數字（如直播分類房間數）；null 時唔顯示。
  final String? badge;
  final bool selected;
  final VoidCallback onTap;
  final double fontSize;
  final EdgeInsets padding;

  /// 固定高度（預設 34），避免橫捲列拉高成圓形。
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final gradient = selected
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              colors.primaryContainer.withValues(alpha: 0.88),
              colors.primaryContainer.withValues(alpha: 0.62),
            ],
          )
        : dark
        ? const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x59282A22), Color(0x33181913)],
          )
        : const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x40FFFFFF), Color(0x1AFFFFFF)],
          );
    final borderColor = selected
        ? colors.primary.withValues(alpha: 0.55)
        : dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.45);
    final highlight = dark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.white.withValues(alpha: 0.65);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: height,
            child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: gradient,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: borderColor),
            ),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 12,
                  right: 12,
                  height: 1,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            highlight.withValues(alpha: 0),
                            highlight,
                            highlight.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: padding,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      if (badge case final badge?)
                        Text(
                          badge,
                          style: TextStyle(
                            fontSize: fontSize - 2,
                            color:
                                (selected
                                        ? colors.onPrimaryContainer
                                        : colors.onSurfaceVariant)
                                    .withValues(alpha: .7),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 靜態玻璃卡（手機版列表卡用）：半透明漸層＋1px 高光邊＋柔和陰影，
/// 同 [GlassSurface] 同一語言，但**唔用 BackdropFilter**——卡片喺捲動
/// 列表入面逐張模糊會食效能，底色係實色背景，半透明漸層已夠通透感。
/// 內包透明 Material，child 內嘅 InkWell/ListTile 可直接用。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.selected = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final gradient = selected
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.primaryContainer.withValues(alpha: 0.88),
              colors.primaryContainer.withValues(alpha: 0.62),
            ],
          )
        : dark
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x66282A22),
              Color(0x40181913),
              Color(0x5222241C),
            ],
            stops: [0, 0.55, 1],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x4DFFFFFF),
              Color(0x14FFFFFF),
              Color(0x21FFFFFF),
            ],
            stops: [0, 0.55, 1],
          );
    final borderColor = selected
        ? colors.primary.withValues(alpha: 0.55)
        : dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.45);
    final highlight = dark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.white.withValues(alpha: 0.65);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.25 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor),
          ),
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 12,
                right: 12,
                height: 1,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          highlight.withValues(alpha: 0),
                          highlight,
                          highlight.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Material(type: MaterialType.transparency, child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// 玻璃化 Material 卡：全平台用 [GlassCard]（電視亦同，玻璃只係視覺，
/// 焦點環由 FocusRing 獨立繪製，唔受影響）。俾原本
/// `Material(color: surfaceContainer, ...)` 嘅卡片一換一轉換用；
/// [selected] 時用橄欖玻璃漸層標示。[color] 保留作原實色參照（未用）。
class GlassMaterial extends StatelessWidget {
  const GlassMaterial({
    super.key,
    required this.child,
    required this.color,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.selected = false,
  });

  final Widget child;
  final Color color;
  final BorderRadius borderRadius;
  final bool selected;

  @override
  Widget build(BuildContext context) => GlassCard(
    borderRadius: borderRadius,
    selected: selected,
    child: child,
  );
}

/// 玻璃漸層（同 [GlassCard] 未選中狀態一致），俾側邊欄等大表面
/// 用 DecoratedBox 直接套用。
LinearGradient glassGradientOf(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x66282A22),
            Color(0x40181913),
            Color(0x5222241C),
          ],
          stops: [0, 0.55, 1],
        )
      : const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x4DFFFFFF),
            Color(0x14FFFFFF),
            Color(0x21FFFFFF),
          ],
          stops: [0, 0.55, 1],
        );
}

/// 細格仔（集數格、標籤格等）嘅玻璃底色：半透明平色，唔用漸層/模糊，
/// 喺實色背景上面透出底色，同 [GlassCard] 同一色調。
Color glassCellColor(BuildContext context, {bool selected = false}) {
  final colors = Theme.of(context).colorScheme;
  if (selected) return colors.primaryContainer.withValues(alpha: 0.78);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? const Color(0x4D282A22)
      : Colors.white.withValues(alpha: 0.38);
}

/// 玻璃邊框色（同 [GlassSurface]/[GlassCard] 一致）。
Color glassBorderColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.white.withValues(alpha: 0.16)
    : Colors.white.withValues(alpha: 0.45);

/// 細格仔（集數格、季數格等）嘅玻璃漸層：同 [GlassChip] 一致，
/// 選中用橄欖玻璃（primaryContainer 半透明），未選中用半透明白／深色。
/// 只用平色 [glassCellColor] 喺深色背景上面會近乎隱形（睇落實色黑格），
/// 格仔要配合 [glassCellDecoration] 嘅邊框先有玻璃感。
LinearGradient glassCellGradientOf(
  BuildContext context, {
  bool selected = false,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  if (selected) {
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        colors.primaryContainer.withValues(alpha: 0.88),
        colors.primaryContainer.withValues(alpha: 0.62),
      ],
    );
  }
  return theme.brightness == Brightness.dark
      ? const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x59282A22), Color(0x33181913)],
        )
      : const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x40FFFFFF), Color(0x1AFFFFFF)],
        );
}

/// 細格仔玻璃裝飾：[glassCellGradientOf] 漸層＋1px 高光邊框。
/// 用法：DecoratedBox(decoration: glassCellDecoration(...), child:
/// Material(type: MaterialType.transparency, ...))。
BoxDecoration glassCellDecoration(
  BuildContext context, {
  bool selected = false,
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(12)),
}) {
  final colors = Theme.of(context).colorScheme;
  return BoxDecoration(
    gradient: glassCellGradientOf(context, selected: selected),
    borderRadius: borderRadius,
    border: Border.all(
      color: selected
          ? colors.primary.withValues(alpha: 0.55)
          : glassBorderColor(context),
    ),
  );
}

/// 玻璃主題覆蓋：對話框、底部彈板、Card、Chip、彈出選單統一
/// 半透明玻璃底＋高光邊框。手機＋桌面套用（app.dart builder 按
/// formFactor 判斷），電視維持原主題（遠距離可讀性優先）。
ThemeData glassTheme(ThemeData base) {
  final dark = base.brightness == Brightness.dark;
  final colors = base.colorScheme;
  final border = dark
      ? Colors.white.withValues(alpha: 0.16)
      : Colors.white.withValues(alpha: 0.45);
  final dialogBg = (dark ? const Color(0xFF23241E) : Colors.white)
      .withValues(alpha: dark ? 0.88 : 0.9);
  final sheetBg = (dark ? const Color(0xFF1E1F19) : const Color(0xFFFBF8F1))
      .withValues(alpha: dark ? 0.9 : 0.92);
  final cardBg = (dark ? const Color(0xFF282A22) : Colors.white).withValues(
    alpha: dark ? 0.45 : 0.5,
  );
  return base.copyWith(
    dialogTheme: DialogThemeData(
      backgroundColor: dialogBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: border),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: sheetBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: BorderSide(color: border),
      ),
    ),
    cardTheme: CardThemeData(
      color: cardBg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: border),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: cardBg,
      selectedColor: colors.primaryContainer.withValues(alpha: 0.8),
      side: BorderSide(color: border),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dialogBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
    ),
  );
}

/// 玻璃圓形按鈕：玻璃表面＋透明 Material（InkWell/Tooltip 需要 Material
/// 同 Overlay 祖先；本組件只會用喺 Navigator 頁面入面）。
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 42,
    this.iconSize = 20,
    this.foregroundColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GlassSurface(
      borderRadius: BorderRadius.circular(size / 2),
      child: Material(
        type: MaterialType.transparency,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: iconSize),
          style: IconButton.styleFrom(
            fixedSize: Size.square(size),
            minimumSize: Size.square(size),
            foregroundColor: foregroundColor ?? scheme.onSurface,
          ),
        ),
      ),
    );
  }
}
