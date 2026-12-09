import 'package:flutter/material.dart';

import '../../zh_script.dart';
import 'bar_button.dart';

/// 目錄顯示方式切換（單一圓形開關掣）。value 為 'grid' / 'list'，
/// 對應 LocalStore 的 catalogDisplayMode 設定。撳一下切換
/// 卡片網格／一行一行列表，圖示顯示目前模式，唔再用佔位的
/// 分段膠囊，等模組名有位顯示完整。
class CatalogDisplayToggle extends StatelessWidget {
  const CatalogDisplayToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final grid = value != 'list';
    return BarButton(
      icon: grid ? Icons.grid_view_rounded : Icons.view_list_rounded,
      tooltip: zh(grid ? '网格' : '列表'),
      onPressed: () => onChanged(grid ? 'list' : 'grid'),
    );
  }
}
