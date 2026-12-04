import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../shell/app_shell.dart';
import '../theme/ui_tokens.dart';
import 'focus_ring.dart';
import 'page_header.dart';

class AdaptivePageScaffold extends StatelessWidget {
  const AdaptivePageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.onBack,
    this.maxWideWidth = 960,
    this.bottomPadding = 24,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final double? maxWideWidth;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final form = AppScope.formFactorOf(context);
    final tokens = AppUiTokens.of(context);
    final horizontal = switch (form) {
      FormFactor.phone => tokens.pagePaddingPhone,
      FormFactor.pad || FormFactor.window => tokens.pagePaddingWide,
      FormFactor.television => televisionInset,
    };
    final bottom = form == FormFactor.phone
        ? bottomPadding + ShellBottomInset.of(context)
        : bottomPadding + 8;
    Widget body = Padding(
      padding: EdgeInsets.fromLTRB(horizontal, 6, horizontal, bottom),
      child: child,
    );
    if (form != FormFactor.phone && maxWideWidth != null) {
      body = Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWideWidth!),
          child: body,
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          children: [
            if (form != FormFactor.television)
              PageHeader(title: title, actions: actions, onBack: onBack),
            body,
          ],
        ),
      ),
    );
  }
}
