import 'zh_script.dart';

/// Go 核心 errModuleKeyMissing 的原文（native/core/module_crypto.go:22）。
/// 模組錯誤只係字串由核心傳過嚟，Dart 側用字串對照認。
const moduleKeyMissingError = '此模組需要登入帳號後才可使用';

/// 按登入／贊助狀態改寫模組錯誤文案：
/// - 未登入：經 zh() 轉換顯示（Go 原文係繁體，簡體模式要轉做簡體）。
/// - 已登入但未贊助（例如試用過期）：改做贊助提示。
/// - 其他錯誤：原樣返回。
String displayModuleError(
  String error, {
  required bool loggedIn,
  required bool adultUnlocked,
}) {
  if (error == moduleKeyMissingError && !loggedIn) {
    return zh('此模組需要登入帳號後才可使用');
  }
  if (error == moduleKeyMissingError && loggedIn && !adultUnlocked) {
    return zh('需要赞助才可以使用');
  }
  return error;
}
