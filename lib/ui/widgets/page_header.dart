import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../app_scope.dart';
import '../theme/ui_tokens.dart';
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
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final phone = AppScope.formFactorOf(context) == FormFactor.phone;
    final tokens = AppUiTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        onBack == null
            ? (phone ? tokens.pagePaddingPhone : tokens.pagePaddingWide)
            : 10,
        phone ? 2 : 4,
        phone ? tokens.gapMd : tokens.gapLg,
        phone ? 2 : 4,
      ),
      child: SizedBox(
        height: phone ? 48 : 54,
        child: Row(
          children: [
            if (onBack != null) ...[
              BarButton(
                icon: Icons.arrow_back_rounded,
                tooltip: zh('返回'),
                onPressed: onBack,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  zh(title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: phone ? 22 : 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ),
            if (actions.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: actions,
              ),
          ],
        ),
      ),
    );
  }
}
