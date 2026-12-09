import 'dart:io';

import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';
import '../widgets/group_card.dart';
import 'settings_rows.dart';
import 'storage_view.dart';

class DataCard extends StatefulWidget {
  const DataCard({super.key, required this.store, required this.onCleared});
  final LocalStore store;
  final VoidCallback onCleared;

  @override
  State<DataCard> createState() => _DataCardState();
}

class _DataCardState extends State<DataCard> {
  int? _cacheBytes;
  bool _clearing = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _measure();
  }

  Future<void> _measure() async {
    final bytes = await AppScope.of(
      context,
    ).repository.cacheBytes().catchError((Object _) => -1);
    if (mounted) setState(() => _cacheBytes = bytes);
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    final messenger = ScaffoldMessenger.of(context);
    await saveSetting(context, () async {
      await AppScope.of(context).repository.clearCache();
      messenger.showSnackBar(SnackBar(content: Text(zh('缓存已清理'))));
    });
    if (!mounted) return;
    setState(() => _clearing = false);
    widget.onCleared();
    await _measure();
  }

  Future<void> _deleteAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh('删除全部数据？')),
        content: Text(
          zh('将删除追剧、观看记录、设置、同步配对、已安装模块、缓存和已下载的视频，无法恢复。已导出到相册的视频保留。完成后应用会退出。'),
        ),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(zh('删除')),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final store = widget.store;
    if (!mounted) return;
    final repository = AppScope.of(context).repository;
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            spacing: 20,
            children: [
              CircularProgressIndicator(),
              Expanded(child: Text(zh('正在删除，请保持应用运行…'))),
            ],
          ),
        ),
      ),
    );
    List<String> leftover;
    try {
      leftover = await store.eraseAll(repository.deleteAllData);
    } catch (failure) {
      navigator.pop();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(zh('$failure'))));
      }
      return;
    }
    navigator.pop();
    if (leftover.isEmpty && !Platform.isIOS) exit(0);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(zh('数据已删除')),
          content: SelectableText(
            [
              if (leftover.isNotEmpty)
                zh('以下文件没能删除，请退出后手动删除：\n${leftover.join('\n')}'),
              if (Platform.isIOS) zh('请从后台划掉应用后重新打开。'),
            ].join('\n\n'),
          ),
          actions: [
            if (!Platform.isIOS)
              FilledButton(
                autofocus: true,
                onPressed: () => exit(0),
                child: Text(zh('退出应用')),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _cacheBytes;
    return SettingsCard(
      children: [
        SettingsTile(
          title: '清理缓存',
          subtitle: [
            if (bytes != null) '已用 ${storageSize(bytes)}',
            '海报、目录和榜单会重新加载',
          ].join(' · '),
          enabled: !_clearing,
          onTap: _clearCache,
        ),
        const Divider(indent: 16, endIndent: 16),
        SettingsTile(
          title: '缓存上限自动清理',
          subtitle:
              '${autoCleanCacheLimits[widget.store.autoCleanCacheLimitMb] ?? '512 MB'} · 启动时超过上限自动清理',
          onTap: () async {
            final selection = await showOptionDialog<int>(
              context,
              title: '缓存上限自动清理',
              options: autoCleanCacheLimits,
              selected: widget.store.autoCleanCacheLimitMb,
            );
            if (selection != null && context.mounted) {
              await saveSetting(
                context,
                () => widget.store.setAutoCleanCacheLimitMb(selection),
              );
            }
          },
        ),
        SettingsTile(
          title: '删除全部数据',
          subtitle: '删除记录、设置、模块、缓存和已下载的视频，完成后退出应用',
          onTap: _deleteAll,
        ),
      ],
    );
  }
}
