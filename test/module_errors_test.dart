import 'package:duanju_app/module_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('key-missing error keeps the login wording when logged out', () {
    expect(
      displayModuleError(
        moduleKeyMissingError,
        loggedIn: false,
        adultUnlocked: false,
      ),
      moduleKeyMissingError,
    );
  });

  test('key-missing error asks for sponsorship when logged in but not unlocked', () {
    expect(
      displayModuleError(
        moduleKeyMissingError,
        loggedIn: true,
        adultUnlocked: false,
      ),
      '需要贊助才可以使用',
    );
  });

  test('key-missing error is unchanged for sponsored accounts', () {
    expect(
      displayModuleError(
        moduleKeyMissingError,
        loggedIn: true,
        adultUnlocked: true,
      ),
      moduleKeyMissingError,
    );
  });

  test('other errors pass through unchanged', () {
    expect(
      displayModuleError(
        '模組解密失敗（可能屬於其他帳號或密鑰已更新），請重新下載',
        loggedIn: true,
        adultUnlocked: false,
      ),
      '模組解密失敗（可能屬於其他帳號或密鑰已更新），請重新下載',
    );
  });
}
