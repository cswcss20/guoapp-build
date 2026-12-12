import 'dart:async';

import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../widgets/focus_ring.dart';

/// 錨定引導（+217）：半透明遮罩挖空高亮目標掣，旁邊出
/// 提示卡（標題＋一句說明＋「知道了」）。目標位置以
/// [targetKey] 嘅實際版面矩形為準，手機／平板／Windows
/// 各自對位。回 true 表示真係顯示過（呼叫方先標記睇過）；
/// 目標未上版面（載入中／已離開頁面）回 false，下次再試。
Future<bool> showCoachMark(
  BuildContext context, {
  required GlobalKey targetKey,
  required String title,
  required String body,
}) async {
  final targetContext = targetKey.currentContext;
  if (targetContext == null) return false;
  final box = targetContext.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return false;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return false;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final screen = MediaQuery.sizeOf(context);
  // 目標完全喺畫面外（例如列表未碌到）就唔出，等下次。
  if (!rect.overlaps(Offset.zero & screen)) return false;

  final done = Completer<void>();
  late final OverlayEntry entry;
  void dismiss() {
    if (done.isCompleted) return;
    entry.remove();
    entry.dispose();
    done.complete();
  }

  entry = OverlayEntry(
    builder: (context) => _CoachMarkOverlay(
      rect: rect,
      title: title,
      body: body,
      onDismiss: dismiss,
    ),
  );
  overlay.insert(entry);
  await done.future;
  return true;
}

class _CoachMarkOverlay extends StatelessWidget {
  const _CoachMarkOverlay({
    required this.rect,
    required this.title,
    required this.body,
    required this.onDismiss,
  });
  final Rect rect;
  final String title;
  final String body;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final hole = rect.inflate(6);
    // 提示卡放目標下面，唔夠位就放上面；闊度上限 340，
    // 水平跟目標中心對齊再夾入畫面邊距。
    const cardWidth = 340.0;
    final width = cardWidth.clamp(0.0, screen.width - 32);
    final left = (hole.center.dx - width / 2).clamp(
      16.0,
      screen.width - width - 16,
    );
    final below = hole.bottom + 14;
    final placeBelow = below + 150 < screen.height - padding.bottom;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 遮罩：挖空目標位置，撳遮罩任何位置都收起引導，
          // 唔好擋住用戶之後嘅手勢。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: CustomPaint(
              painter: _ScrimPainter(hole),
              size: screen,
            ),
          ),
          Positioned.fromRect(
            rect: hole,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.primary, width: 2),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          Positioned(
            left: left,
            width: width,
            top: placeBelow ? below : null,
            bottom: placeBelow ? null : screen.height - hole.top + 14,
            child: Card(
              elevation: 8,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zh(title),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      zh(body),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.55,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FocusRing(
                        radius: 20,
                        child: TextButton(
                          autofocus: true,
                          onPressed: onDismiss,
                          child: Text(zh('知道了')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScrimPainter extends CustomPainter {
  const _ScrimPainter(this.hole);
  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(
        RRect.fromRectAndRadius(hole, const Radius.circular(12)),
      )
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      path,
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
  }

  @override
  bool shouldRepaint(_ScrimPainter oldDelegate) => oldDelegate.hole != hole;
}
