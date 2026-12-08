import 'dart:async';

import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../app_scope.dart';

/// 橫向捲動列兩邊的 < > 箭頭：列內容溢出時才出現，撳一下捲約八成可視
/// 闊度（同 FilterBar 的篩選列一致）。到咗嗰邊盡頭就變灰（disabled）
/// 而唔係消失，用戶一眼就知邊邊仲有嘢。拖拉／滑輪捲動不受影響，
/// 照用返傳入的捲動組件。
///
/// 用法：builder 收到一個 ScrollController，將佢交畀你嘅
/// SingleChildScrollView／ListView 即可；亦可傳入現有 controller
/// （例如同時畀 Scrollbar 用）。
class HorizontalScrollArrows extends StatefulWidget {
  const HorizontalScrollArrows({
    super.key,
    required this.builder,
    this.controller,
    this.iconColor,
    this.iconSize = 20,
    this.buttonSize = 28,
    this.stepFraction = 0.8,
  });

  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  /// 外部 controller（唔傳就自己開一個，dispose 時一併釋放）。
  final ScrollController? controller;

  /// 箭頭顏色（深色底的列傳白色）；唔傳就跟主題。
  final Color? iconColor;

  final double iconSize;
  final double buttonSize;

  /// 撳一下捲幾多（可視闊度的比例）。
  final double stepFraction;

  @override
  State<HorizontalScrollArrows> createState() => _HorizontalScrollArrowsState();
}

class _HorizontalScrollArrowsState extends State<HorizontalScrollArrows> {
  ScrollController? _owned;
  bool _hasOverflow = false;
  bool _canLeft = false;
  bool _canRight = false;

  ScrollController get _controller =>
      widget.controller ?? (_owned ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void didUpdateWidget(covariant HorizontalScrollArrows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _owned)?.removeListener(_updateArrows);
      _controller.addListener(_updateArrows);
    }
    // 內容可能變咗（例如換源後 chips 數目唔同）：新版面落位後再查一次。
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_updateArrows);
    _owned?.dispose();
    super.dispose();
  }

  void _updateArrows() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final hasOverflow = position.maxScrollExtent > 1.0;
    final canLeft = position.pixels > 1.0;
    final canRight = position.pixels < position.maxScrollExtent - 1.0;
    if (hasOverflow == _hasOverflow &&
        canLeft == _canLeft &&
        canRight == _canRight) {
      return;
    }
    final overflowChanged = hasOverflow != _hasOverflow;
    setState(() {
      _hasOverflow = hasOverflow;
      _canLeft = canLeft;
      _canRight = canRight;
    });
    if (overflowChanged) {
      // 箭頭出現／消失會改變可視闊度，捲動範圍跟住變：版面落位後再查。
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
    }
  }

  void _scroll(double direction) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final target =
        (position.pixels +
                direction * position.viewportDimension * widget.stepFraction)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble();
    unawaited(
      _controller.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      ),
    );
  }

  Widget _chevron({
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    return Visibility(
      visible: _hasOverflow,
      child: IconButton(
        icon: Icon(icon, size: widget.iconSize, color: widget.iconColor),
        tooltip: zh(tooltip),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints(
          minWidth: widget.buttonSize,
          minHeight: widget.buttonSize,
        ),
        onPressed: enabled ? onPressed : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppScope.formFactorOf(context) == FormFactor.phone) {
      return widget.builder(context, _controller);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _chevron(
          icon: Icons.chevron_left,
          tooltip: zh('向左卷动'),
          enabled: _canLeft,
          onPressed: () => _scroll(-1),
        ),
        Expanded(child: widget.builder(context, _controller)),
        _chevron(
          icon: Icons.chevron_right,
          tooltip: zh('向右卷动'),
          enabled: _canRight,
          onPressed: () => _scroll(1),
        ),
      ],
    );
  }
}
