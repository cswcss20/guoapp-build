import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../app_scope.dart';
import '../theme/motion.dart';
import 'bar_button.dart';
import 'choice_panel.dart';
import 'focus_ring.dart';
import 'glass.dart';

class CategoryTabs<T> extends StatefulWidget {
  const CategoryTabs({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.onShowAll,
    this.pager,
  });
  final List<ChoiceOption<T>> options;
  final T selected;
  final PageController? pager;
  final ValueChanged<T> onSelected;
  final void Function(BuildContext anchor)? onShowAll;

  @override
  State<CategoryTabs<T>> createState() => _CategoryTabsState<T>();
}

class _CategoryTabsState<T> extends State<CategoryTabs<T>> {
  final _scroll = ScrollController();
  final _keys = <T, GlobalKey>{};
  final _row = GlobalKey();
  bool _overflows = false;
  bool _canLeft = false;
  bool _canRight = false;
  Rect? _indicator;
  bool _sliding = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void didUpdateWidget(covariant CategoryTabs<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
    // 分類可能換咗（換源）：新版面落位後再查箭頭狀態。
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void dispose() {
    _scroll.removeListener(_updateArrows);
    _scroll.dispose();
    super.dispose();
  }

  void _updateArrows() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final canLeft = position.pixels > 1.0;
    final canRight = position.pixels < position.maxScrollExtent - 1.0;
    if (canLeft == _canLeft && canRight == _canRight) return;
    setState(() {
      _canLeft = canLeft;
      _canRight = canRight;
    });
  }

  void _scrollBy(double direction) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.8)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
    unawaited(
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      ),
    );
  }

  void _reveal() {
    final context = _keys[widget.selected]?.currentContext;
    if (context == null || !mounted) return;
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  void _measure(double inset) {
    if (!mounted) return;
    final tab = _keys[widget.selected]?.currentContext?.findRenderObject();
    final row = _row.currentContext?.findRenderObject();
    if (tab is! RenderBox || row is! RenderBox || !tab.attached) return;
    final origin = tab.localToGlobal(Offset.zero, ancestor: row);
    final rect = Rect.fromLTWH(
      origin.dx + inset,
      0,
      tab.size.width - inset * 2,
      0,
    );
    if (rect == _indicator) return;
    setState(() {
      _sliding = _indicator != null;
      _indicator = rect;
    });
  }

  bool _metricsChanged(ScrollMetricsNotification notification) {
    final overflows = notification.metrics.maxScrollExtent > 0;
    if (overflows != _overflows) {
      setState(() => _overflows = overflows);
      // 箭頭出現／消失會改變可視闊度：新版面落位後更新箭頭狀態。
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final form = AppScope.formFactorOf(context);
    final colors = Theme.of(context).colorScheme;
    final (height, fontSize, padding, fade) = switch (form) {
      FormFactor.phone => (48.0, 15.0, 12.0, 32.0),
      FormFactor.pad || FormFactor.window => (48.0, 14.0, 14.0, 40.0),
      FormFactor.television => (44.0, 16.0, 16.0, 48.0),
    };
    // 防禦：來源分類若有重複 value，GlobalKey 會重用撞 key 灰屏；
    // 先按 value 去重（保留首個）。
    final seenValues = <T>{};
    final options = [
      for (final option in widget.options)
        if (seenValues.add(option.value)) option,
    ];
    _keys.removeWhere(
      (value, _) => !options.any((option) => option.value == value),
    );
    final television = form == FormFactor.television;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure(padding));
    final indicator = _indicator;
    final showAll = switch (widget.onShowAll) {
      final onShowAll? when _overflows => Padding(
        padding: EdgeInsets.only(right: television ? 10 : 0),
        child: Builder(
          builder: (anchor) => BarButton(
            icon: Icons.grid_view_rounded,
            tooltip: '全部分类',
            onPressed: () => onShowAll(anchor),
          ),
        ),
      ),
      _ => null,
    };
    return Container(
      height: height,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          if (television) ?showAll,
          // 兩邊 < > 箭頭（同篩選列一致）：溢出先出現，撳一下捲八成
          // 可視闊度；到盡頭變灰。電視端靠遙控焦點，唔加。
          if (!television)
            Visibility(
              visible: _overflows,
              child: BarButton(
                icon: Icons.chevron_left,
                tooltip: zh('向左捲動'),
                onPressed: _canLeft ? () => _scrollBy(-1) : null,
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                NotificationListener<ScrollMetricsNotification>(
                  onNotification: _metricsChanged,
                  // 桌面滾輪預設只捲垂直方向，橫向 tab 列用滾輪捲唔郁；
                  // 將滾輪 delta 轉做橫向捲動，滑鼠拖拉亦可捲。
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is! PointerScrollEvent) return;
                      if (!_scroll.hasClients) return;
                      final delta =
                          event.scrollDelta.dy + event.scrollDelta.dx;
                      if (delta == 0) return;
                      final position = _scroll.position;
                      final target = (position.pixels + delta).clamp(
                        position.minScrollExtent,
                        position.maxScrollExtent,
                      );
                      if (target != position.pixels) {
                        _scroll.jumpTo(target);
                      }
                    },
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.mouse,
                          PointerDeviceKind.trackpad,
                        },
                      ),
                      child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.only(
                      left: form == FormFactor.phone ? 4 : 0,
                    ),
                    child: Stack(
                      key: _row,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final option in options)
                              KeyedSubtree(
                                key: _keys.putIfAbsent(
                                  option.value,
                                  GlobalKey.new,
                                ),
                                child: _Tab(
                                  label: option.label,
                                  selected: option.value == widget.selected,
                                  fontSize: fontSize,
                                  padding: padding,
                                  onTap: () => widget.onSelected(option.value),
                                ),
                              ),
                          ],
                        ),
                        if (widget.pager case final pager?)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _PagerIndicator(
                                  pager: pager,
                                  row: _row,
                                  tabs: [
                                    for (final option in options)
                                      _keys.putIfAbsent(
                                        option.value,
                                        GlobalKey.new,
                                      ),
                                  ],
                                  selected: options.indexWhere(
                                    (option) => option.value == widget.selected,
                                  ),
                                  inset: padding,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                          )
                        else if (indicator != null)
                          AnimatedPositioned(
                            duration: _sliding
                                ? Motion.of(context, Motion.medium)
                                : Duration.zero,
                            curve: Motion.standard,
                            left: indicator.left,
                            width: indicator.width,
                            bottom: 0,
                            height: 3,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                      ),
                    ),
                  ),
                ),
                if (_overflows)
                  Positioned(
                    top: 0,
                    right: 0,
                    bottom: 0,
                    width: fade,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              colors.surface.withValues(alpha: 0),
                              colors.surface,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!television)
            Visibility(
              visible: _overflows,
              child: BarButton(
                icon: Icons.chevron_right,
                tooltip: zh('向右捲動'),
                onPressed: _canRight ? () => _scrollBy(1) : null,
              ),
            ),
          if (!television) ?showAll,
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.selected,
    required this.fontSize,
    required this.padding,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final double fontSize;
  final double padding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // chip 用液態玻璃樣式（半透明漸層＋高光邊，唔用 BackdropFilter，
    // 避免橫向捲動時逐 chip 模糊食效能）；電視維持實色（焦點導航）。
    if (!AppScope.of(context).television) {
      return FocusRing(
        radius: 999,
        offset: -3,
        child: GlassChip(
          label: label,
          selected: selected,
          onTap: onTap,
          fontSize: fontSize,
          padding: EdgeInsets.symmetric(horizontal: padding, vertical: 6),
        ),
      );
    }
    return Semantics(
      selected: selected,
      child: FocusRing(
        radius: 999,
        offset: -3,
        child: InkWell(
          onTap: onTap,
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.standard,
            decoration: ShapeDecoration(
              shape: StadiumBorder(
                side: BorderSide(
                  color: selected
                      ? colors.primaryContainer
                      : colors.outlineVariant,
                ),
              ),
              color: selected
                  ? colors.primaryContainer
                  : colors.surfaceContainerLowest,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              child: Center(
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  end: selected
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                ),
                duration: Motion.of(context, Motion.medium),
                curve: Motion.standard,
                builder: (context, color, _) => Text(
                  label,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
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

class _PagerIndicator extends CustomPainter {
  _PagerIndicator({
    required this.pager,
    required this.row,
    required this.tabs,
    required this.selected,
    required this.inset,
    required this.color,
  }) : super(repaint: pager);
  final PageController pager;
  final GlobalKey row;
  final List<GlobalKey> tabs;
  final int selected;
  final double inset;
  final Color color;

  Rect? _rect(int index) {
    if (index < 0 || index >= tabs.length) return null;
    final tab = tabs[index].currentContext?.findRenderObject();
    final parent = row.currentContext?.findRenderObject();
    if (tab is! RenderBox || parent is! RenderBox || !tab.hasSize) return null;
    final origin = tab.localToGlobal(Offset.zero, ancestor: parent);
    return Rect.fromLTWH(origin.dx + inset, 0, tab.size.width - inset * 2, 0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final page =
        pager.hasClients &&
            pager.positions.length == 1 &&
            pager.position.hasContentDimensions
        ? pager.page ?? selected.toDouble()
        : selected.toDouble();
    final low = page.floor();
    final from = _rect(low);
    final to = _rect(low + 1) ?? from;
    if (from == null || to == null) return;
    final rect = Rect.lerp(from, to, page - low)!;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(rect.left, size.height - 3, rect.width, 3),
        topLeft: const Radius.circular(3),
        topRight: const Radius.circular(3),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_PagerIndicator oldDelegate) => true;
}
