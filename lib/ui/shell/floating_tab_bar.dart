import 'package:flutter/material.dart';

import '../widgets/glass.dart';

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

  static const double height = 56;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassSurface(
        borderRadius: BorderRadius.circular(999),
        blurSigma: 24,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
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

  static const _pillWidth = 48.0;
  static const _pillHeight = 26.0;
  static const _labelHeight = 14.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final foreground = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        key: item.tabKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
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
                  gradient: selected
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            scheme.primaryContainer.withValues(
                              alpha: dark ? 0.85 : 0.90,
                            ),
                            scheme.primaryContainer.withValues(
                              alpha: dark ? 0.55 : 0.65,
                            ),
                          ],
                        )
                      : null,
                  border: selected
                      ? Border.all(
                          color: scheme.primary.withValues(alpha: 0.45),
                          width: 0.9,
                        )
                      : null,
                  borderRadius: BorderRadius.circular(_pillHeight / 2),
                ),
                child: IconTheme(
                  data: IconThemeData(color: foreground, size: 20),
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
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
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
