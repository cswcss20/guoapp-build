import 'package:duanju_app/trial_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 7, 12);

  group('fromEntitlements', () {
    test('ISO trial_until 計剩餘日數（向上取整）', () {
      final threeDays = TrialStatus.fromEntitlements({
        'adult': true,
        'trial_until': '2026-12-10T12:00:00.000Z',
      }, now: now);
      expect(threeDays.hasTrial, isTrue);
      expect(threeDays.expired, isFalse);
      expect(threeDays.daysLeft, 3);
      expect(threeDays.active, isTrue);
      expect(threeDays.untilIsExact, isTrue);

      // 36 小時後到期計 2 日，最後不足一日計 1 日。
      final twoDays = TrialStatus.fromEntitlements({
        'trial_until': '2026-12-09T00:00:00.000Z',
      }, now: now);
      expect(twoDays.daysLeft, 2);
      final oneDay = TrialStatus.fromEntitlements({
        'trial_until': '2026-12-07T13:00:00.000Z',
      }, now: now);
      expect(oneDay.daysLeft, 1);
    });

    test('epoch 毫秒同 epoch 秒都識', () {
      final untilMs = DateTime.utc(2026, 12, 10, 12).millisecondsSinceEpoch;
      final byMs = TrialStatus.fromEntitlements(
        {'trial_until': untilMs},
        now: now,
      );
      expect(byMs.daysLeft, 3);
      final bySeconds = TrialStatus.fromEntitlements(
        {'trialUntil': untilMs ~/ 1000},
        now: now,
      );
      expect(bySeconds.daysLeft, 3);
    });

    test('trial_days_left 直接用（優先於到期時間）', () {
      final status = TrialStatus.fromEntitlements(
        {'trial_days_left': 2},
        now: now,
      );
      expect(status.hasTrial, isTrue);
      expect(status.daysLeft, 2);
      expect(status.active, isTrue);
      expect(status.untilIsExact, isFalse);
      // 只有日數時推算嘅到期時間 = 而家 + 2 日。
      expect(
        status.trialUntil,
        now.add(const Duration(days: 2)),
      );

      final zero = TrialStatus.fromEntitlements(
        {'trial_days_left': 0},
        now: now,
      );
      expect(zero.expired, isTrue);
      expect(zero.active, isFalse);
    });

    test('已過期嘅 trial_until 計到期', () {
      final status = TrialStatus.fromEntitlements({
        'trial_until': '2026-12-06T12:00:00.000Z',
      }, now: now);
      expect(status.hasTrial, isTrue);
      expect(status.expired, isTrue);
      expect(status.daysLeft, 0);
      expect(status.active, isFalse);
    });

    test('trial_expired 旗標計到期', () {
      final status = TrialStatus.fromEntitlements(
        {'trial_expired': true},
        now: now,
      );
      expect(status.hasTrial, isTrue);
      expect(status.expired, isTrue);
      expect(status.active, isFalse);
    });

    test('巢狀 trial map 識讀', () {
      final status = TrialStatus.fromEntitlements({
        'trial': {'until': '2026-12-09T12:00:00.000Z'},
      }, now: now);
      expect(status.hasTrial, isTrue);
      expect(status.daysLeft, 2);
    });

    test('冇 trial 欄位 = 冇試用，唔顯示', () {
      final status = TrialStatus.fromEntitlements(
        {'adult': true},
        now: now,
      );
      expect(status.hasTrial, isFalse);
      expect(status.expired, isFalse);
      expect(status.active, isFalse);
      expect(status.daysLeft, isNull);
      expect(status.trialUntilMs, 0);
    });
  });

  group('fromStored', () {
    test('快取還原：未到期計日數，到期計 expired', () {
      final untilMs = DateTime.utc(2026, 12, 10, 12).millisecondsSinceEpoch;
      final active = TrialStatus.fromStored(untilMs, now: now);
      expect(active.hasTrial, isTrue);
      expect(active.daysLeft, 3);
      expect(active.active, isTrue);

      final pastMs = DateTime.utc(2026, 12, 6, 12).millisecondsSinceEpoch;
      final expired = TrialStatus.fromStored(pastMs, now: now);
      expect(expired.expired, isTrue);
      expect(expired.daysLeft, 0);
      expect(expired.active, isFalse);
    });

    test('0 = 冇試用資訊', () {
      final status = TrialStatus.fromStored(0, now: now);
      expect(status.hasTrial, isFalse);
      expect(status.trialUntilMs, 0);
    });
  });
}
