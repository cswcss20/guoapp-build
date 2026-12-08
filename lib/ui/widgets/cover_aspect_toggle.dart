import 'package:flutter/material.dart';

import '../../zh_script.dart';
import 'bar_button.dart';

/// 卡片封面直圖／橫圖切換（單一圓形開關掣）。value 為 'portrait' / 'landscape'，
/// 對應 LocalStore 的 coverCardAspect 設定。撳一下切換直圖／橫圖，
/// 圖示顯示目前模式（直向／橫向矩形），唔再用佔位的分段膠囊，
/// 等模組名有位顯示完整。
class CoverAspectToggle extends StatelessWidget {
  const CoverAspectToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final portrait = value != 'landscape';
    return BarButton(
      icon: portrait
          ? Icons.crop_portrait_rounded
          : Icons.crop_landscape_rounded,
      tooltip: zh(portrait ? '直图' : '横图'),
      onPressed: () => onChanged(portrait ? 'landscape' : 'portrait'),
    );
  }
}
