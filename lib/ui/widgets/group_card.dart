import 'package:flutter/material.dart';

import '../../zh_script.dart';
import 'focus_ring.dart';
import '../theme/ui_tokens.dart';
import 'glass.dart';

class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      borderRadius: BorderRadius.circular(AppUiTokens.of(context).radiusCard),
      child: Column(children: children),
    );
  }
}

class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.value,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TileFocus(
      builder: (focusNode) => ListTile(
        focusNode: focusNode,
        minTileHeight: subtitle == null ? 52 : 64,
        contentPadding: const EdgeInsets.fromLTRB(14, 2, 12, 2),
        horizontalTitleGap: 12,
        leading: icon == null
            ? null
            : Container(
                width: 34,
                height: 34,
                decoration: glassCellDecoration(
                  context,
                  selected: true,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(icon, size: 18, color: colors.onPrimaryContainer),
              ),
        title: Text(
          zh(title),
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                zh(subtitle!),
                style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
              ),
        trailing:
            trailing ??
            (value == null && onTap == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      if (value case final value?)
                        Text(
                          zh(value),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                        ),
                      if (onTap != null)
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                    ],
                  )),
        onTap: onTap,
        enabled: enabled,
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.action,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(16, 10, 8, 2),
  });
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: SizedBox(
      height: 34,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                zh(title),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (action != null)
            FocusRing(
              radius: 999,
              child: TextButton(onPressed: onAction, child: Text(zh(action!))),
            ),
        ],
      ),
    ),
  );
}
