import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../zh_script.dart';
import '../app_scope.dart';
import 'focus_ring.dart';
import 'glass.dart';

class ChoiceOption<T> {
  const ChoiceOption(this.value, this.label);
  final T value;
  final String label;
}

class ChoiceGroup<T> {
  const ChoiceGroup(this.header, this.options);
  final String header;
  final List<ChoiceOption<T>> options;
}

class ChoiceGrid {
  const ChoiceGrid({
    required this.phone,
    required this.wide,
    required this.television,
    required this.wideWidth,
    required this.televisionWidth,
  });
  final int phone;
  final int wide;
  final int television;
  final double wideWidth;
  final double televisionWidth;

  static const sources = ChoiceGrid(
    phone: 3,
    wide: 3,
    television: 2,
    wideWidth: 420,
    televisionWidth: 400,
  );
  static const categories = ChoiceGrid(
    phone: 4,
    wide: 5,
    television: 4,
    wideWidth: 520,
    televisionWidth: 440,
  );
}

typedef ChoiceAction = ({String label, IconData icon, VoidCallback onPressed});

Future<T?> showChoicePanel<T>({
  required BuildContext context,
  required String title,
  List<ChoiceOption<T>> options = const [],
  List<ChoiceGroup<T>>? groups,
  required T? selected,
  required ChoiceGrid grid,
  ChoiceAction? action,
  Future<void> Function(List<T> ordered)? onReorder,
  bool searchable = false,
  Set<T>? pinnedValues,
  Future<void> Function(T value)? onTogglePin,
}) {
  final form = AppScope.formFactorOf(context);
  Widget panel(BuildContext context) => _ChoicePanel<T>(
    form: form,
    title: title,
    options: options,
    groups: groups,
    selected: selected,
    columns: switch (form) {
      FormFactor.phone => grid.phone,
      FormFactor.pad || FormFactor.window => grid.wide,
      FormFactor.television => grid.television,
    },
    action: action,
    onReorder: form == FormFactor.television ? null : onReorder,
    searchable: searchable && form != FormFactor.television,
    pinnedValues: pinnedValues,
    onTogglePin: form == FormFactor.television ? null : onTogglePin,
  );
  switch (form) {
    case FormFactor.phone:
      return showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxHeight: 640),
        builder: panel,
      );
    case FormFactor.pad || FormFactor.window:
      return showAnchoredPanel<T>(
        context: context,
        width: grid.wideWidth,
        builder: panel,
      );
    case FormFactor.television:
      return showGeneralDialog<T>(
        context: context,
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        barrierColor: Colors.black54,
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (context, _, _) => Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: grid.televisionWidth,
            height: double.infinity,
            child: GlassSurface(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(24),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: panel(context),
              ),
            ),
          ),
        ),
        transitionBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          ),
          child: child,
        ),
      );
  }
}

Future<T?> showAnchoredPanel<T>({
  required BuildContext context,
  required double width,
  required WidgetBuilder builder,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final anchor = context.findRenderObject()! as RenderBox;
  return navigator.push(
    _AnchoredRoute<T>(
      anchor:
          anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size,
      width: width,
      builder: builder,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

typedef _DragPayload<T> = ({int group, int index, T value});

class _ChoicePanel<T> extends StatefulWidget {
  const _ChoicePanel({
    required this.form,
    required this.title,
    required this.options,
    required this.groups,
    required this.selected,
    required this.columns,
    required this.action,
    this.onReorder,
    this.searchable = false,
    this.pinnedValues,
    this.onTogglePin,
  });
  final FormFactor form;
  final String title;
  final List<ChoiceOption<T>> options;
  final List<ChoiceGroup<T>>? groups;
  final T? selected;
  final int columns;
  final ChoiceAction? action;
  final Future<void> Function(List<T> ordered)? onReorder;
  final bool searchable;
  final Set<T>? pinnedValues;
  final Future<void> Function(T value)? onTogglePin;

  @override
  State<_ChoicePanel<T>> createState() => _ChoicePanelState<T>();
}

class _ChoicePanelState<T> extends State<_ChoicePanel<T>> {
  final _search = TextEditingController();
  late List<ChoiceOption<T>> _options;
  late List<({String header, List<ChoiceOption<T>> options})> _sections;
  late Set<T> _pinned;
  bool _pinMode = false;

  @override
  void initState() {
    super.initState();
    _syncFromWidget();
  }

  @override
  void didUpdateWidget(covariant _ChoicePanel<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options != widget.options ||
        oldWidget.groups != widget.groups ||
        oldWidget.pinnedValues != widget.pinnedValues) {
      _syncFromWidget();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _syncFromWidget() {
    _options = List<ChoiceOption<T>>.of(widget.options);
    _sections = [
      for (final group in widget.groups ?? <ChoiceGroup<T>>[])
        if (group.options.isNotEmpty)
          (
            header: group.header,
            options: List<ChoiceOption<T>>.of(group.options),
          ),
    ];
    _pinned = Set<T>.of(widget.pinnedValues ?? const {});
  }

  void _togglePin(T value) {
    final onTogglePin = widget.onTogglePin;
    if (onTogglePin == null) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_pinned.remove(value)) _pinned.add(value);
    });
    unawaited(onTogglePin(value));
  }

  void _moveItem(int groupIndex, int from, int to) {
    if (from == to) return;
    setState(() {
      final list = groupIndex < 0 ? _options : _sections[groupIndex].options;
      final item = list.removeAt(from);
      list.insert(to, item);
    });
    final onReorder = widget.onReorder;
    if (onReorder == null) return;
    final ordered = _sections.isEmpty
        ? [for (final option in _options) option.value]
        : [
            for (final section in _sections)
              for (final option in section.options) option.value,
          ];
    unawaited(onReorder(ordered));
  }

  bool _matchesQuery(ChoiceOption<T> option, String query) {
    if (query.isEmpty) return true;
    return option.label.toLowerCase().contains(query);
  }

  List<ChoiceOption<T>> _pinnedOptions(String query) {
    if (_pinned.isEmpty) return const [];
    final all = _sections.isEmpty
        ? _options
        : [
            for (final section in _sections) ...section.options,
          ];
    final seen = <T>{};
    return [
      for (final option in all)
        if (_pinned.contains(option.value) &&
            seen.add(option.value) &&
            _matchesQuery(option, query))
          option,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final form = widget.form;
    final television = form == FormFactor.television;
    final spacing = television ? 12.0 : 8.0;
    final query = _search.text.trim().toLowerCase();
    final total = _sections.isEmpty
        ? _options.length
        : _sections.fold(0, (sum, group) => sum + group.options.length);
    final reorderable = widget.onReorder != null && query.isEmpty && !_pinMode;
    final pinnable = widget.onTogglePin != null;
    final pinnedList = _pinnedOptions(query);
    final filteredOptions = [
      for (final option in _options)
        if (_matchesQuery(option, query)) option,
    ];
    final filteredSections = [
      for (final (index, section) in _sections.indexed)
        if (section.options.any((option) => _matchesQuery(option, query)))
          (
            index: index,
            header: section.header,
            options: [
              for (final option in section.options)
                if (_matchesQuery(option, query)) option,
            ],
          ),
    ];
    final header = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: (television ? text.headlineSmall : text.titleLarge)
                    ?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: television || form == FormFactor.phone
                          ? null
                          : 17,
                    ),
              ),
              Text(
                _pinMode
                    ? zh('点击站源即可置顶或取消置顶')
                    : widget.onReorder != null
                    ? zh('$total 个 · 长按拖动排序')
                    : zh('$total 个'),
                style: (television ? text.bodyMedium : text.bodySmall)
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (pinnable)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: GlassChip(
              label: zh(_pinMode ? '完成' : '置顶'),
              selected: _pinMode,
              height: 30,
              fontSize: 12.5,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              onTap: () => setState(() => _pinMode = !_pinMode),
            ),
          ),
        if (form == FormFactor.phone)
          IconButton(
            tooltip: zh('关闭'),
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
    return Padding(
      padding: switch (form) {
        FormFactor.phone => const EdgeInsets.fromLTRB(16, 0, 4, 20),
        FormFactor.pad ||
        FormFactor.window => const EdgeInsets.fromLTRB(16, 12, 16, 12),
        FormFactor.television => const EdgeInsets.fromLTRB(32, 36, 48, 32),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (widget.searchable) ...[
            const SizedBox(height: 10),
            Padding(
              padding: EdgeInsets.only(
                right: form == FormFactor.phone ? 12 : 0,
              ),
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: zh('搜索站源…'),
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: BorderSide(color: glassBorderColor(context)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: BorderSide(color: glassBorderColor(context)),
                    ),
                  ),
                ),
              ),
            ),
          ],
          SizedBox(height: television ? 20 : 10),
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(
                right: form == FormFactor.phone ? 12 : 0,
              ),
              child: _sections.isEmpty && pinnedList.isEmpty
                  ? _grid(
                      context,
                      filteredOptions,
                      spacing,
                      groupIndex: -1,
                      reorderable: reorderable,
                    )
                  : SingleChildScrollView(
                      padding: EdgeInsets.all(television ? 12 : 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (pinnedList.isNotEmpty) ...[
                            Row(
                              spacing: 4,
                              children: [
                                Icon(
                                  Icons.star_rounded,
                                  size: 15,
                                  color: colors.primary,
                                ),
                                Text(
                                  zh('常用置顶'),
                                  style:
                                      (television
                                              ? text.titleMedium
                                              : text.titleSmall)
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: colors.primary,
                                          ),
                                ),
                              ],
                            ),
                            SizedBox(height: spacing),
                            _grid(
                              context,
                              pinnedList,
                              spacing,
                              groupIndex: -2,
                              nested: true,
                              reorderable: false,
                            ),
                            if (filteredSections.isNotEmpty ||
                                filteredOptions.isNotEmpty)
                              SizedBox(height: spacing * 2),
                          ],
                          if (_sections.isEmpty)
                            _grid(
                              context,
                              filteredOptions,
                              spacing,
                              groupIndex: -1,
                              nested: true,
                              reorderable: reorderable,
                            )
                          else
                            for (final (i, group) in filteredSections.indexed) ...[
                              if (i > 0) SizedBox(height: spacing * 2),
                              Text(
                                group.header,
                                style:
                                    (television
                                            ? text.titleMedium
                                            : text.titleSmall)
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: colors.onSurfaceVariant,
                                        ),
                              ),
                              SizedBox(height: spacing),
                              _grid(
                                context,
                                group.options,
                                spacing,
                                groupIndex: group.index,
                                nested: true,
                                reorderable: reorderable,
                              ),
                            ],
                          if (pinnedList.isEmpty &&
                              filteredSections.isEmpty &&
                              filteredOptions.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 28),
                              child: Center(
                                child: Text(
                                  zh('没有匹配的站源'),
                                  style: text.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
          if (widget.action case final action?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FocusRing(
                radius: 999,
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    action.onPressed();
                  },
                  icon: Icon(action.icon),
                  label: Text(zh(action.label)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    List<ChoiceOption<T>> items,
    double spacing, {
    required int groupIndex,
    bool nested = false,
    bool reorderable = false,
  }) {
    final form = widget.form;
    final television = form == FormFactor.television;
    return GridView.builder(
      shrinkWrap: true,
      physics: nested ? const NeverScrollableScrollPhysics() : null,
      padding: nested ? EdgeInsets.zero : EdgeInsets.all(television ? 12 : 6),
      itemCount: items.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.columns,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
        mainAxisExtent: switch (form) {
          FormFactor.phone => 44,
          FormFactor.pad || FormFactor.window => 36,
          FormFactor.television => 48,
        },
      ),
      itemBuilder: (context, index) {
        final option = items[index];
        final isPinned = _pinned.contains(option.value);
        final cell = _ChoiceCell<T>(
          option: option,
          selected: option.value == widget.selected,
          form: form,
          pinned: isPinned,
          showPinIndicator: _pinMode || isPinned,
          onTap: _pinMode
              ? () => _togglePin(option.value)
              : () => Navigator.pop(context, option.value),
          onSecondaryTap: widget.onTogglePin == null
              ? null
              : () => _togglePin(option.value),
        );
        if (!reorderable) return cell;
        final radius = switch (form) {
          FormFactor.phone => 12.0,
          FormFactor.pad || FormFactor.window => 10.0,
          FormFactor.television => 14.0,
        };
        return LayoutBuilder(
          builder: (context, constraints) => DragTarget<_DragPayload<T>>(
            onWillAcceptWithDetails: (details) =>
                details.data.group == groupIndex &&
                details.data.index != index,
            onAcceptWithDetails: (details) {
              unawaited(HapticFeedback.selectionClick());
              _moveItem(groupIndex, details.data.index, index);
            },
            builder: (context, candidate, _) {
              final hovering = candidate.isNotEmpty;
              return LongPressDraggable<_DragPayload<T>>(
                delay: const Duration(milliseconds: 220),
                data: (group: groupIndex, index: index, value: option.value),
                onDragStarted: () => unawaited(HapticFeedback.mediumImpact()),
                feedback: Material(
                  type: MaterialType.transparency,
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: Transform.scale(
                      scale: 1.05,
                      child: DecoratedBox(
                        decoration: glassCellDecoration(
                          context,
                          selected: true,
                          borderRadius: BorderRadius.circular(radius),
                        ),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              zhContent(option.label),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                childWhenDragging: Opacity(opacity: 0.35, child: cell),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  decoration: hovering
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                            width: 1.8,
                          ),
                        )
                      : null,
                  child: cell,
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _ChoiceCell<T> extends StatelessWidget {
  const _ChoiceCell({
    required this.option,
    required this.selected,
    required this.form,
    required this.onTap,
    this.pinned = false,
    this.showPinIndicator = false,
    this.onSecondaryTap,
  });
  final ChoiceOption<T> option;
  final bool selected;
  final FormFactor form;
  final VoidCallback onTap;
  final bool pinned;
  final bool showPinIndicator;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = switch (form) {
      FormFactor.phone => 12.0,
      FormFactor.pad || FormFactor.window => 10.0,
      FormFactor.television => 14.0,
    };
    return FocusRing(
      radius: radius,
      child: DecoratedBox(
        decoration: glassCellDecoration(
          context,
          selected: selected,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              autofocus: selected,
              focusColor: Colors.transparent,
              onTap: onTap,
              onSecondaryTap: onSecondaryTap,
              child: Semantics(
                selected: selected,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 3,
                      children: [
                        if (showPinIndicator)
                          Icon(
                            pinned
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 13,
                            color: pinned
                                ? colors.primary
                                : colors.onSurfaceVariant.withValues(alpha: 0.6),
                          ),
                        Flexible(
                          child: Text(
                            zhContent(option.label),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: form == FormFactor.television ? 15 : 14,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected
                                  ? colors.onPrimaryContainer
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnchoredRoute<T> extends PopupRoute<T> {
  _AnchoredRoute({
    required this.anchor,
    required this.width,
    required this.builder,
    required this.barrierLabel,
  });
  final Rect anchor;
  final double width;
  final WidgetBuilder builder;
  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildPage(BuildContext context, _, _) {
    return CustomSingleChildLayout(
      delegate: _AnchoredLayout(anchor, width),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          type: MaterialType.transparency,
          child: builder(context),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    _,
    Widget child,
  ) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
    child: child,
  );
}

class _AnchoredLayout extends SingleChildLayoutDelegate {
  const _AnchoredLayout(this.anchor, this.width);
  final Rect anchor;
  final double width;
  static const _margin = 16.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    // 錨點下方唔夠位（例如錨點貼近畫面底、甚至誤傳成頁
    // RenderBox）時改用上方空間，唔好俾面板高度變 0 隱形：
    // 隱形面板嘅 barrier 會食晒之後嘅點擊，成頁撳唔到。
    final below = constraints.maxHeight - anchor.bottom - 6 - _margin;
    final above = anchor.top - 6 - _margin;
    final available = math.max(below, above);
    return BoxConstraints(
      maxWidth: math.min(width, constraints.maxWidth - _margin * 2),
      minWidth: math.min(width, constraints.maxWidth - _margin * 2),
      maxHeight: available > 0
          ? available
          : math.max(0, constraints.maxHeight - _margin * 2),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final belowTop = anchor.bottom + 6;
    final fitsBelow = belowTop + childSize.height <= size.height - _margin;
    final y = fitsBelow ? belowTop : anchor.top - 6 - childSize.height;
    return Offset(
      (anchor.right - childSize.width).clamp(
        _margin,
        math.max(_margin, size.width - childSize.width - _margin),
      ),
      y.clamp(_margin, math.max(_margin, size.height - childSize.height - _margin)),
    );
  }

  @override
  bool shouldRelayout(_AnchoredLayout oldDelegate) =>
      anchor != oldDelegate.anchor || width != oldDelegate.width;
}
