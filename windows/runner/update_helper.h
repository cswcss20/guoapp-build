#ifndef RUNNER_UPDATE_HELPER_H_
#define RUNNER_UPDATE_HELPER_H_

// Runs the in-app update helper when the executable is re-launched with
// --hopeapp-update-helper. Waits for the old app instance to exit, runs the
// downloaded Inno Setup installer silently, then relaunches the app.
//
// Returns 0 on success and a nonzero code on failure. Must be called before
// the single-instance mutex is created and before any window or console is
// created: the helper owns no window and must not hold APP_MUTEX_NAME.
int RunUpdateHelper(int argc, wchar_t** argv);

#endif  // RUNNER_UPDATE_HELPER_H_
