import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../models.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../settings/settings_rows.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';

/// 泛用模組設定頁（manifest settings 申報）：按申報逐項出
/// text/toggle/select/list 控件，值按站源存入 LocalStore
/// （入備份），每次改動同步入核心供模組經 host.settings()
/// 讀取。list 是字串清單：逐行輸入、逐行刪除，值以 JSON
/// 陣列存（跟其他設定值一樣入 settings 同步）。
class ModuleSettingsButton extends StatelessWidget {
  const ModuleSettingsButton({
    super.key,
    required this.source,
    required this.store,
    this.style,
  });

  final String source;
  final LocalStore store;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    return FocusRing(
      radius: 20,
      child: FilledButton.tonalIcon(
        style: style,
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => ModuleSettingsPage(source: source, store: store),
          ),
        ),
        icon: const Icon(Icons.tune_rounded),
        label: Text(zh('设置')),
      ),
    );
  }
}

class ModuleSettingsPage extends StatefulWidget {
  const ModuleSettingsPage({super.key, required this.source, required this.store});

  final String source;
  final LocalStore store;

  @override
  State<ModuleSettingsPage> createState() => _ModuleSettingsPageState();
}

class _ModuleSettingsPageState extends State<ModuleSettingsPage> {
  LocalStore get _store => widget.store;

  List<ModuleSetting> get _settings =>
      SourceSite.byId(widget.source).settings;

  Object? _value(ModuleSetting setting) =>
      _store.moduleSettingValues(widget.source)[setting.id] ??
      setting.defaultValue;

  /// list 設定嘅現值：新格式係 JSON 陣列；舊格式（升級前用
  /// text 存嘅換行／逗號分隔字串，或 JSON 陣列字串）喺呢度
  /// 拆返做逐行，之後第一次儲存就會寫成陣列。
  List<String> _listValue(ModuleSetting setting) {
    List<String> clean(Iterable<Object?> rows) => [
      for (final row in rows)
        if (row != null && row.toString().trim().isNotEmpty)
          row.toString().trim(),
    ];
    final raw = _value(setting);
    if (raw is List) return clean(raw);
    if (raw is String) {
      final text = raw.trim();
      if (text.isEmpty) return const [];
      if (text.startsWith('[')) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is List) return clean(decoded);
        } catch (_) {}
      }
      return clean(text.split(RegExp(r'[\n\r,;，；]+')));
    }
    return const [];
  }

  Future<void> _save(ModuleSetting setting, Object? value) async {
    await _store.setModuleSetting(widget.source, setting.id, value);
    await AppScope.of(context).repository.syncModuleSettings(
      _store.moduleSettingsMap,
    );
    if (mounted) setState(() {});
  }

  Future<void> _editText(ModuleSetting setting) async {
    final current = _value(setting)?.toString() ?? '';
    final controller = TextEditingController(text: current);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh(setting.label)),
        content: FormTextField(
          controller: controller,
          autofocus: true,
          maxLength: 512,
          decoration: InputDecoration(
            hintText: setting.defaultValue?.toString() ?? '',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(zh('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(zh('保存')),
          ),
        ],
      ),
    );
    if (saved != null) {
      await saveSetting(context, () => _save(setting, saved));
    }
  }

  Widget _tile(ModuleSetting setting) {
    final value = _value(setting);
    if (setting.isToggle) {
      return SwitchTile(
        title: setting.label,
        value: value == true,
        onChanged: (next) => saveSetting(context, () => _save(setting, next)),
      );
    }
    if (setting.isSelect) {
      final selected = value?.toString();
      return ValueTile<String>(
        title: setting.label,
        options: {for (final option in setting.options) option.id: option.name},
        value: setting.options.any((option) => option.id == selected)
            ? selected
            : null,
        onChanged: (next) {
          if (next != null) {
            saveSetting(context, () => _save(setting, next));
          }
        },
      );
    }
    if (setting.isList) {
      return _ListSettingEditor(
        key: ValueKey('module-list-${setting.id}'),
        label: setting.label,
        initialValues: _listValue(setting),
        onSave: (values) =>
            saveSetting(context, () => _save(setting, values)),
      );
    }
    return TileFocus(
      builder: (focusNode) => ListTile(
        focusNode: focusNode,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(zh(setting.label)),
        subtitle: Text(
          value?.toString().isNotEmpty == true
              ? value.toString()
              : zh('未设置'),
        ),
        trailing: const Icon(Icons.edit_rounded),
        onTap: () => _editText(setting),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final site = SourceSite.byId(widget.source);
    return Scaffold(
      appBar: AppBar(title: Text(zh('${site.displayName} 设置'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            SettingsCard(children: [for (final setting in _settings) _tile(setting)]),
          ],
        ),
      ),
    );
  }
}

/// list 設定編輯器：一行一個輸入框，右上角「＋添加」加一行，
/// 每行有刪除掣。輸入停頓 600ms 或按確認就儲存（去空白、
/// 丟空行），加／刪行即時儲存。編輯期間以本地 controllers
/// 為準，父層儲存後 rebuild 唔會覆寫打緊嘅內容同空行。
class _ListSettingEditor extends StatefulWidget {
  const _ListSettingEditor({
    super.key,
    required this.label,
    required this.initialValues,
    required this.onSave,
  });

  final String label;
  final List<String> initialValues;
  final Future<void> Function(List<String> values) onSave;

  @override
  State<_ListSettingEditor> createState() => _ListSettingEditorState();
}

class _ListSettingEditorState extends State<_ListSettingEditor> {
  final List<TextEditingController> _controllers = [];
  final List<FocusNode> _focusNodes = [];
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    final values = widget.initialValues.isEmpty
        ? const ['']
        : widget.initialValues;
    for (final value in values) {
      _controllers.add(TextEditingController(text: value));
      _focusNodes.add(FocusNode());
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    for (final controller in _controllers) {
      controller.dispose();
    }
    for (final focusNode in _focusNodes) {
      focusNode.dispose();
    }
    super.dispose();
  }

  List<String> get _values => [
    for (final controller in _controllers)
      if (controller.text.trim().isNotEmpty) controller.text.trim(),
  ];

  void _commit() {
    _saveTimer?.cancel();
    widget.onSave(_values);
  }

  void _commitSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _commit);
  }

  void _add() {
    setState(() {
      _controllers.add(TextEditingController());
      _focusNodes.add(FocusNode());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusNodes.isNotEmpty) {
        _focusNodes.last.requestFocus();
      }
    });
  }

  void _remove(int index) {
    final controller = _controllers.removeAt(index);
    final focusNode = _focusNodes.removeAt(index);
    focusNode.unfocus();
    controller.dispose();
    focusNode.dispose();
    setState(() {});
    _commit();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  zh(widget.label),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: _add,
                icon: const Icon(Icons.add_rounded),
                label: Text(zh('添加')),
              ),
            ],
          ),
          for (var i = 0; i < _controllers.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: FormTextField(
                      controller: _controllers[i],
                      focusNode: _focusNodes[i],
                      maxLength: 2048,
                      decoration: InputDecoration(hintText: zh('请输入')),
                      onChanged: (_) => _commitSoon(),
                      onSubmitted: (_) => _commit(),
                    ),
                  ),
                  IconButton(
                    tooltip: zh('删除'),
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _remove(i),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
