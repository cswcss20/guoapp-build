import 'package:flutter/material.dart';

import '../../same_title.dart';
import '../../zh_script.dart';
import '../widgets/focus_ring.dart';
import '../widgets/glass.dart';

/// 詳情頁「其他平台同名剧」區塊：風格跟「系列多季」選擇器一樣
///（GlassCard＋標題列＋展開後卡片列表）。收起時只見標題列，
///展開後逐項列出其他短劇模組嘅同名劇：模組名＋最新話數＋
///新鮮度（「更新于 X 分钟前」）；撳任何一項跳去嗰個模組嘅詳情頁。
///標題列嘅刷新掣即查最新集數；下拉刷新亦會重查。
class SameTitleStrip extends StatelessWidget {
  const SameTitleStrip({
    super.key,
    required this.snapshot,
    required this.loading,
    required this.fillingCounts,
    required this.expanded,
    required this.metaSize,
    required this.tagSize,
    required this.sectionSize,
    required this.onToggle,
    required this.onRefresh,
    required this.onOpen,
  });
  final SameTitleSnapshot snapshot;
  final bool loading;

  /// 集數背景補緊：未有集數嘅項顯示「正在查询集数…」，唔係「集数未知」。
  final bool fillingCounts;
  final bool expanded;
  final double metaSize, tagSize, sectionSize;
  final VoidCallback onToggle;
  final VoidCallback onRefresh;
  final ValueChanged<SameTitleMatch> onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final matches = snapshot.matches;
    return GlassCard(
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: onToggle,
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.copy_all_rounded,
                            size: 16,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            zh('其他平台同名剧'),
                            style: TextStyle(
                              fontSize: sectionSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: .16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              zh('共 ${matches.length} 个平台'),
                              style: TextStyle(
                                fontSize: tagSize,
                                color: colors.primary,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            expanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (loading)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    IconButton(
                      tooltip: zh('刷新最新集数'),
                      visualDensity: VisualDensity.compact,
                      onPressed: onRefresh,
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (expanded)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  spacing: 8,
                  children: [
                    for (final match in matches) _card(context, match),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, SameTitleMatch match) {
    final colors = Theme.of(context).colorScheme;
    final known = match.knownEpisodes;
    final episodes = known != null
        ? zh('共 $known 集')
        : fillingCounts
        ? zh('正在查询集数…')
        : zh('集数未知');
    final freshness = zh(sameTitleAgeText(snapshot.fetchedAt));
    return FocusRing(
      radius: 12,
      child: DecoratedBox(
        decoration: glassCellDecoration(
          context,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onOpen(match),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        Text(
                          match.source.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: metaSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '$episodes · $freshness',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: tagSize,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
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
