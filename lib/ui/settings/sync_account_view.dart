import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../local_store.dart';
import '../../sync_engine.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../redeem_dialog.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/group_card.dart';
import 'settings_rows.dart';

/// 帳號同步頁（取代舊「用户」頁）：建立/加入同步帳號、
/// 產生配對碼、同步狀態、解除配對、伺服器地址。
class SyncAccountView extends StatelessWidget {
  const SyncAccountView({super.key, required this.store});
  final LocalStore store;

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.of(context).syncEngine;
    if (engine == null) {
      return SettingsTile(
        title: '账号同步',
        subtitle: '同步引擎未就绪，请重启应用',
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([store, engine]),
      builder: (context, _) => engine.paired
          ? _Paired(engine: engine, store: store)
          : _Unpaired(engine: engine),
    );
  }
}

String _formatTime(int ms) {
  if (ms <= 0) return '从未';
  final time = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

class _Unpaired extends StatelessWidget {
  const _Unpaired({required this.engine});
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) => GroupCard(
    children: [
      SettingsTile(
        title: '创建同步账号',
        subtitle: '生成新账号并显示配对码，其他设备输入配对码即可加入',
        trailing: const Icon(Icons.person_add_alt_1_rounded),
        onTap: () => _create(context),
      ),
      SettingsTile(
        title: '输入配对码加入',
        subtitle: '已有其他设备创建账号时使用',
        trailing: const Icon(Icons.link_rounded),
        onTap: () => _join(context),
      ),
      SettingsTile(
        title: '登入同步帳號',
        subtitle: '用帳號密碼登入，自動載入同步記錄',
        trailing: const Icon(Icons.login_rounded),
        onTap: () => _login(context),
      ),
      SettingsTile(
        title: '用設定碼建立登入',
        subtitle: '已有同步帳號但未設定登入帳號密碼時使用',
        trailing: const Icon(Icons.key_rounded),
        onTap: () => _setup(context),
      ),
      _ServerUrlTile(engine: engine),
    ],
  );

  Future<void> _create(BuildContext context) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => _BusyDialog(
        title: '创建同步账号',
        action: engine.createAccount,
      ),
    );
    if (code != null && context.mounted) {
      await _showPairingCode(context, code);
    }
  }

  Future<void> _join(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CodeDialog(
        title: '输入配对码',
        helper: '在已配对设备上打开「账号同步」获取配对码（15 分钟内有效）',
        onSubmit: engine.pairWithCode,
      ),
    );
  }

  Future<void> _login(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CredentialsDialog(
        mode: _CredMode.login,
        onSubmit: (_, username, password) => engine.login(username, password),
      ),
    );
  }

  Future<void> _setup(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CredentialsDialog(
        mode: _CredMode.setup,
        onSubmit: engine.setupCredentials,
      ),
    );
  }
}

class _Paired extends StatelessWidget {
  const _Paired({required this.engine, required this.store});
  final SyncEngine engine;
  final LocalStore store;

  @override
  Widget build(BuildContext context) {
    final state = engine.state;
    final counts = store.syncCounts();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        GroupCard(
          children: [
            SettingsTile(
              title: engine.busy ? '正在同步…' : '立即同步',
              subtitle: '上次同步：${_formatTime(state.lastSyncAt)}',
              trailing: engine.busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
              onTap: engine.busy
                  ? null
                  : () => engine.syncNow(manual: true),
            ),
            SettingsTile(
              title: '同步内容',
              subtitle:
                  '追剧 ${counts['tracking']} · 收藏 ${counts['favorites']} · '
                  '历史 ${counts['history']} · 设置 ${counts['settings']} · '
                  '模块 ${counts['modules']}',
            ),
            if (engine.authFailed)
              SettingsTile(
                title: '配对已失效',
                subtitle: '服务器不接受当前配对，请解除配对后重新加入',
                trailing: Icon(
                  Icons.error_outline_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
              )
            else if (state.lastError.isNotEmpty)
              SettingsTile(
                title: '上次同步失败',
                subtitle: state.lastError,
                trailing: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            SwitchTile(
              title: '自动同步',
              subtitle: '启动、回到前台和本地修改后自动同步',
              value: state.autoSync,
              onChanged: (value) => engine.setAutoSync(value),
            ),
          ],
        ),
        GroupCard(
          children: [
            SettingsTile(
              title: '生成配对码',
              subtitle: '在另一台设备输入此配对码加入同一账号（15 分钟内有效）',
              trailing: const Icon(Icons.qr_code_2_rounded),
              onTap: () => _freshCode(context),
            ),
            SettingsTile(
              title: '設定登入密碼',
              subtitle: '設定後可用帳號密碼喺其他裝置登入載入記錄',
              trailing: const Icon(Icons.password_rounded),
              onTap: () => _setCredentials(context),
            ),
            SettingsTile(
              title: '生成設定碼',
              subtitle: '俾未配對裝置為呢個帳號建立登入用（15 分鐘内有效）',
              trailing: const Icon(Icons.key_rounded),
              onTap: () => _freshSetupCode(context),
            ),
          ],
        ),
        GroupCard(
          children: [
            SettingsTile(
              title: '限制級站源',
              subtitle: state.adultUnlocked
                  ? '已解鎖，線上倉庫的限制級站源可以下載'
                  : '未解鎖，輸入贊助碼後先下載得限制級站源',
              trailing: Icon(
                state.adultUnlocked
                    ? Icons.lock_open_rounded
                    : Icons.lock_rounded,
              ),
            ),
            if (!state.adultUnlocked)
              SettingsTile(
                title: '輸入贊助碼',
                subtitle: '兌換後呢個帳號喺所有裝置都解鎖限制級站源',
                trailing: const Icon(Icons.card_giftcard_rounded),
                onTap: () => _redeem(context),
              ),
          ],
        ),
        GroupCard(
          children: [
            _ServerUrlTile(engine: engine),
            SettingsTile(
              title: '解除配对',
              subtitle: '只解除与服务器的关联，本机数据保留',
              trailing: const Icon(Icons.link_off_rounded),
              onTap: () => _unlink(context),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _freshCode(BuildContext context) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) =>
          _BusyDialog(title: '生成配对码', action: engine.freshPairingCode),
    );
    if (code != null && context.mounted) {
      await _showPairingCode(context, code);
    }
  }

  Future<void> _setCredentials(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CredentialsDialog(
        mode: _CredMode.setCredentials,
        onSubmit: (_, username, password) =>
            engine.setCredentials(username, password),
      ),
    );
  }

  Future<void> _freshSetupCode(BuildContext context) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) =>
          _BusyDialog(title: '生成設定碼', action: engine.freshSetupCode),
    );
    if (code != null && context.mounted) {
      await _showSetupCode(context, code);
    }
  }

  Future<void> _redeem(BuildContext context) async {
    final unlocked = await showRedeemDialog(context, store);
    if (unlocked && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(zh('已解鎖限制級站源'))));
    }
  }

  Future<void> _unlink(BuildContext context) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(zh('解除配对？')),
        content: Text(zh('解除后本机数据保留，但不再与其他设备同步。')),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(zh('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(zh('解除配对')),
            ),
          ),
        ],
      ),
    );
    if (accepted == true) await engine.unlink();
  }
}

class _ServerUrlTile extends StatelessWidget {
  const _ServerUrlTile({required this.engine});
  final SyncEngine engine;

  /// The raw server URL stays hidden until the user opens the
  /// edit dialog — the tile only shows connection status.
  String get _status {
    if (!engine.paired) return '未连接';
    if (engine.authFailed) return '配对已失效';
    if (engine.state.lastError.isNotEmpty) return '连接失败';
    return '已连接';
  }

  @override
  Widget build(BuildContext context) => SettingsTile(
    title: '同步服务器',
    subtitle: _status,
    trailing: const Icon(Icons.dns_outlined),
    onTap: () => showDialog<void>(
      context: context,
      builder: (_) => _CodeDialog(
        title: '同步服务器地址',
        helper: '默认：http://152.69.197.88:8788',
        initial: engine.state.serverUrl,
        maxLength: 200,
        onSubmit: engine.setServerUrl,
      ),
    ),
  );
}

Future<void> _showPairingCode(BuildContext context, String code) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh('配对码')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            SelectableText(
              code,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                letterSpacing: 4,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(zh('在另一台设备打开「设置 → 账号同步 → 输入配对码加入」，15 分钟内有效，只能用一次。')),
          ],
        ),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              child: Text(zh('复制')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: Text(zh('完成')),
            ),
          ),
        ],
      ),
    );

/// 執行非同步動作並回傳字串結果的 busy/error 對話框。
class _BusyDialog extends StatefulWidget {
  const _BusyDialog({required this.title, required this.action});
  final String title;
  final Future<String> Function() action;

  @override
  State<_BusyDialog> createState() => _BusyDialogState();
}

class _BusyDialogState extends State<_BusyDialog> {
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final result = await widget.action();
      if (mounted) Navigator.pop(context, result);
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = failure is StateError ? failure.message : '$failure',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(zh(widget.title)),
    content: SizedBox(
      width: 352,
      child: _error == null
          ? const Row(
              spacing: 12,
              children: [
                SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                Text('正在连接服务器…'),
              ],
            )
          : Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ),
    actions: [
      if (_error != null)
        FocusRing(
          radius: 20,
          child: FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(zh('关闭')),
          ),
        ),
    ],
  );
}

/// 文字輸入對話框（配對碼/伺服器地址共用）。
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({
    required this.title,
    required this.helper,
    required this.onSubmit,
    this.initial = '',
    this.maxLength = 8,
  });
  final String title;
  final String helper;
  final Future<void> Function(String value) onSubmit;
  final String initial;
  final int maxLength;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_controller.text);
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failure is StateError ? failure.message : '$failure';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(zh(widget.title)),
    content: SizedBox(
      width: 352,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          FormTextField(
            controller: _controller,
            autofocus: true,
            enabled: !_busy,
            maxLength: widget.maxLength,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              helperText: zh(widget.helper),
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
    ),
    actions: [
      FocusRing(
        radius: 20,
        child: TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(zh('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(zh('确定')),
        ),
      ),
    ],
  );
}

Future<void> _showSetupCode(BuildContext context, String code) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh('設定碼')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            SelectableText(
              code,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                letterSpacing: 4,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(zh('在另一台设备打开「设置 → 账号同步 → 用設定碼建立登入」，15 分钟内有效，只能用一次。')),
          ],
        ),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              child: Text(zh('复制')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: Text(zh('完成')),
            ),
          ),
        ],
      ),
    );

enum _CredMode { login, setCredentials, setup }

/// 帳號密碼對話框（登入／設定登入密碼／設定碼建立登入共用）。
/// onSubmit 參數：(設定碼, 帳號, 密碼)；非 setup 模式設定碼傳空字串。
class _CredentialsDialog extends StatefulWidget {
  const _CredentialsDialog({required this.mode, required this.onSubmit});
  final _CredMode mode;
  final Future<void> Function(String setupCode, String username, String password)
  onSubmit;

  @override
  State<_CredentialsDialog> createState() => _CredentialsDialogState();
}

class _CredentialsDialogState extends State<_CredentialsDialog> {
  final _codeController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  var _busy = false;
  String? _error;

  String get _title => switch (widget.mode) {
    _CredMode.login => '登入同步帳號',
    _CredMode.setCredentials => '設定登入密碼',
    _CredMode.setup => '用設定碼建立登入',
  };

  @override
  void dispose() {
    _codeController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        _codeController.text,
        _usernameController.text,
        _passwordController.text,
      );
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failure is StateError ? failure.message : '$failure';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(zh(_title)),
    content: SizedBox(
      width: 352,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          if (widget.mode == _CredMode.setup)
            FormTextField(
              controller: _codeController,
              autofocus: true,
              enabled: !_busy,
              maxLength: 8,
              decoration: InputDecoration(
                labelText: zh('設定碼'),
                helperText: zh('在已配对设备上生成，或由服务器管理员提供（15 分钟内有效）'),
                border: const OutlineInputBorder(),
              ),
            ),
          FormTextField(
            controller: _usernameController,
            autofocus: widget.mode != _CredMode.setup,
            enabled: !_busy,
            maxLength: 32,
            decoration: InputDecoration(
              labelText: zh('帳號'),
              helperText: widget.mode == _CredMode.login
                  ? null
                  : zh('3-32 个字符：英文小写、数字、_ . -'),
              border: const OutlineInputBorder(),
            ),
          ),
          FormTextField(
            controller: _passwordController,
            enabled: !_busy,
            obscure: true,
            maxLength: 128,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: zh('密碼'),
              helperText: widget.mode == _CredMode.login
                  ? null
                  : zh('至少 8 个字符'),
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
    ),
    actions: [
      FocusRing(
        radius: 20,
        child: TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(zh('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(zh('确定')),
        ),
      ),
    ],
  );
}
