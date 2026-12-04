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
              Color(0x8C282A22),
              Color(0x61181913),
              Color(0x7522241C),
            ],
            stops: [0, 0.55, 1],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0x57FFFFFF),
              Color(0x1AFFFFFF),
              Color(0x29FFFFFF),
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
