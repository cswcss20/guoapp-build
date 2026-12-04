import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../widgets/glass.dart';

class PlayerGlassPill extends StatelessWidget {
  const PlayerGlassPill({
    super.key,
    required this.child,
    this.height,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.radius = 999,
  });

  final Widget child;
  final double? height;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final blurEnabled = GlassQualityScope.blurEnabledOf(context);
    final borderRadius = BorderRadius.circular(radius);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.black.withValues(alpha: blurEnabled ? 0.56 : 0.78),
            Colors.black.withValues(alpha: blurEnabled ? 0.36 : 0.64),
          ],
        ),
        borderRadius: borderRadius,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 0.9,
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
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
                      Colors.white.withValues(alpha: 0),
                      Colors.white.withValues(alpha: 0.36),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Container(
            height: height,
            padding: padding,
            alignment: height == null ? null : Alignment.center,
            child: child,
          ),
        ],
      ),
    );
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: borderRadius,
        child: blurEnabled
            ? BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: content,
              )
            : content,
      ),
    );
  }
}

class PlayerGlassIconPill extends StatelessWidget {
  const PlayerGlassIconPill({
    super.key,
    required this.icon,
    required this.label,
    this.height = 38,
    this.iconSize = 18,
    this.fontSize = 14,
    this.spacing = 6,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
  });

  final IconData icon;
  final String label;
  final double height;
  final double iconSize;
  final double fontSize;
  final double spacing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => PlayerGlassPill(
    height: height,
    padding: padding,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: spacing,
      children: [
        Icon(icon, size: iconSize, color: Colors.white),
        Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}
