import 'package:flutter/material.dart';

import '../../library_login.dart';
import '../../local_store.dart';
import '../../source_modules.dart';
import '../../webview_bridge.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../settings/captcha_account_view.dart';
import '../widgets/page_header.dart';
import 'browser_auth_view.dart';
import 'module_form_login_view.dart';

/// 登入與驗證中心：集中列出所有申報咗登入/驗證能力嘅已安裝模組，
/// 唔使喺幾十個模組入面逐個搵登入入口。清單完全跟 manifest
/// 申報生成（auth 申報 / authUrl fallback / browserFetch / verifyUrl），
/// 冇逐模組寫死；掣直接行返模組頁同一個登入/驗證流程。
class AuthHubPage extends StatefulWidget {
  const AuthHubPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<AuthHubPage> createState() => _AuthHubPageState();
}

class _AuthHubPageState extends State<AuthHubPage> {
  List<SourceModule>? _modules;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final modules = await AppScope.of(context).repository.modules();
      if (mounted) {
        setState(() {
          _modules = modules;
          _error = null;
        });
      }
    } catch (failure) {
      if (mounted) setState(() => _error = '$failure');
    }
  }

  bool _hasLogin(SourceModule module) =>
      module.installed &&
      module.effectiveAuth != null &&
      module.capabilities.contains('account');

  bool _hasVerify(SourceModule module) =>
      module.installed && (module.browserFetch || module.verifyUrl.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final modules = _modules;
    final logins = modules?.where(_hasLogin).toList() ?? const [];
    final verifies =
        modules?.where((m) => _hasVerify(m) && !_hasLogin(m)).toList() ??
        const [];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const PageHeader(title: '登入與驗證'),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(zh('載入失敗：$_error')),
              )
            else if (modules == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              _section(
                context,
                '模組登入',
                '${logins.length} 個支援登入的模組',
                [
                  for (final module in logins)
                    _LoginCard(
                      module: module,
                      onSaved: () => setState(() {}),
                    ),
                ],
              ),
              if (verifies.isNotEmpty)
                _section(
                  context,
                  '瀏覽器驗證',
                  '${verifies.length} 個需要驗證的模組',
                  [
                    for (final module in verifies)
                      _VerifyCard(module: module),
                  ],
                ),
              if (logins.isEmpty && verifies.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    zh('暫時冇已安裝模組申報登入或驗證功能。'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context,
    String title,
    String subtitle,
    List<Widget> cards,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                zh(title),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                zh(subtitle),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final card in cards) ...[card, const SizedBox(height: 12)],
        ],
      ),
    );
  }
}

String _authTypeLabel(SourceModule module) {
  final auth = module.effectiveAuth;
  if (auth == null) return '';
  if (auth.isCaptcha) return '驗證碼登入';
  if (auth.isForm) return '帳號密碼登入';
  return auth.autoSave ? '瀏覽器驗證登入' : '瀏覽器登入';
}

class _LoginCard extends StatelessWidget {
  const _LoginCard({required this.module, required this.onSaved});
  final SourceModule module;
  final VoidCallback onSaved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final auth = module.effectiveAuth!;
    final repository = AppScope.of(context).repository;
    Widget? button;
    if (auth.isCaptcha) {
      button = captchaAccountAvailable(module.id)
          ? CaptchaAccountButton(source: module.id, label: auth.entryLabel)
          : null;
    } else if (auth.isForm) {
      button = ModuleFormLoginButton(
        source: module.id,
        label: auth.entryLabel,
        onSaved: () {
          LibraryLogin.invalidate(module.id);
          onSaved();
        },
      );
    } else if (auth.isBrowser && WebViewBridge.supported) {
      button = BrowserAuthButton(
        source: module.id,
        label: auth.entryLabel,
        onSaved: () {
          LibraryLogin.invalidate(module.id);
          onSaved();
        },
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.onPrimaryContainer,
              child: Icon(
                auth.isCaptcha
                    ? Icons.qr_code_2_rounded
                    : auth.isForm
                    ? Icons.key_rounded
                    : Icons.login_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh('${module.name} 登入'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  FutureBuilder<bool>(
                    future: LibraryLogin.loggedIn(repository, module.id),
                    builder: (context, snapshot) {
                      final state = snapshot.hasData
                          ? (snapshot.data! ? '已登入' : '未登入')
                          : '登入狀態未知';
                      return Text(
                        zh('${_authTypeLabel(module)} · $state'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (button != null) button,
          ],
        ),
      ),
    );
  }
}

class _VerifyCard extends StatelessWidget {
  const _VerifyCard({required this.module});
  final SourceModule module;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.onPrimaryContainer,
              child: const Icon(Icons.public_rounded),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh('${module.name} 驗證'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    zh('瀏覽器驗證（攞頁前過站方檢查）'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () async {
                final repository = AppScope.of(context).repository;
                try {
                  final ok = await repository.verifySource(module.id);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(zh(ok ? '瀏覽器驗證完成' : '驗證未完成')),
                      ),
                    );
                  }
                } catch (failure) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('$failure')));
                  }
                }
              },
              icon: const Icon(Icons.public_rounded),
              label: Text(zh('去驗證')),
            ),
          ],
        ),
      ),
    );
  }
}
