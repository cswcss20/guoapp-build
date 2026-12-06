import 'package:flutter/widgets.dart';

import '../models.dart';

enum CoverBlur { off, adult, all }

class CoverBlurScope extends InheritedWidget {
  const CoverBlurScope({
    super.key,
    required this.mode,
    required this.enabled,
    required this.everywhere,
    required this.onToggle,
    required super.child,
  });
  final CoverBlur mode;
  final bool enabled;
  final bool everywhere;
  final VoidCallback onToggle;

  static CoverBlurScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CoverBlurScope>();

  bool blurs(Drama drama, {required bool explore}) =>
      enabled &&
      (explore || everywhere) &&
      switch (mode) {
        CoverBlur.off => false,
        CoverBlur.adult => SourceSite.isAdult(drama.source),
        CoverBlur.all => true,
      };

  @override
  bool updateShouldNotify(CoverBlurScope oldWidget) =>
      mode != oldWidget.mode ||
      enabled != oldWidget.enabled ||
      everywhere != oldWidget.everywhere;
}

/// 分頁專用「模糊限制級封面」：每個分頁（發現／影視庫）自己開關，
/// 開啟後只模糊該分頁內限制級站源的封面，正常站源不受影響。
/// 與全域 [CoverBlurScope] 疊加生效（任一要求模糊即模糊），
/// 不改變全域開關的既有行為。限制級判定跟全域一致：
/// [SourceSite.isAdult]（站源 adult 旗標，含 MacCMS 限制級源）。
class AdultCoverBlurScope extends InheritedWidget {
  const AdultCoverBlurScope({
    super.key,
    required this.enabled,
    required super.child,
  });
  final bool enabled;

  static AdultCoverBlurScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdultCoverBlurScope>();

  bool blurs(Drama drama) => enabled && SourceSite.isAdult(drama.source);

  @override
  bool updateShouldNotify(AdultCoverBlurScope oldWidget) =>
      enabled != oldWidget.enabled;
}
