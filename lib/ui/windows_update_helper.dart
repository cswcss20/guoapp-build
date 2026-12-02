import 'dart:math';

/// Pure helpers for the Windows native update helper
/// (`--hopeapp-update-helper` mode in windows/runner/update_helper.cpp).
///
/// Kept free of dart:io so the argument construction and ready-file
/// validation can be unit-tested on any platform.

/// Builds the argument list used to re-launch the app exe as the update
/// helper. Order is fixed and must stay in sync with the parser in
/// update_helper.cpp.
List<String> windowsUpdateHelperArgs({
  required String setupPath,
  required int appPid,
  required String currentExe,
  required String logPath,
  required String readyPath,
  required String nonce,
}) {
  return [
    '--hopeapp-update-helper',
    '--setup',
    setupPath,
    '--app-pid',
    '$appPid',
    '--current-exe',
    currentExe,
    '--log',
    logPath,
    '--ready',
    readyPath,
    '--nonce',
    nonce,
  ];
}

/// File name of the ready file the helper writes once it is running.
/// The nonce makes each update attempt use a fresh file.
String windowsUpdateReadyFileName(String nonce) =>
    'hopeapp-update-$nonce.ready';

/// Whether [content] (the ready file's contents, or null when the file is
/// missing/unreadable) proves the helper for this attempt is running.
/// The helper writes "<nonce>\n<helperPid>\n".
bool isWindowsUpdateReady(String? content, String nonce) {
  if (content == null || nonce.isEmpty) return false;
  return content.contains(nonce);
}

/// A fresh random nonce for one update attempt (32 hex characters).
String newWindowsUpdateNonce() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
