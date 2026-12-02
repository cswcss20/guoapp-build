import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../search/search_page.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/choice_panel.dart';

/// Groups sources for the picker: 正常影视 first, then 限制级, then 漫画.
/// A comic source always lands in 漫画 even if it is also adult; the
/// order inside each group follows [sources].
List<ChoiceGroup<String>> sourceGroups(List<SourceSite> sources) {
  final normal = <ChoiceOption<String>>[];
  final adult = <ChoiceOption<String>>[];
  final comic = <ChoiceOption<String>>[];
  for (final source in sources) {
    final option = ChoiceOption(source.id, source.name);
    if (source.comic) {
      comic.add(option);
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
  ];
}

Future<void> pickSource(BuildContext anchor, LocalStore store) async {
  final value = await showChoicePanel<String>(
    context: anchor,
    title: '全部站源',
    groups: sourceGroups(store.exploreSources),
    selected: store.source,
    grid: ChoiceGrid.sources,
    action: store.profile.admin
        ? (
            label: '管理站源',
            icon: Icons.tune_rounded,
            onPressed: () =>
                openPage<void>(anchor, (_) => ModulesPage(store: store)),
          )
        : null,
  );
  if (value == null || value == store.source) return;
  try {
    await store.setSource(value);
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
}) => openPage<void>(
  context,
  (_) => SearchPage(store: store, source: source, query: query),
);
