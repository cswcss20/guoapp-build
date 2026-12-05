import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../search/search_page.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/choice_panel.dart';

List<ChoiceGroup<String>> sourceGroups(
  List<SourceSite> sources, {
  bool showAdult = true,
}) {
  final normal = <ChoiceOption<String>>[];
  final adult = <ChoiceOption<String>>[];
  final comic = <ChoiceOption<String>>[];
  final image = <ChoiceOption<String>>[];
  final novel = <ChoiceOption<String>>[];
  final shortDrama = <ChoiceOption<String>>[];
  for (final source in sources) {
    if (!showAdult && source.adult) continue;
    final option = ChoiceOption(source.id, source.displayName);
    if (source.novel) {
      novel.add(option);
    } else if (source.image) {
      image.add(option);
    } else if (source.comic) {
      comic.add(option);
    } else if (source.shortDrama) {
      shortDrama.add(option);
    } else if (source.adult) {
      adult.add(option);
    } else {
      normal.add(option);
    }
  }
  return [
    if (normal.isNotEmpty) ChoiceGroup(zh('正常影视'), normal),
    if (adult.isNotEmpty) ChoiceGroup(zh('限制级'), adult),
    if (comic.isNotEmpty) ChoiceGroup(zh('漫画'), comic),
    if (image.isNotEmpty) ChoiceGroup(zh('图片'), image),
    if (novel.isNotEmpty) ChoiceGroup(zh('小说'), novel),
    if (shortDrama.isNotEmpty) ChoiceGroup(zh('短剧'), shortDrama),
  ];
}

Future<void> pickSource(
  BuildContext anchor,
  LocalStore store, {
  List<String>? sourceScope,
  String? scopeKey,
}) async {
  final scoped = sourceScope != null && scopeKey != null;
  // 分頁專用範圍（例如影視庫 MacCMS 源）唔喺 exploreSources 入面，
  // 改由全域已開啟清單按範圍篩，唔好用探索頁清單。
  final sources = scoped
      ? [
          for (final site in store.sources)
            if (sourceScope.contains(site.id)) site,
        ]
      : store.exploreSources;
  final current =
      scoped ? store.scopedSource(scopeKey, sourceScope) : store.source;
  final value = await showChoicePanel<String>(
    context: anchor,
    title: '全部站源',
    groups: sourceGroups(
      sources,
      showAdult: store.showAdultContent,
    ),
    selected: current,
    grid: ChoiceGrid.sources,
    searchable: true,
    pinnedValues: store.pinnedSources.toSet(),
    onTogglePin: store.togglePinnedSource,
    // Scoped panels (MacCMS tab) don't reorder: the order is global
    // and a scoped drag would shove the scoped sources to the front
    // of the explore list.
    onReorder: scoped
        ? null
        : (orderedIds) async {
            final seen = orderedIds.toSet();
            final merged = [
              ...orderedIds,
              for (final site in SourceSite.allValues)
                if (!seen.contains(site.id)) site.id,
            ];
            try {
              await store.setSourceOrder(merged);
            } catch (_) {}
          },
    action: (
      label: '管理站源',
      icon: Icons.tune_rounded,
      onPressed: () =>
          openPage<void>(anchor, (_) => ModulesPage(store: store)),
    ),
  );
  if (value == null || value == current) return;
  try {
    if (scoped) {
      await store.setScopedSource(scopeKey, value);
    } else {
      await store.setSource(value);
    }
  } catch (_) {
    if (!anchor.mounted) return;
    ScaffoldMessenger.maybeOf(
      anchor,
    )?.showSnackBar(const SnackBar(content: Text('未能切换站源，请重试')));
  }
}

Future<void> openSearch(
  BuildContext context,
  LocalStore store,
  SourceSite source, {
  String query = '',
  bool scoped = false,
}) => openPage<void>(
  context,
  (_) => SearchPage(store: store, source: source, query: query, scoped: scoped),
);
