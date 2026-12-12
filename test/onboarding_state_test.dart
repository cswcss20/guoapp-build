import 'package:duanju_app/onboarding_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldShowOnboarding', () {
    test('新安裝未登入出教學', () {
      expect(
        shouldShowOnboarding(seenVersion: 0, loggedIn: false, television: false),
        isTrue,
      );
    });
    test('已登入老用戶唔出', () {
      expect(
        shouldShowOnboarding(seenVersion: 0, loggedIn: true, television: false),
        isFalse,
      );
    });
    test('睇過現行版本唔再出', () {
      expect(
        shouldShowOnboarding(
          seenVersion: onboardingVersion,
          loggedIn: false,
          television: false,
        ),
        isFalse,
      );
    });
    test('電視模式唔出', () {
      expect(
        shouldShowOnboarding(seenVersion: 0, loggedIn: false, television: true),
        isFalse,
      );
    });
    test('教學版本更新後再出', () {
      expect(
        shouldShowOnboarding(
          seenVersion: onboardingVersion - 1,
          loggedIn: false,
          television: false,
        ),
        isTrue,
      );
    });
  });

  group('shouldMarkOnboardingSeenForExistingUser', () {
    test('已登入未睇過要標記', () {
      expect(
        shouldMarkOnboardingSeenForExistingUser(seenVersion: 0, loggedIn: true),
        isTrue,
      );
    });
    test('未登入唔標記', () {
      expect(
        shouldMarkOnboardingSeenForExistingUser(
          seenVersion: 0,
          loggedIn: false,
        ),
        isFalse,
      );
    });
    test('已標記唔重複', () {
      expect(
        shouldMarkOnboardingSeenForExistingUser(
          seenVersion: onboardingVersion,
          loggedIn: true,
        ),
        isFalse,
      );
    });
  });

  group('shouldShowCoach', () {
    test('未出過非電視先出', () {
      expect(shouldShowCoach(seen: false, television: false), isTrue);
      expect(shouldShowCoach(seen: true, television: false), isFalse);
      expect(shouldShowCoach(seen: false, television: true), isFalse);
    });
  });

  test('引導 key 互不重複', () {
    final keys = CoachTip.values.map((tip) => tip.settingsKey).toSet();
    expect(keys.length, CoachTip.values.length);
  });
}
