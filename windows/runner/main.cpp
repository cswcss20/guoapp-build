#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cwchar>

#include "flutter_window.h"
#include "update_helper.h"
#include "utils.h"
#include "app_branding.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // The update helper re-launches this exe with --hopeapp-update-helper.
  // It must run before the single-instance mutex, COM and Flutter init,
  // and must never create APP_MUTEX_NAME or any window/console.
  {
    int argc = 0;
    wchar_t **argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
    if (argv != nullptr) {
      bool is_helper = false;
      for (int i = 1; i < argc; ++i) {
        if (argv[i] != nullptr &&
            ::wcscmp(argv[i], L"--hopeapp-update-helper") == 0) {
          is_helper = true;
          break;
        }
      }
      if (is_helper) {
        const int exit_code = RunUpdateHelper(argc, argv);
        ::LocalFree(argv);
        return exit_code;
      }
      ::LocalFree(argv);
    }
  }

  ::CreateMutexW(nullptr, FALSE, APP_MUTEX_NAME);
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", APP_WINDOW_TITLE);
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      }
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Size size(1280, 720);
  Win32Window::Point origin(10, 10);
  HMONITOR primary = MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (GetMonitorInfo(primary, &monitor)) {
    const double scale = FlutterDesktopGetDpiForMonitor(primary) / 96.0;
    const RECT& work = monitor.rcWork;
    const auto center = [scale](LONG start, LONG end, unsigned int extent) {
      return static_cast<unsigned int>((std::max)(
          start / scale, (start + end) / 2.0 / scale - extent / 2.0));
    };
    origin = Win32Window::Point(center(work.left, work.right, size.width),
                                center(work.top, work.bottom, size.height));
  }
  if (!window.Create(APP_WINDOW_TITLE, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
