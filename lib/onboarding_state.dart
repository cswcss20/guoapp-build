/// 新手教學狀態（+217）：首開教學版本常數、錨定引導種類同
/// 「出唔出」嘅純判斷邏輯。狀態存 LocalStore 全域設定，
/// key 已加入 syncExcludedGlobalKeys（本機唔同步）。
///
/// 規則：
/// - 首開教學未睇過（版本低過 [onboardingVersion]）而且未登入
///   先出；已登入嘅老用戶直接當睇過（連引導一齊標記，唔騷擾）。
/// - 電視模式唔出教學同引導，亦唔標記（轉返手機模式先出）。
/// - 每個錨定引導只出一次；說明頁「重看新手教學」會重置
///   引導標記，方便測試。
const onboardingVersion = 1;

enum CoachTip { store, player, sponsorGate }

extension CoachTipKey on CoachTip {
  String get settingsKey => switch (this) {
    CoachTip.store => 'coachStoreSeen',
    CoachTip.player => 'coachPlayerSeen',
    CoachTip.sponsorGate => 'coachSponsorGateSeen',
  };
}

/// 首開教學係咪應該出：未睇過現行版本、未登入、非電視。
bool shouldShowOnboarding({
  required int seenVersion,
  required bool loggedIn,
  required bool television,
}) => seenVersion < onboardingVersion && !loggedIn && !television;

/// 已登入但未睇過教學：老用戶升級，直接標記全部睇過。
bool shouldMarkOnboardingSeenForExistingUser({
  required int seenVersion,
  required bool loggedIn,
}) => seenVersion < onboardingVersion && loggedIn;

/// 錨定引導係咪應該出：未出過、非電視。
bool shouldShowCoach({required bool seen, required bool television}) =>
    !seen && !television;
