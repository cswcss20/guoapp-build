#include "update_helper.h"

#include <windows.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <winver.h>

#include <cwchar>
#include <string>
#include <vector>

#include "app_branding.h"

namespace {

// Exit codes: 0 = update installed and app relaunched (or relaunch
// attempted), 1 = runtime failure, 2 = invalid arguments.
constexpr int kExitOk = 0;
constexpr int kExitFailure = 1;
constexpr int kExitInvalidArgs = 2;

constexpr DWORD kWaitPollMs = 500;
constexpr ULONGLONG kWaitDeadlineMs = 60 * 1000;
constexpr ULONGLONG kTerminateGraceMs = 20 * 1000;
constexpr DWORD kSetupTimeoutMs = 10 * 60 * 1000;

std::string WideToUtf8(const std::wstring& value) {
  if (value.empty()) {
    return std::string();
  }
  const int length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
  if (length <= 0) {
    return std::string();
  }
  std::string result;
  result.resize(static_cast<size_t>(length));
  const int converted = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), result.data(), length, nullptr,
      nullptr);
  if (converted <= 0) {
    return std::string();
  }
  result.resize(static_cast<size_t>(converted));
  return result;
}

std::wstring NarrowToWide(const char* value) {
  if (value == nullptr || value[0] == '\0') {
    return std::wstring();
  }
  const int length = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                            value, -1, nullptr, 0);
  if (length <= 0) {
    return std::wstring();
  }
  std::wstring result;
  result.resize(static_cast<size_t>(length));
  const int converted = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, value, -1, result.data(), length);
  if (converted <= 0) {
    return std::wstring();
  }
  // Drop the null terminator counted by the -1 length form.
  result.resize(static_cast<size_t>(converted - 1));
  return result;
}

std::wstring PackageNameWide() {
  return NarrowToWide(APP_PACKAGE_NAME);
}

std::wstring ExecutableNameWide() {
  return NarrowToWide(APP_EXECUTABLE_NAME);
}

std::wstring NormalizePath(const std::wstring& path) {
  if (path.empty()) {
    return path;
  }
  const DWORD length = ::GetFullPathNameW(path.c_str(), 0, nullptr, nullptr);
  if (length == 0) {
    return path;
  }
  std::wstring result;
  result.resize(length);
  const DWORD written =
      ::GetFullPathNameW(path.c_str(), length, result.data(), nullptr);
  if (written == 0 || written >= length) {
    return path;
  }
  result.resize(written);
  return result;
}

bool PathsEqual(const std::wstring& a, const std::wstring& b) {
  if (a.empty() || b.empty()) {
    return false;
  }
  return ::_wcsicmp(NormalizePath(a).c_str(), NormalizePath(b).c_str()) == 0;
}

bool FileExists(const std::wstring& path) {
  if (path.empty()) {
    return false;
  }
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring ParentDir(const std::wstring& path) {
  const size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring::npos) {
    return std::wstring();
  }
  if (pos == 0) {
    return path.substr(0, 1);
  }
  return path.substr(0, pos);
}

std::wstring JoinPath(const std::wstring& dir, const std::wstring& name) {
  if (dir.empty()) {
    return name;
  }
  if (dir.back() == L'\\' || dir.back() == L'/') {
    return dir + name;
  }
  return dir + L"\\" + name;
}

void TrimTrailingSeparators(std::wstring* path) {
  // Keep a root like "C:\" intact.
  while (path->size() > 3 &&
         (path->back() == L'\\' || path->back() == L'/')) {
    path->pop_back();
  }
}

// Appends timestamped UTF-8 lines to the update log. Every line is flushed
// so the log survives even if the helper is killed mid-update.
class Logger {
 public:
  explicit Logger(const std::wstring& path) {
    if (path.empty()) {
      return;
    }
    // FILE_SHARE_WRITE lets the relocated helper append to the same log
    // while the launcher instance that spawned it is still alive.
    handle_ = ::CreateFileW(path.c_str(), GENERIC_WRITE,
                            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                            OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (handle_ != INVALID_HANDLE_VALUE) {
      ::SetFilePointer(handle_, 0, nullptr, FILE_END);
    }
  }

  ~Logger() {
    if (handle_ != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle_);
    }
  }

  Logger(const Logger&) = delete;
  Logger& operator=(const Logger&) = delete;

  bool ok() const { return handle_ != INVALID_HANDLE_VALUE; }

  void Write(const std::string& message) {
    if (handle_ == INVALID_HANDLE_VALUE) {
      return;
    }
    SYSTEMTIME now{};
    ::GetLocalTime(&now);
    char stamp[32];
    std::snprintf(stamp, sizeof(stamp), "%04d-%02d-%02d %02d:%02d:%02d ",
               now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute,
               now.wSecond);
    std::string line(stamp);
    line += message;
    line += "\r\n";
    DWORD written = 0;
    ::WriteFile(handle_, line.data(), static_cast<DWORD>(line.size()),
                &written, nullptr);
    ::FlushFileBuffers(handle_);
  }

  void WriteWide(const std::wstring& message) { Write(WideToUtf8(message)); }

 private:
  HANDLE handle_ = INVALID_HANDLE_VALUE;
};

struct HelperArgs {
  std::wstring setup_path;
  DWORD app_pid = 0;
  std::wstring current_exe;
  std::wstring log_path;
  std::wstring ready_path;
  std::wstring nonce;
  bool app_pid_valid = false;
  // True when this instance is the %TEMP% copy spawned by the launcher
  // instance (see RelocateToTemp). The relocated instance is the one that
  // writes the ready file and runs setup.
  bool relocated = false;
};

HelperArgs ParseArgs(int argc, wchar_t** argv) {
  HelperArgs args;
  for (int i = 1; i < argc; ++i) {
    const std::wstring flag = argv[i] != nullptr ? argv[i] : L"";
    auto next_value = [&]() -> std::wstring {
      if (i + 1 < argc && argv[i + 1] != nullptr) {
        ++i;
        return argv[i];
      }
      return std::wstring();
    };
    if (flag == L"--setup") {
      args.setup_path = next_value();
    } else if (flag == L"--app-pid") {
      const std::wstring value = next_value();
      if (!value.empty()) {
        wchar_t* end = nullptr;
        const unsigned long parsed = std::wcstoul(value.c_str(), &end, 10);
        if (end != nullptr && *end == L'\0' && parsed > 0 &&
            parsed <= 0xFFFFFFFFul) {
          args.app_pid = static_cast<DWORD>(parsed);
          args.app_pid_valid = true;
        }
      }
    } else if (flag == L"--current-exe") {
      args.current_exe = next_value();
    } else if (flag == L"--log") {
      args.log_path = next_value();
    } else if (flag == L"--ready") {
      args.ready_path = next_value();
    } else if (flag == L"--nonce") {
      args.nonce = next_value();
    } else if (flag == L"--relocated") {
      args.relocated = true;
    }
    // Unknown arguments are ignored for forward compatibility.
  }
  return args;
}

// Returns the full image path for |pid|, or an empty string when the process
// does not exist or its path cannot be queried.
std::wstring GetProcessImagePath(DWORD pid) {
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) {
    return std::wstring();
  }
  std::wstring path;
  DWORD size = 1024;
  for (;;) {
    path.resize(size);
    DWORD current_size = size;
    if (::QueryFullProcessImageNameW(process, 0, path.data(),
                                     &current_size)) {
      path.resize(current_size);
      break;
    }
    if (::GetLastError() != ERROR_INSUFFICIENT_BUFFER || size >= 32768) {
      path.clear();
      break;
    }
    size *= 2;
  }
  ::CloseHandle(process);
  return path;
}

bool ProcessExists(DWORD pid) {
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) {
    return false;
  }
  ::CloseHandle(process);
  return true;
}

// "Parent alive" per spec: the PID exists and its image path equals the
// current exe. A reused PID (path differs) counts as gone.
bool IsParentAlive(const HelperArgs& args, Logger* log, bool* reuse_logged) {
  if (args.app_pid == 0 || args.app_pid == ::GetCurrentProcessId()) {
    return false;
  }
  if (!ProcessExists(args.app_pid)) {
    return false;
  }
  const std::wstring image = GetProcessImagePath(args.app_pid);
  if (image.empty()) {
    // Exists but path unknown (e.g. access denied): assume alive rather
    // than risk installing over a running app.
    return true;
  }
  if (!PathsEqual(image, args.current_exe)) {
    if (!*reuse_logged) {
      *reuse_logged = true;
      log->WriteWide(L"pid reuse detected for app-pid, treating parent as "
                     L"gone: " +
                     image);
    }
    return false;
  }
  return true;
}

std::vector<DWORD> FindSameExeProcesses(const std::wstring& current_exe) {
  std::vector<DWORD> pids;
  const DWORD self = ::GetCurrentProcessId();
  HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) {
    return pids;
  }
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  if (::Process32FirstW(snapshot, &entry)) {
    do {
      const DWORD pid = entry.th32ProcessID;
      if (pid == 0 || pid == self) {
        continue;
      }
      const std::wstring image = GetProcessImagePath(pid);
      if (!image.empty() && PathsEqual(image, current_exe)) {
        pids.push_back(pid);
      }
    } while (::Process32NextW(snapshot, &entry));
  }
  ::CloseHandle(snapshot);
  return pids;
}

bool IsMutexHeld() {
  // Open only: the helper must never create APP_MUTEX_NAME.
  HANDLE mutex = ::OpenMutexW(SYNCHRONIZE, FALSE, APP_MUTEX_NAME);
  if (mutex == nullptr) {
    return false;
  }
  ::CloseHandle(mutex);
  return true;
}

bool IsAppRunning(const HelperArgs& args) {
  if (IsMutexHeld()) {
    return true;
  }
  return !FindSameExeProcesses(args.current_exe).empty();
}

void TerminateSameExeProcesses(const HelperArgs& args, Logger* log) {
  for (const DWORD pid : FindSameExeProcesses(args.current_exe)) {
    HANDLE process =
        ::OpenProcess(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION,
                      FALSE, pid);
    if (process == nullptr) {
      log->Write("terminate failed (open) pid=" + std::to_string(pid) +
                 " error=" + std::to_string(::GetLastError()));
      continue;
    }
    if (::TerminateProcess(process, 1)) {
      log->Write("terminated pid=" + std::to_string(pid));
    } else {
      log->Write("terminate failed pid=" + std::to_string(pid) +
                 " error=" + std::to_string(::GetLastError()));
    }
    ::CloseHandle(process);
  }
}

bool LaunchDetached(const std::wstring& exe_path, Logger* log,
                    const char* what) {
  if (exe_path.empty()) {
    log->Write(std::string(what) + " skipped: empty path");
    return false;
  }
  std::wstring command_line = L"\"" + exe_path + L"\"";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION info{};
  const BOOL created = ::CreateProcessW(nullptr, command_line.data(), nullptr,
                                        nullptr, FALSE, 0, nullptr, nullptr,
                                        &startup, &info);
  if (!created) {
    log->WriteWide(std::wstring(L"launch failed: ") + exe_path);
    log->Write(std::string(what) +
               " launch failed error=" + std::to_string(::GetLastError()));
    return false;
  }
  ::CloseHandle(info.hThread);
  ::CloseHandle(info.hProcess);
  log->WriteWide(std::wstring(L"relaunched ") + exe_path);
  return true;
}

std::wstring ExpandEnv(const std::wstring& value) {
  const DWORD length = ::ExpandEnvironmentStringsW(value.c_str(), nullptr, 0);
  if (length == 0) {
    return value;
  }
  std::wstring result;
  result.resize(length);
  const DWORD written =
      ::ExpandEnvironmentStringsW(value.c_str(), result.data(), length);
  if (written == 0 || written > length) {
    return value;
  }
  result.resize(written - 1);
  return result;
}

// Reads InstallLocation from the Inno Setup uninstall key. Sets
// *from_hklm when the key was found under HKLM (an all-users install,
// which setup can only service with elevation). Both registry views are
// tried: Inno Setup is a 32-bit program and may record the key under
// WOW6432Node.
std::wstring ReadInstallLocationFromRegistry(bool* from_hklm) {
  *from_hklm = false;
  const std::wstring subkey =
      L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\" +
      PackageNameWide() + L"_is1";
  const HKEY roots[] = {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
  const REGSAM views[] = {KEY_WOW64_64KEY, KEY_WOW64_32KEY};
  for (const HKEY root : roots) {
    for (const REGSAM view : views) {
      HKEY key = nullptr;
      if (::RegOpenKeyExW(root, subkey.c_str(), 0, KEY_QUERY_VALUE | view,
                          &key) != ERROR_SUCCESS) {
        continue;
      }
      DWORD type = 0;
      DWORD bytes = 0;
      LONG status = ::RegQueryValueExW(key, L"InstallLocation", nullptr,
                                       &type, nullptr, &bytes);
      if (status == ERROR_SUCCESS && bytes > 0 &&
          (type == REG_SZ || type == REG_EXPAND_SZ)) {
        std::vector<wchar_t> buffer(bytes / sizeof(wchar_t) + 1, L'\0');
        status = ::RegQueryValueExW(
            key, L"InstallLocation", nullptr, &type,
            reinterpret_cast<BYTE*>(buffer.data()), &bytes);
        if (status == ERROR_SUCCESS) {
          std::wstring value(buffer.data());
          if (type == REG_EXPAND_SZ) {
            value = ExpandEnv(value);
          }
          TrimTrailingSeparators(&value);
          ::RegCloseKey(key);
          if (!value.empty()) {
            *from_hklm = (root == HKEY_LOCAL_MACHINE);
            return value;
          }
          continue;
        }
      }
      ::RegCloseKey(key);
    }
  }
  return std::wstring();
}

std::wstring GetEnvVar(const wchar_t* name) {
  const DWORD length = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (length == 0) {
    return std::wstring();
  }
  std::wstring result;
  result.resize(length);
  const DWORD written =
      ::GetEnvironmentVariableW(name, result.data(), length);
  if (written == 0 || written >= length) {
    return std::wstring();
  }
  result.resize(written);
  return result;
}

std::wstring GetTempDir() {
  wchar_t buffer[MAX_PATH];
  const DWORD length = ::GetTempPathW(MAX_PATH, buffer);
  if (length == 0 || length >= MAX_PATH) {
    return std::wstring();
  }
  std::wstring result(buffer, length);
  TrimTrailingSeparators(&result);
  return result;
}

struct InstallDirInfo {
  std::wstring dir;
  // True when the uninstall key lives under HKLM (all-users install).
  bool from_hklm = false;
};

InstallDirInfo ResolveInstallDir(const HelperArgs& args, Logger* log) {
  InstallDirInfo info;
  bool from_hklm = false;
  const std::wstring registry = ReadInstallLocationFromRegistry(&from_hklm);
  info.from_hklm = from_hklm;
  if (!registry.empty()) {
    log->WriteWide(L"installDir from registry: " + registry +
                   (from_hklm ? L" (HKLM)" : L" (HKCU)"));
  }
  // The running exe's directory is ground truth for where this copy
  // lives; the registry value can be stale (moved install, second copy
  // installed elsewhere). Updating the copy that is actually running is
  // what the user asked for.
  const std::wstring exe_dir = ParentDir(NormalizePath(args.current_exe));
  if (!exe_dir.empty()) {
    if (!registry.empty() && !PathsEqual(registry, exe_dir)) {
      log->WriteWide(L"installDir registry/exe mismatch; using exe dir: " +
                     exe_dir);
    }
    info.dir = exe_dir;
    return info;
  }
  if (!registry.empty()) {
    info.dir = registry;
    return info;
  }
  const std::wstring local_app_data = GetEnvVar(L"LOCALAPPDATA");
  if (!local_app_data.empty()) {
    info.dir = JoinPath(JoinPath(local_app_data, L"Programs"),
                        PackageNameWide());
    log->WriteWide(L"installDir fallback: " + info.dir);
    return info;
  }
  log->WriteWide(L"installDir fallback (exe dir): " + exe_dir);
  info.dir = exe_dir;
  return info;
}

bool WriteReadyFile(const HelperArgs& args, Logger* log) {
  HANDLE file = ::CreateFileW(args.ready_path.c_str(), GENERIC_WRITE,
                              FILE_SHARE_READ, nullptr, CREATE_ALWAYS,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    log->Write("ready file create failed error=" +
               std::to_string(::GetLastError()));
    return false;
  }
  const std::string content = WideToUtf8(args.nonce) + "\n" +
                              std::to_string(::GetCurrentProcessId()) + "\n";
  DWORD written = 0;
  const BOOL ok = ::WriteFile(file, content.data(),
                              static_cast<DWORD>(content.size()), &written,
                              nullptr);
  ::FlushFileBuffers(file);
  ::CloseHandle(file);
  if (!ok || written != content.size()) {
    log->Write("ready file write failed");
    return false;
  }
  log->Write("ready written");
  return true;
}

std::wstring SelfExePath() {
  std::wstring path;
  DWORD size = MAX_PATH;
  for (;;) {
    path.resize(size);
    const DWORD written = ::GetModuleFileNameW(nullptr, path.data(), size);
    if (written == 0) {
      return std::wstring();
    }
    if (written < size) {
      path.resize(written);
      return path;
    }
    if (size >= 32768) {
      return std::wstring();
    }
    size *= 2;
  }
}

// Best-effort removal of helper copies left in %TEMP% by earlier update
// attempts. A copy that is still running cannot be deleted and is simply
// skipped; it will be cleaned up by a later attempt.
void CleanupStaleHelpers(const std::wstring& temp_dir,
                         const std::wstring& keep_dir, Logger* log) {
  if (temp_dir.empty()) {
    return;
  }
  // Loose helper exes left by older versions.
  {
    const std::wstring pattern =
        JoinPath(temp_dir, L"hopeapp-update-helper-*.exe");
    WIN32_FIND_DATAW data{};
    HANDLE find = ::FindFirstFileW(pattern.c_str(), &data);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
          continue;
        }
        const std::wstring path = JoinPath(temp_dir, data.cFileName);
        if (::DeleteFileW(path.c_str())) {
          log->WriteWide(L"cleaned stale helper: " + path);
        }
      } while (::FindNextFileW(find, &data));
      ::FindClose(find);
    }
  }
  // Per-attempt helper directories (exe + DLL copies). The ready files
  // (hopeapp-update-<nonce>.ready) also match this pattern but are files,
  // not directories, so they are skipped here.
  {
    const std::wstring pattern = JoinPath(temp_dir, L"hopeapp-update-*");
    WIN32_FIND_DATAW data{};
    HANDLE find = ::FindFirstFileW(pattern.c_str(), &data);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
          continue;
        }
        const std::wstring dir = JoinPath(temp_dir, data.cFileName);
        if (PathsEqual(dir, keep_dir)) {
          continue;
        }
        WIN32_FIND_DATAW inner{};
        HANDLE inner_find =
            ::FindFirstFileW(JoinPath(dir, L"*").c_str(), &inner);
        if (inner_find != INVALID_HANDLE_VALUE) {
          do {
            if ((inner.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
              ::DeleteFileW(JoinPath(dir, inner.cFileName).c_str());
            }
          } while (::FindNextFileW(inner_find, &inner));
          ::FindClose(inner_find);
        }
        if (::RemoveDirectoryW(dir.c_str())) {
          log->WriteWide(L"cleaned stale helper dir: " + dir);
        }
      } while (::FindNextFileW(find, &data));
      ::FindClose(find);
    }
  }
}

bool ReadyFileContainsNonce(const HelperArgs& args) {
  HANDLE file = ::CreateFileW(args.ready_path.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  char buffer[512];
  DWORD read = 0;
  const BOOL ok = ::ReadFile(file, buffer, sizeof(buffer) - 1, &read, nullptr);
  ::CloseHandle(file);
  if (!ok || read == 0) {
    return false;
  }
  buffer[read] = '\0';
  return std::string(buffer).find(WideToUtf8(args.nonce)) !=
         std::string::npos;
}

// Copies this exe (and every DLL next to it) to a per-attempt %TEMP%
// directory and relaunches the copy with --relocated.
//
// Why: the launcher instance runs from the install-dir exe. Setup must
// overwrite that exe and every DLL beside it. The runner exe statically
// imports flutter_windows.dll, the plugin DLLs and the app-local VC
// runtime, so ANY instance of it keeps those install-dir files locked
// for as long as it runs. Inno Setup's Restart Manager (CloseApplications
// defaults to yes, filter *.exe,*.dll,*.chm) cannot close a windowless
// helper, and Windows cannot replace a loaded DLL image, so setup
// aborts. Moving only the exe image is not enough: the copy would still
// load (and lock) the install-dir DLLs. Copying the DLLs alongside and
// launching from the temp directory (the exe's own directory is first
// in the DLL search order) leaves the install dir completely unlocked.
//
// The copy writes the ready file; this launcher only waits for that proof
// and then exits, so Dart's ready-file handshake is unchanged.
bool RelocateToTemp(const HelperArgs& args, Logger* log) {
  const std::wstring self = SelfExePath();
  const std::wstring temp_dir = GetTempDir();
  if (self.empty() || temp_dir.empty()) {
    log->Write("relocate: cannot resolve self path or temp dir");
    return false;
  }
  const std::wstring install_dir = ParentDir(NormalizePath(args.current_exe));
  // The nonce is 32 hex chars from Dart, so it is filename-safe.
  const std::wstring helper_dir =
      JoinPath(temp_dir, L"hopeapp-update-" + args.nonce);
  CleanupStaleHelpers(temp_dir, helper_dir, log);
  if (!::CreateDirectoryW(helper_dir.c_str(), nullptr) &&
      ::GetLastError() != ERROR_ALREADY_EXISTS) {
    log->Write("relocate: create helper dir failed error=" +
               std::to_string(::GetLastError()));
    return false;
  }
  const std::wstring copy_path =
      JoinPath(helper_dir, L"hopeapp-update-helper.exe");
  if (!::CopyFileW(self.c_str(), copy_path.c_str(), FALSE)) {
    log->Write("relocate: copy failed error=" +
               std::to_string(::GetLastError()));
    return false;
  }
  log->WriteWide(L"relocate: copied helper to " + copy_path);

  // Copy the load-time DLLs so the relocated helper never maps (locks)
  // the install-dir copies setup has to replace.
  int dll_copied = 0;
  int dll_failed = 0;
  {
    WIN32_FIND_DATAW data{};
    HANDLE find = ::FindFirstFileW(JoinPath(install_dir, L"*.dll").c_str(),
                                   &data);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
          continue;
        }
        const std::wstring src = JoinPath(install_dir, data.cFileName);
        const std::wstring dst = JoinPath(helper_dir, data.cFileName);
        if (::CopyFileW(src.c_str(), dst.c_str(), FALSE)) {
          ++dll_copied;
        } else {
          ++dll_failed;
          if (dll_failed <= 3) {
            log->WriteWide(L"relocate: dll copy failed: " + src);
          }
        }
      } while (::FindNextFileW(find, &data));
      ::FindClose(find);
    }
  }
  log->Write("relocate: copied " + std::to_string(dll_copied) + " dlls (" +
             std::to_string(dll_failed) + " failed)");

  std::wstring command_line =
      L"\"" + copy_path + L"\" --hopeapp-update-helper --setup \"" +
      args.setup_path + L"\" --app-pid " + std::to_wstring(args.app_pid) +
      L" --current-exe \"" + args.current_exe + L"\" --log \"" +
      args.log_path + L"\" --ready \"" + args.ready_path + L"\" --nonce \"" +
      args.nonce + L"\" --relocated";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION info{};
  const BOOL created = ::CreateProcessW(
      nullptr, command_line.data(), nullptr, nullptr, FALSE, 0, nullptr,
      helper_dir.c_str(), &startup, &info);
  if (!created) {
    log->Write("relocate: launch failed error=" +
               std::to_string(::GetLastError()));
    ::DeleteFileW(copy_path.c_str());
    return false;
  }
  ::CloseHandle(info.hThread);
  log->Write("relocate: launched pid=" + std::to_string(info.dwProcessId));

  // Wait (briefly) for the relocated helper to prove it is running. Dart
  // gives the whole handshake 8 seconds; stay well inside that.
  bool ready = false;
  const ULONGLONG deadline = ::GetTickCount64() + 5000;
  while (::GetTickCount64() < deadline) {
    if (ReadyFileContainsNonce(args)) {
      ready = true;
      break;
    }
    if (::WaitForSingleObject(info.hProcess, 0) == WAIT_OBJECT_0) {
      DWORD exit_code = 0;
      ::GetExitCodeProcess(info.hProcess, &exit_code);
      log->Write("relocate: helper exited early code=" +
                 std::to_string(exit_code));
      break;
    }
    ::Sleep(100);
  }
  ::CloseHandle(info.hProcess);
  if (!ready) {
    log->Write("relocate: helper did not become ready");
    return false;
  }
  log->Write("relocate: helper ready, launcher exiting");
  return true;
}

bool IsProcessElevated() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elevation{};
  DWORD size = 0;
  const BOOL ok = ::GetTokenInformation(token, TokenElevation, &elevation,
                                        sizeof(elevation), &size);
  ::CloseHandle(token);
  return ok && elevation.TokenIsElevated != 0;
}

// Ground-truth writability probe: setup needs to create/replace files in
// the install dir, so try creating (and auto-deleting) a probe file.
bool IsDirWritable(const std::wstring& dir, const std::wstring& nonce) {
  if (dir.empty()) {
    return false;
  }
  const std::wstring probe =
      JoinPath(dir, L"hopeapp-update-probe-" + nonce + L".tmp");
  HANDLE file = ::CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_NEW,
                              FILE_ATTRIBUTE_TEMPORARY |
                                  FILE_FLAG_DELETE_ON_CLOSE,
                              nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  ::CloseHandle(file);
  return true;
}

std::wstring GetFileVersionString(const std::wstring& path) {
  DWORD handle = 0;
  const DWORD size = ::GetFileVersionInfoSizeW(path.c_str(), &handle);
  if (size == 0) {
    return L"unknown";
  }
  std::vector<BYTE> data(size);
  if (!::GetFileVersionInfoW(path.c_str(), 0, size, data.data())) {
    return L"unknown";
  }
  VS_FIXEDFILEINFO* info = nullptr;
  UINT length = 0;
  if (!::VerQueryValueW(data.data(), L"\\",
                        reinterpret_cast<LPVOID*>(&info), &length) ||
      info == nullptr) {
    return L"unknown";
  }
  return std::to_wstring(HIWORD(info->dwFileVersionMS)) + L"." +
         std::to_wstring(LOWORD(info->dwFileVersionMS)) + L"." +
         std::to_wstring(HIWORD(info->dwFileVersionLS)) + L"." +
         std::to_wstring(LOWORD(info->dwFileVersionLS));
}

const char* SetupExitMeaning(DWORD code) {
  switch (code) {
    case 0:
      return "success";
    case 1:
      return "setup failed to initialize";
    case 2:
      return "user cancelled before install";
    case 3:
      return "fatal error during installation";
    case 4:
      return "fatal error during prepare-to-install";
    case 5:
      return "user cancelled during prepare-to-install";
    default:
      return "unknown";
  }
}

struct SetupResult {
  bool ran = false;
  DWORD exit_code = 1;
};

// Runs setup and waits for it. When the install dir is not writable by
// this (non-elevated) helper — an all-users install under Program Files,
// recorded under HKLM — setup is launched elevated via ShellExecuteEx
// "runas" so the user gets a UAC prompt instead of a silent
// access-denied abort. Setup's own manifest is asInvoker
// (PrivilegesRequired=lowest), so a plain CreateProcess never elevates.
SetupResult RunSetup(const HelperArgs& args, const std::wstring& install_dir,
                     bool install_from_hklm, const std::wstring& setup_log,
                     Logger* log) {
  SetupResult result;
  const std::wstring setup_args =
      L"/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /DIR=\"" +
      install_dir + L"\" /LOG=\"" + setup_log + L"\"";
  const bool elevated = IsProcessElevated();
  const bool writable = IsDirWritable(install_dir, args.nonce);
  const bool need_elevation = !elevated && (!writable || install_from_hklm);
  log->Write(std::string("setup launch: elevated=") + (elevated ? "1" : "0") +
             " dirWritable=" + (writable ? "1" : "0") +
             " fromHKLM=" + (install_from_hklm ? "1" : "0") +
             " elevate=" + (need_elevation ? "1" : "0"));

  HANDLE process = nullptr;
  if (need_elevation) {
    SHELLEXECUTEINFOW exec{};
    exec.cbSize = sizeof(exec);
    exec.fMask = SEE_MASK_NOCLOSEPROCESS;
    exec.lpVerb = L"runas";
    exec.lpFile = args.setup_path.c_str();
    exec.lpParameters = setup_args.c_str();
    exec.nShow = SW_SHOWNORMAL;
    if (!::ShellExecuteExW(&exec) || exec.hProcess == nullptr) {
      log->Write("setup elevated launch failed error=" +
                 std::to_string(::GetLastError()) +
                 " (1223 = user declined UAC)");
      return result;
    }
    process = exec.hProcess;
  } else {
    std::wstring command_line = L"\"" + args.setup_path + L"\" " + setup_args;
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION info{};
    if (!::CreateProcessW(nullptr, command_line.data(), nullptr, nullptr,
                          FALSE, 0, nullptr, nullptr, &startup, &info)) {
      log->Write("setup launch failed error=" +
                 std::to_string(::GetLastError()));
      return result;
    }
    ::CloseHandle(info.hThread);
    process = info.hProcess;
  }

  const DWORD wait = ::WaitForSingleObject(process, kSetupTimeoutMs);
  if (wait == WAIT_OBJECT_0) {
    ::GetExitCodeProcess(process, &result.exit_code);
    result.ran = true;
  } else {
    log->Write("setup timed out; terminating setup");
    if (!::TerminateProcess(process, 1)) {
      log->Write("terminate setup failed error=" +
                 std::to_string(::GetLastError()));
    }
    ::WaitForSingleObject(process, 5000);
    result.exit_code = 1;
  }
  ::CloseHandle(process);
  return result;
}

}  // namespace

int RunUpdateHelper(int argc, wchar_t** argv) {
  const HelperArgs args = ParseArgs(argc, argv);
  const DWORD helper_pid = ::GetCurrentProcessId();

  Logger log(args.log_path);
  log.Write("start setup=" + WideToUtf8(args.setup_path) +
            " pid=" + std::to_string(args.app_pid) +
            " exe=" + WideToUtf8(args.current_exe) +
            " helperPid=" + std::to_string(helper_pid) +
            " nonce=" + WideToUtf8(args.nonce) +
            (args.relocated ? " relocated=1" : " relocated=0") +
            " elevated=" + (IsProcessElevated() ? "1" : "0"));

  // Validate before signalling readiness: Dart exits as soon as the ready
  // file appears, so it must only appear once the helper is committed to
  // running the update. On invalid args the app stays open and shows an
  // error instead of closing into a dead helper.
  const bool args_valid = !args.setup_path.empty() && args.app_pid_valid &&
                          !args.current_exe.empty() &&
                          !args.ready_path.empty() && !args.nonce.empty();
  if (!args_valid) {
    log.Write("invalid arguments; aborting");
    return kExitInvalidArgs;
  }
  if (!FileExists(args.setup_path)) {
    log.WriteWide(L"setup file not found: " + args.setup_path);
    return kExitFailure;
  }

  // The launcher instance (started by Dart from the install-dir exe) must
  // not run setup itself: its own running image locks the exe setup has
  // to replace. Hand over to a %TEMP% copy first. The copy writes the
  // ready file, so on failure here Dart never sees readiness, keeps the
  // app open and shows an error.
  if (!args.relocated) {
    return RelocateToTemp(args, &log) ? kExitOk : kExitFailure;
  }

  if (!WriteReadyFile(args, &log)) {
    return kExitFailure;
  }

  // Wait for the old app to exit. Dart exits right after seeing the ready
  // file, so this normally clears in well under a second.
  const ULONGLONG start_tick = ::GetTickCount64();
  bool reuse_logged = false;
  for (;;) {
    const bool parent_alive = IsParentAlive(args, &log, &reuse_logged);
    const bool app_running = IsAppRunning(args);
    if (!parent_alive && !app_running) {
      log.Write("app exited");
      break;
    }
    const ULONGLONG now = ::GetTickCount64();
    if (now - start_tick >= kWaitDeadlineMs) {
      log.Write("app still running after timeout; aborting update");
      LaunchDetached(args.current_exe, &log, "abort relaunch");
      return kExitFailure;
    }
    if (now - start_tick >= kTerminateGraceMs) {
      TerminateSameExeProcesses(args, &log);
    }
    ::Sleep(kWaitPollMs);
  }

  const InstallDirInfo install = ResolveInstallDir(args, &log);
  const std::wstring install_dir = install.dir;
  log.WriteWide(L"installDir=" + install_dir);
  const std::wstring installed_exe =
      JoinPath(install_dir, ExecutableNameWide());
  log.WriteWide(L"installed exe version before: " +
                GetFileVersionString(installed_exe));

  const std::wstring temp_dir = GetTempDir();
  const std::wstring setup_log = temp_dir.empty()
                                     ? L"hopeapp-setup.log"
                                     : JoinPath(temp_dir, L"hopeapp-setup.log");

  const SetupResult setup =
      RunSetup(args, install_dir, install.from_hklm, setup_log, &log);
  const bool setup_ran = setup.ran;
  const DWORD setup_exit = setup.exit_code;
  log.Write("setup exit code=" + std::to_string(setup_exit) + " (" +
            SetupExitMeaning(setup_exit) + ")");
  log.WriteWide(L"installed exe version after: " +
                GetFileVersionString(installed_exe));

  // Always try to bring the app back, even when setup failed.
  std::wstring target;
  if (FileExists(installed_exe)) {
    target = installed_exe;
  } else if (FileExists(args.current_exe)) {
    target = args.current_exe;
  }
  if (!target.empty()) {
    LaunchDetached(target, &log, "relaunch");
  } else {
    log.Write("no executable found to relaunch");
  }
  log.Write("done");
  return (setup_ran && setup_exit == 0) ? kExitOk : kExitFailure;
}
