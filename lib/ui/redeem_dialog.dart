import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../local_store.dart';
import '../store_gate.dart';
import '../zh_script.dart';
import 'app_scope.dart';
import 'onboarding/sponsor_gate_intro.dart';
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
/// 取消或失敗回 false。商店鎖定卡同帳號同步頁共用。[intro] 可
/// 覆蓋說明文字（例如影視庫播放閘門用自己嘅講法）。
Future<bool> showRedeemDialog(
  BuildContext context,
  LocalStore store, {
  String? intro,

  /// 經贊助閘門觸發（下載／播放／切源被擋）：第一次先出
  /// 新手說明彈窗（+217），用戶揀「去贊助」先繼續兌換。
  /// 主動開兌換（帳號頁）唔傳，行為不變。
  bool gateIntro = false,
}) async {
  if (gateIntro &&
      !await showSponsorGateIntroIfNeeded(context, store)) {
    return false;
  }
  if (!context.mounted) return false;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => _RedeemDialog(store: store, intro: intro),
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
      title: Text(zh('登入後才可下載')),
      content: Text(
        zh('線上倉庫的站源需登入同步帳號後才可下載。請到「設定 → 帳號同步」登入或建立帳號，再回來按「下載」。'),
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
  const _RedeemDialog({required this.store, this.intro});
  final LocalStore store;
  final String? intro;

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
          Text(
            zh(
              widget.intro ??
                  '限制級站源需以贊助碼解鎖。兌換成功後，此同步帳號在所有裝置上都可下載。',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => openSponsorBot(context),
              icon: const Icon(Icons.telegram, size: 18),
              label: Text(zh('Telegram 贊助/找回密碼')),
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
