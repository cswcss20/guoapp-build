import 'package:flutter/material.dart';

import '../widgets/glass.dart';

/// 手機浮動底部導覽列。
///
/// 取代 Material3 [NavigationBar]：後者的指示器是 64×32 的寬藥丸、標籤在藥丸
/// 下方，塞進 64 高的浮動條後選中項會變成「只有圖示的大藥丸＋脫節的標籤」，
/// 且選中/未選中結構不一致。這裡每個項目結構完全相同：上方固定尺寸的藥丸區
/// 放圖示（選中時藥丸著色，未選中透明），下方固定高度的標籤，基線對齊；
/// 切換選中狀態只有顏色變化，不會跳版。
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<FloatingTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// 導覽列本體高度（唔計外層 padding / 系統安全區）：
  /// 上下 padding 6×2＋項目（padding 2×2＋藥丸 28＋間距 2＋標籤 16）。
  /// 全屏頁面（短視頻）用嚟計底部覆蓋層要抬高幾多。
  static const double height = 62;

  @override
  Widget build(BuildContext context) {
    // 液態玻璃：半透明模糊藥丸。InkWell 需要 Material 祖先，故玻璃層
    // 入面再包一層透明 Material。
    return GlassSurface(
      borderRadius: BorderRadius.circular(28),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _FloatingTab(
                    item: items[i],
                    selected: i == selectedIndex,
                    onTap: () => onSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class FloatingTabItem {
  const FloatingTabItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.tabKey,
  });

  final Widget icon;
  final Widget selectedIcon;
  final String label;
  final Key? tabKey;
}

class _FloatingTab extends StatelessWidget {
  const _FloatingTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final FloatingTabItem item;
  final bool selected;
  final VoidCallback onTap;

  static const _pillWidth = 52.0;
  static const _pillHeight = 28.0;
  static const _labelHeight = 16.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = selected ? scheme.onSurface : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        key: item.tabKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        splashColor: scheme.onSurface.withValues(alpha: 0.06),
        highlightColor: scheme.onSurface.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                width: _pillWidth,
                height: _pillHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.16)
                      : Colors.transparent,
                  border: selected
                      ? Border.all(
                          color: scheme.primary.withValues(alpha: 0.25),
                        )
                      : null,
                  borderRadius: BorderRadius.circular(_pillHeight / 2),
                ),
                child: IconTheme(
                  data: IconThemeData(color: foreground, size: 22),
                  child: selected ? item.selectedIcon : item.icon,
                ),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: _labelHeight,
                child: Center(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 11,
                      height: 1.1,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: foreground,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
