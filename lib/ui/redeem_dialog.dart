import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../local_store.dart';
import '../store_gate.dart';
import '../zh_script.dart';
import 'app_scope.dart';
import 'settings/settings_page.dart';
import 'widgets/focus_ring.dart';
import 'widgets/form_text_field.dart';

/// 贊助用 Telegram bot：付款後即時發贊助碼，亦可自助重設密碼。
const sponsorBotUrl = 'https://t.me/hopeappvip_bot';
const sponsorBotHandle = '@hopeappvip_bot';

/// 用外部瀏覽器/Telegram 開贊助 bot；開唔到就複製連結。
Future<void> openSponsorBot(BuildContext context) async {
  final opened = await launchUrl(
    Uri.parse(sponsorBotUrl),
    mode: LaunchMode.externalApplication,
  ).catchError((_) => false);
  if (opened) return;
  await Clipboard.setData(const ClipboardData(text: sponsorBotUrl));
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(zh('无法打开 Telegram，链接已复制'))));
  }
}

/// 輸入贊助碼解鎖限制級模組。成功回 true（呼叫方刷新索引/頁面），
/// 取消或失敗回 false。商店鎖定卡同帳號同步頁共用。
Future<bool> showRedeemDialog(BuildContext context, LocalStore store) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => _RedeemDialog(store: store),
  );
  return accepted == true;
}

/// 未登入撳下載時的提示：講明要先登入同步帳號，俾掣直去帳號頁。
Future<void> showLoginPromptDialog(
  BuildContext context,
  LocalStore store,
) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(zh('登入後先可下載')),
      content: Text(
        zh('線上倉庫的站源要登入同步帳號先下載得。去「設定 → 帳號同步」登入或建立帳號，返嚟再撳下載。'),
      ),
      actions: [
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(zh('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(zh('去登入')),
          ),
        ),
      ],
    ),
  );
  if (go == true && context.mounted) openSyncAccount(context, store);
}

class _RedeemDialog extends StatefulWidget {
  const _RedeemDialog({required this.store});
  final LocalStore store;

  @override
  State<_RedeemDialog> createState() => _RedeemDialogState();
}

class _RedeemDialogState extends State<_RedeemDialog> {
  final _controller = TextEditingController();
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
      final gate = StoreGate(
        widget.store,
        AppScope.of(context).repository,
      );
      await gate.redeem(_controller.text);
      if (mounted) Navigator.pop(context, true);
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
    title: Text(zh('輸入贊助碼')),
    content: SizedBox(
      width: 352,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(zh('限制級站源要贊助碼解鎖。兌換成功後，呢個同步帳號喺所有裝置都下載得。')),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => openSponsorBot(context),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: Text(zh('Telegram 贊助：$sponsorBotHandle')),
            ),
          ),
          FormTextField(
            controller: _controller,
            autofocus: true,
            enabled: !_busy,
            maxLength: 64,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: zh('贊助碼'),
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
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: Text(zh('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(zh('兌換')),
        ),
      ),
    ],
  );
}
