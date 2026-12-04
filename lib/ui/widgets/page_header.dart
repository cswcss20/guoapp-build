import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../app_scope.dart';
import 'bar_button.dart';

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.actions = const [],
    this.onBack,
  });
  final String title;
  final List<Widget> actions;

  /// 非 null 時標題左邊出返回掣（畀推入式頁面用；分頁根頁面唔傳）。
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(onBack == null ? 20 : 8, 0, 8, 0),
    child: SizedBox(
      height: AppScope.formFactorOf(context) == FormFactor.phone ? 56 : 64,
      child: Row(
        children: [
          if (onBack != null) ...[
            BarButton(
              icon: Icons.arrow_back_rounded,
              tooltip: zh('返回'),
              onPressed: onBack,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                zh(title),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    ),
  );
}
