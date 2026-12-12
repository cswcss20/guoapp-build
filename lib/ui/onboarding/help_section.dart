import 'dart:async';

import 'package:flutter/material.dart';

import '../../local_store.dart';
import '../../zh_script.dart';
import '../shell/app_shell.dart' show openPage;
import '../settings/settings_rows.dart';
import 'onboarding_page.dart';

/// 設定「使用說明」（+217）：常見問題可展開，底部有
/// 「重看新手教學」重置引導狀態並重播首開教學。
class HelpSection extends StatelessWidget {
  const HelpSection({super.key, required this.store});
  final LocalStore store;

  static const _faqs = [
    (
      '點註冊帳號？',
      '喺「設定 → 帳號同步」建立帳號。帳號名 3–32 字元，只可用英文字母、數字、_ . -，首字須英文字母或數字，唔支援中文；密碼至少 8 位，要有大寫、小寫同數字。',
    ),
    (
      '試用期點計？',
      '註冊起計 3 日，全部模組任試；同一裝置唔可以重複申請試用。2026 年 12 月 31 日 00:00（香港時間）起新註冊無試用期，已開始嘅試用照行完 3 日。',
    ),
    (
      '點贊助同兌換？',
      '經 Telegram bot @hopeappvip_bot 贊助（¥38，付款連結支援支付寶同信用卡），攞到贊助碼後喺 App「設定 → 帳號同步」兌換，永久解鎖。贊助碼未用唔會過期。',
    ),
    (
      '已贊助點解仲見試用倒數？',
      '贊助狀態同試用期分開顯示。已贊助係永久解鎖，試用期完咗唔影響，倒數只係試用期本身嘅剩餘日數。',
    ),
    (
      '商店搵唔到模組？',
      '下拉刷新商店，或者重開 App 再睇。綠色模式會隱藏成人模組；下載模組要先登入帳號。',
    ),
    (
      '綠色模式係咩？',
      '開啟後隱藏成人模組同成人直播源，適合唔想見到成人內容嘅時候用。',
    ),
    (
      'iOS 點更新？',
      'App 內檢查更新，下載 IPA 後用簽名工具（Sideloadly）安裝。',
    ),
    (
      '播放設定喺邊？',
      '豎屏撳頂欄齒輪掣（或者長按畫面中央），橫屏有可見掣。清晰度要片源有多個畫質先有得揀，彈幕要模組有彈幕來源先有。',
    ),
  ];

  Future<void> _replay(BuildContext context) async {
    await store.resetCoachTips();
    if (!context.mounted) return;
    openPage<void>(context, (_) => OnboardingPage(store: store));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SettingsCard(
          children: [
            for (final (question, answer) in _faqs)
              ExpansionTile(
                title: Text(zh(question)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh(answer),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.6,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
          ],
        ),
        SettingsCard(
          children: [
            ListTile(
              leading: const Icon(Icons.school_outlined),
              title: Text(zh('重看新手教學')),
              subtitle: Text(zh('重播首開教學，並重置各處引導提示')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => unawaited(_replay(context)),
            ),
          ],
        ),
      ],
    );
  }
}
