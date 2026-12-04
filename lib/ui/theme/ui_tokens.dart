import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

@immutable
class AppUiTokens extends ThemeExtension<AppUiTokens> {
  const AppUiTokens({
    required this.radiusXs,
    required this.radiusSm,
    required this.radiusCover,
    required this.radiusCard,
    required this.radiusSheet,
    required this.radiusPill,
    required this.gapXs,
    required this.gapSm,
    required this.gapMd,
    required this.gapLg,
    required this.pagePaddingPhone,
    required this.pagePaddingWide,
    required this.blurSigma,
    required this.blurSigmaCompact,
    required this.borderWidth,
    required this.borderColor,
    required this.specularHighlight,
    required this.bottomRim,
    required this.shadowColor,
    required this.cardShadowColor,
  });

  factory AppUiTokens.fromBrightness(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return AppUiTokens(
      radiusXs: 8,
      radiusSm: 12,
      radiusCover: 14,
      radiusCard: 16,
      radiusSheet: 24,
      radiusPill: 999,
      gapXs: 6,
      gapSm: 8,
      gapMd: 12,
      gapLg: 16,
      pagePaddingPhone: 16,
      pagePaddingWide: 20,
      blurSigma: 22,
      blurSigmaCompact: 18,
      borderWidth: 0.9,
      borderColor: dark
          ? Colors.white.withValues(alpha: 0.18)
          : Colors.white.withValues(alpha: 0.72),
      specularHighlight: dark
          ? Colors.white.withValues(alpha: 0.34)
          : Colors.white.withValues(alpha: 0.92),
      bottomRim: dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.white.withValues(alpha: 0.45),
      shadowColor: Colors.black.withValues(alpha: dark ? 0.38 : 0.10),
      cardShadowColor: Colors.black.withValues(alpha: dark ? 0.24 : 0.06),
    );
  }

  final double radiusXs;
  final double radiusSm;
  final double radiusCover;
  final double radiusCard;
  final double radiusSheet;
  final double radiusPill;
  final double gapXs;
  final double gapSm;
  final double gapMd;
  final double gapLg;
  final double pagePaddingPhone;
  final double pagePaddingWide;
  final double blurSigma;
  final double blurSigmaCompact;
  final double borderWidth;
  final Color borderColor;
  final Color specularHighlight;
  final Color bottomRim;
  final Color shadowColor;
  final Color cardShadowColor;

  static AppUiTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppUiTokens>() ??
        AppUiTokens.fromBrightness(theme.brightness);
  }

  @override
  AppUiTokens copyWith({
    double? radiusXs,
    double? radiusSm,
    double? radiusCover,
    double? radiusCard,
    double? radiusSheet,
    double? radiusPill,
    double? gapXs,
    double? gapSm,
    double? gapMd,
    double? gapLg,
    double? pagePaddingPhone,
    double? pagePaddingWide,
    double? blurSigma,
    double? blurSigmaCompact,
    double? borderWidth,
    Color? borderColor,
    Color? specularHighlight,
    Color? bottomRim,
    Color? shadowColor,
    Color? cardShadowColor,
  }) => AppUiTokens(
    radiusXs: radiusXs ?? this.radiusXs,
    radiusSm: radiusSm ?? this.radiusSm,
    radiusCover: radiusCover ?? this.radiusCover,
    radiusCard: radiusCard ?? this.radiusCard,
    radiusSheet: radiusSheet ?? this.radiusSheet,
    radiusPill: radiusPill ?? this.radiusPill,
    gapXs: gapXs ?? this.gapXs,
    gapSm: gapSm ?? this.gapSm,
    gapMd: gapMd ?? this.gapMd,
    gapLg: gapLg ?? this.gapLg,
    pagePaddingPhone: pagePaddingPhone ?? this.pagePaddingPhone,
    pagePaddingWide: pagePaddingWide ?? this.pagePaddingWide,
    blurSigma: blurSigma ?? this.blurSigma,
    blurSigmaCompact: blurSigmaCompact ?? this.blurSigmaCompact,
    borderWidth: borderWidth ?? this.borderWidth,
    borderColor: borderColor ?? this.borderColor,
    specularHighlight: specularHighlight ?? this.specularHighlight,
    bottomRim: bottomRim ?? this.bottomRim,
    shadowColor: shadowColor ?? this.shadowColor,
    cardShadowColor: cardShadowColor ?? this.cardShadowColor,
  );

  @override
  AppUiTokens lerp(covariant ThemeExtension<AppUiTokens>? other, double t) {
    if (other is! AppUiTokens) return this;
    return AppUiTokens(
      radiusXs: lerpDouble(radiusXs, other.radiusXs, t)!,
      radiusSm: lerpDouble(radiusSm, other.radiusSm, t)!,
      radiusCover: lerpDouble(radiusCover, other.radiusCover, t)!,
      radiusCard: lerpDouble(radiusCard, other.radiusCard, t)!,
      radiusSheet: lerpDouble(radiusSheet, other.radiusSheet, t)!,
      radiusPill: lerpDouble(radiusPill, other.radiusPill, t)!,
      gapXs: lerpDouble(gapXs, other.gapXs, t)!,
      gapSm: lerpDouble(gapSm, other.gapSm, t)!,
      gapMd: lerpDouble(gapMd, other.gapMd, t)!,
      gapLg: lerpDouble(gapLg, other.gapLg, t)!,
      pagePaddingPhone: lerpDouble(
        pagePaddingPhone,
        other.pagePaddingPhone,
        t,
      )!,
      pagePaddingWide: lerpDouble(pagePaddingWide, other.pagePaddingWide, t)!,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t)!,
      blurSigmaCompact: lerpDouble(
        blurSigmaCompact,
        other.blurSigmaCompact,
        t,
      )!,
      borderWidth: lerpDouble(borderWidth, other.borderWidth, t)!,
      borderColor: Color.lerp(borderColor, other.borderColor, t)!,
      specularHighlight: Color.lerp(
        specularHighlight,
        other.specularHighlight,
        t,
      )!,
      bottomRim: Color.lerp(bottomRim, other.bottomRim, t)!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
      cardShadowColor: Color.lerp(cardShadowColor, other.cardShadowColor, t)!,
    );
  }
}
