#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

#include "mini_edge_snap.h"

namespace {

// Windows 11 window attributes for frame colors; redefined for older SDKs
// (same pattern as DWMWA_USE_IMMERSIVE_DARK_MODE in win32_window.cpp).
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif

// 可縮放邊框厚度（physical px，跟視窗 DPI 走）：WM_NCCALCSIZE 最大化時
// 將 client area 內縮呢個厚度，避免內容被螢幕邊切走；WM_NCHITTEST
// 用同一厚度判定邊框縮放熱區。GetSystemMetricsForDpi 經 GetProcAddress
// 動態載入（跟 win32_window.cpp 嘅 EnableNonClientDpiScaling 同一手法），
// 舊 SDK／舊系統 fallback 去 GetSystemMetrics。
int FrameThickness(HWND window) {
  using GetSystemMetricsForDpiFn = int __stdcall(int, UINT);
  static const auto get_system_metrics_for_dpi =
      []() -> GetSystemMetricsForDpiFn* {
    HMODULE user32 = LoadLibraryA("User32.dll");
    if (!user32) {
      return nullptr;
    }
    auto fn = reinterpret_cast<GetSystemMetricsForDpiFn*>(
        GetProcAddress(user32, "GetSystemMetricsForDpi"));
    if (!fn) {
      FreeLibrary(user32);
    }
    // 成功時保留 module handle，確保函數指標長期有效（一次性，唔回收）。
    return fn;
  }();
  if (get_system_metrics_for_dpi) {
    const UINT dpi = FlutterDesktopGetDpiForHWND(window);
    return get_system_metrics_for_dpi(SM_CXSIZEFRAME, dpi) +
           get_system_metrics_for_dpi(SM_CXPADDEDBORDER, dpi);
  }
  return GetSystemMetrics(SM_CXSIZEFRAME) +
         GetSystemMetrics(SM_CXPADDEDBORDER);
}

constexpr double kMiniExtent = 480;
constexpr double kMiniMinExtent = 200;
constexpr double kMiniMargin = 24;
constexpr int kBossKeyId = 1;

std::optional<int> IntArgument(const flutter::EncodableMap& args,
                               const char* key) {
  const auto found = args.find(flutter::EncodableValue(key));
  if (found == args.end()) return std::nullopt;
  if (const auto* value = std::get_if<int32_t>(&found->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&found->second)) {
    return static_cast<int>(*value);
  }
  return std::nullopt;
}

bool BoolArgument(const flutter::EncodableMap& args, const char* key) {
  const auto found = args.find(flutter::EncodableValue(key));
  if (found == args.end()) return false;
  const auto* value = std::get_if<bool>(&found->second);
  return value && *value;
}

UINT BossKeyCode(const std::string& key) {
  if (key.size() == 1 && ((key[0] >= 'A' && key[0] <= 'Z') ||
                          (key[0] >= '0' && key[0] <= '9'))) {
    return key[0];
  }
  if (key.size() >= 2 && key.size() <= 3 && key[0] == 'F') {
    const int number = std::atoi(key.c_str() + 1);
    if (number >= 1 && number <= 12) return VK_F1 + number - 1;
  }
  return 0;
}

SIZE MiniSize(double aspect, double extent) {
  if (aspect >= 1) {
    return {std::lround(extent), std::lround(extent / aspect)};
  }
  return {std::lround(extent * aspect), std::lround(extent)};
}

double WindowScale(HWND window) {
  return FlutterDesktopGetDpiForHWND(window) / 96.0;
}

LRESULT CALLBACK DeclineAccessibilityQueries(HWND window, UINT message,
                                             WPARAM wparam, LPARAM lparam,
                                             UINT_PTR, DWORD_PTR) {
  if (message == WM_GETOBJECT) {
    return DefWindowProc(window, message, wparam, lparam);
  }
  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(window, DeclineAccessibilityQueries, 0);
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

// 自訂窗框 subclass proc（OnCreate 喺 RegisterPlugins 之後安裝）：
// subclass 行喺 Win32Window::WndProc 之前，所以呢度答 WM_NCCALCSIZE
// 係全條鏈最先，任何 plugin delegate 都冇機會改寫 client rect。
LRESULT CALLBACK FlutterWindow::FrameSubclassProc(HWND hwnd, UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam,
                                                  UINT_PTR subclass_id,
                                                  DWORD_PTR ref_data) {
  auto* self = reinterpret_cast<FlutterWindow*>(ref_data);
  switch (message) {
    case WM_NCCALCSIZE: {
      // client = window rect；最大化時內縮邊框厚度（同 MessageHandler
      // 嘅後備處理一致，嗰邊而家只係雙保險）。
      RECT* client = wparam
                         ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                         : reinterpret_cast<RECT*>(lparam);
      if (self && !self->fullscreen_ && !self->mini_ && IsZoomed(hwnd)) {
        const int inset = FrameThickness(hwnd);
        client->left += inset;
        client->top += inset;
        client->right -= inset;
        client->bottom -= inset;
      }
      return 0;
    }
    case WM_STYLECHANGING:
      // 任何人（plugin／engine／自己嘅 mini/fullscreen 路徑）經
      // SetWindowLong 改 GWL_STYLE 時，都唔准加返 WS_CAPTION：
      // 有 WS_CAPTION 先有 caption area 畀 DWM 畫灰帶。
      if (wparam == GWL_STYLE) {
        auto* style = reinterpret_cast<STYLESTRUCT*>(lparam);
        style->styleNew &= ~WS_CAPTION;
      }
      break;
    case WM_NCPAINT:
      // 封鎖預設 non-client 繪製：client 已覆蓋成個 window rect，
      // 唔需要系統畫任何 frame；DWM 陰影／圓角唔受 WM_NCPAINT 影響。
      return 0;
    case WM_NCDESTROY:
      RemoveWindowSubclass(hwnd, FrameSubclassProc, subclass_id);
      break;
    default:
      break;
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // 自訂窗框 subclass：必須喺 plugin 註冊之後安裝，確保 WM_NCCALCSIZE
  // 由我哋最先答（subclass proc 行喺 window WndProc 之前，plugin
  // delegate 經 HandleTopLevelWindowProc 只會喺我哋 MessageHandler
  // 之後先行）。+168 只喺 MessageHandler 處理 NCCALCSIZE 實測仍有
  // 灰帶（DWM 喺頂部畫出 caption 高度嘅 frame），改用 subclass +
  // WM_STYLECHANGING 攔截 + WM_NCPAINT 封鎖三重保險。
  SetWindowSubclass(GetHandle(), FrameSubclassProc, 1,
                    reinterpret_cast<DWORD_PTR>(this));
  // plugin／engine 初始化期間若有任何一層改過 style，再剝一次
  // WS_CAPTION 並強制重算 non-client area（之後 STYLECHANGING
  // 攔截會令 WS_CAPTION 永遠加唔返）。
  SetWindowLongPtr(GetHandle(), GWL_STYLE,
                   GetWindowLongPtr(GetHandle(), GWL_STYLE) & ~WS_CAPTION);
  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
  media_controls_ = std::make_unique<MediaControls>(
      GetHandle(), flutter_controller_->engine()->messenger());
  device_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "duanju/device",
          &flutter::StandardMethodCodec::GetInstance());
  device_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "setFullScreen") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          const bool* enabled = nullptr;
          if (args) {
            const auto found = args->find(flutter::EncodableValue("enabled"));
            if (found != args->end()) enabled = std::get_if<bool>(&found->second);
          }
          if (!enabled) {
            result->Error("bad_args", "enabled is required");
            return;
          }
          SetFullScreen(*enabled);
          result->Success();
          return;
        }
        if (call.method_name() == "setMiniWindow") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          const bool* enabled = nullptr;
          const double* aspect = nullptr;
          if (args) {
            const auto found = args->find(flutter::EncodableValue("enabled"));
            if (found != args->end()) enabled = std::get_if<bool>(&found->second);
            const auto ratio = args->find(flutter::EncodableValue("aspect"));
            if (ratio != args->end()) aspect = std::get_if<double>(&ratio->second);
          }
          if (!enabled || (*enabled && (!aspect || !(*aspect > 0)))) {
            result->Error("bad_args", "enabled and aspect are required");
            return;
          }
          if (!*enabled) {
            result->Success(ExitMiniWindow());
            return;
          }
          EnterMiniWindow(*aspect, *args);
          result->Success();
          return;
        }
        if (call.method_name() == "windowFrame") {
          result->Success(WindowFrame());
          return;
        }
        if (call.method_name() == "setWindowFrame") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args || !SetWindowFrame(*args)) {
            result->Error("bad_args", "left, top, width and height are required");
            return;
          }
          result->Success();
          return;
        }
        if (call.method_name() == "setBossKey") {
          result->Success(flutter::EncodableValue(SetBossKey(
              std::get_if<flutter::EncodableMap>(call.arguments()))));
          return;
        }
        if (call.method_name() == "setMiniEdgeSnap") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          edge_snap_.SetEnabled(args && BoolArgument(*args, "enabled"));
          result->Success();
          return;
        }
        if (call.method_name() == "setWindowBackground") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Error("bad_args", "argb is required");
            return;
          }
          SetWindowBackground(*args);
          result->Success();
          return;
        }
        if (call.method_name() != "playbackPower") {
          result->NotImplemented();
          return;
        }
        SYSTEM_POWER_STATUS power{};
        const bool known = GetSystemPowerStatus(&power) != 0;
        MEMORYSTATUSEX memory{};
        memory.dwLength = sizeof(memory);
        const bool memory_known = GlobalMemoryStatusEx(&memory) != 0;
        flutter::EncodableMap values;
        values[flutter::EncodableValue("batterySaver")] =
            flutter::EncodableValue(known && power.SystemStatusFlag == 1);
        values[flutter::EncodableValue("onBattery")] =
            flutter::EncodableValue(!known || power.ACLineStatus != 1);
        values[flutter::EncodableValue("lowMemory")] =
            flutter::EncodableValue(!memory_known || memory.ullTotalPhys < 4ULL * 1024 * 1024 * 1024);
        result->Success(flutter::EncodableValue(values));
      });
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&taskbar_))) ||
      FAILED(taskbar_->HrInit())) {
    taskbar_.Reset();
  }
  edge_snap_.Init(GetHandle(), [this](bool hidden) {
    if (device_channel_) {
      device_channel_->InvokeMethod(
          "miniEdgeHidden", std::make_unique<flutter::EncodableValue>(hidden));
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(),
                    DeclineAccessibilityQueries, 0, 0);
  // 初始邊框色跟深色主題底色（Dart 第一幀會經 setWindowBackground 校正）。
  DwmSetWindowAttribute(GetHandle(), DWMWA_BORDER_COLOR, &window_background_,
                        sizeof(window_background_));
  DwmSetWindowAttribute(GetHandle(), DWMWA_CAPTION_COLOR, &window_background_,
                        sizeof(window_background_));

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetFullScreen(bool enabled) {
  if (enabled == fullscreen_) {
    return;
  }
  HWND window = GetHandle();
  if (enabled) {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (!GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return;
    }
    placement_before_fullscreen_.length = sizeof(WINDOWPLACEMENT);
    GetWindowPlacement(window, &placement_before_fullscreen_);
    SetWindowLong(window, GWL_STYLE,
                  GetWindowLong(window, GWL_STYLE) & ~WS_MAXIMIZE);
    fullscreen_ = true;
    const RECT target = monitor.rcMonitor;
    SetWindowPos(window, nullptr, target.left, target.top,
                 target.right - target.left, target.bottom - target.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  } else {
    fullscreen_ = false;
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED);
    BOOL transitions_disabled = TRUE;
    DwmSetWindowAttribute(window, DWMWA_TRANSITIONS_FORCEDISABLED,
                          &transitions_disabled, sizeof(transitions_disabled));
    SetWindowPlacement(window, &placement_before_fullscreen_);
    transitions_disabled = FALSE;
    DwmSetWindowAttribute(window, DWMWA_TRANSITIONS_FORCEDISABLED,
                          &transitions_disabled, sizeof(transitions_disabled));
  }
  if (taskbar_) {
    taskbar_->MarkFullscreenWindow(window, enabled);
  }
}

void FlutterWindow::EnterMiniWindow(double aspect,
                                    const flutter::EncodableMap& args) {
  HWND window = GetHandle();
  const double scale = WindowScale(window);
  mini_aspect_ = aspect;
  edge_snap_.SetScale(scale);
  if (mini_) {
    edge_snap_.Reset();
    RECT frame;
    GetWindowRect(window, &frame);
    const SIZE size = MiniSize(
        aspect, std::max(frame.right - frame.left, frame.bottom - frame.top));
    SetWindowPos(window, nullptr, 0, 0, size.cx, size.cy,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    return;
  }
  fullscreen_before_mini_ = fullscreen_;
  if (fullscreen_) {
    SetFullScreen(false);
  }
  placement_before_mini_.length = sizeof(WINDOWPLACEMENT);
  GetWindowPlacement(window, &placement_before_mini_);
  if (IsZoomed(window)) {
    ShowWindow(window, SW_RESTORE);
  }
  const auto left = IntArgument(args, "left");
  const auto top = IntArgument(args, "top");
  const auto extent = IntArgument(args, "extent");
  RECT target{};
  bool placed = false;
  if (left && top && extent && *extent >= kMiniMinExtent * scale) {
    const SIZE size = MiniSize(aspect, *extent);
    target = {*left, *top, *left + size.cx, *top + size.cy};
    placed = MonitorFromRect(&target, MONITOR_DEFAULTTONULL) != nullptr;
  }
  if (!placed) {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    const SIZE size = MiniSize(aspect, kMiniExtent * scale);
    const LONG margin = std::lround(kMiniMargin * scale);
    target.right = monitor.rcWork.right - margin;
    target.bottom = monitor.rcWork.bottom - margin;
    target.left = target.right - size.cx;
    target.top = target.bottom - size.cy;
  }
  style_before_mini_ = GetWindowLong(window, GWL_STYLE);
  SetWindowLong(window, GWL_STYLE, style_before_mini_ & ~WS_CAPTION);
  mini_ = true;
  edge_snap_.Reset();
  SetWindowPos(window, HWND_TOPMOST, target.left, target.top,
               target.right - target.left, target.bottom - target.top,
               SWP_FRAMECHANGED);
  edge_snap_.SetMiniActive(true);
}

flutter::EncodableValue FlutterWindow::ExitMiniWindow() {
  if (!mini_) {
    return flutter::EncodableValue();
  }
  HWND window = GetHandle();
  edge_snap_.SetMiniActive(false);
  edge_snap_.Reset();
  RECT frame;
  GetWindowRect(window, &frame);
  mini_ = false;
  SetWindowLong(window, GWL_STYLE, style_before_mini_);
  SetWindowPos(window, HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  SetWindowPlacement(window, &placement_before_mini_);
  if (fullscreen_before_mini_) {
    SetFullScreen(true);
  }
  flutter::EncodableMap values;
  values[flutter::EncodableValue("left")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.left));
  values[flutter::EncodableValue("top")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.top));
  values[flutter::EncodableValue("extent")] = flutter::EncodableValue(
      static_cast<int32_t>(std::max(frame.right - frame.left,
                                    frame.bottom - frame.top)));
  return flutter::EncodableValue(values);
}

flutter::EncodableValue FlutterWindow::WindowFrame() {
  HWND window = GetHandle();
  if (fullscreen_ || mini_ || IsZoomed(window) || IsIconic(window)) {
    return flutter::EncodableValue();
  }
  RECT frame;
  GetWindowRect(window, &frame);
  flutter::EncodableMap values;
  values[flutter::EncodableValue("left")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.left));
  values[flutter::EncodableValue("top")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.top));
  values[flutter::EncodableValue("width")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.right - frame.left));
  values[flutter::EncodableValue("height")] =
      flutter::EncodableValue(static_cast<int32_t>(frame.bottom - frame.top));
  return flutter::EncodableValue(values);
}

bool FlutterWindow::SetWindowFrame(const flutter::EncodableMap& args) {
  const auto left = IntArgument(args, "left");
  const auto top = IntArgument(args, "top");
  const auto width = IntArgument(args, "width");
  const auto height = IntArgument(args, "height");
  if (!left || !top || !width || !height || *width <= 0 || *height <= 0) {
    return false;
  }
  HWND window = GetHandle();
  const int title = static_cast<int>(std::lround(40 * WindowScale(window)));
  RECT strip{*left, *top, *left + *width, *top + std::min(*height, title)};
  if (!MonitorFromRect(&strip, MONITOR_DEFAULTTONULL)) {
    return true;
  }
  for (int pass = 0; pass < 2; ++pass) {
    // SWP_FRAMECHANGED：還原窗框時強制重算 non-client area，
    // 否則隱藏原生標題列後 client area 可能沿用舊 caption 高度，
    // Flutter surface 蓋唔滿視窗、頂部留灰帶。
    SetWindowPos(window, nullptr, *left, *top, *width, *height,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }
  return true;
}

void FlutterWindow::SetWindowBackground(const flutter::EncodableMap& args) {
  const auto found = args.find(flutter::EncodableValue("argb"));
  if (found == args.end()) {
    return;
  }
  int64_t value = 0;
  if (const auto* narrow = std::get_if<int32_t>(&found->second)) {
    value = *narrow;
  } else if (const auto* wide = std::get_if<int64_t>(&found->second)) {
    value = *wide;
  } else {
    return;
  }
  const COLORREF color =
      RGB((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF);
  if (color == window_background_) {
    return;
  }
  window_background_ = color;
  HWND window = GetHandle();
  DwmSetWindowAttribute(window, DWMWA_BORDER_COLOR, &window_background_,
                        sizeof(window_background_));
  DwmSetWindowAttribute(window, DWMWA_CAPTION_COLOR, &window_background_,
                        sizeof(window_background_));
  // 強制 DWM 用新邊框色重繪 frame；同時令未覆蓋 client area 用新色重填。
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
  InvalidateRect(window, nullptr, TRUE);
}

bool FlutterWindow::SetBossKey(const flutter::EncodableMap* args) {
  HWND window = GetHandle();
  UnregisterHotKey(window, kBossKeyId);
  if (!args) return true;
  const auto found = args->find(flutter::EncodableValue("key"));
  const auto* key =
      found == args->end() ? nullptr : std::get_if<std::string>(&found->second);
  const UINT code = key ? BossKeyCode(*key) : 0;
  if (!code) return false;
  UINT modifiers = MOD_NOREPEAT;
  if (BoolArgument(*args, "ctrl")) modifiers |= MOD_CONTROL;
  if (BoolArgument(*args, "alt")) modifiers |= MOD_ALT;
  if (BoolArgument(*args, "shift")) modifiers |= MOD_SHIFT;
  if (BoolArgument(*args, "meta")) modifiers |= MOD_WIN;
  return RegisterHotKey(window, kBossKeyId, modifiers, code) != 0;
}

void FlutterWindow::ToggleHidden() {
  HWND window = GetHandle();
  if (IsWindowVisible(window)) {
    if (device_channel_) device_channel_->InvokeMethod("bossKeyHidden", nullptr);
    ShowWindow(window, SW_HIDE);
    return;
  }
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}

void FlutterWindow::KeepMiniAspect(WPARAM edge, RECT* frame) {
  double width = frame->right - frame->left;
  double height = frame->bottom - frame->top;
  if (edge == WMSZ_TOP || edge == WMSZ_BOTTOM) {
    width = height * mini_aspect_;
  } else {
    height = width / mini_aspect_;
  }
  const double minimum = kMiniMinExtent * WindowScale(GetHandle());
  const double extent = std::max(width, height);
  if (extent < minimum) {
    width *= minimum / extent;
    height *= minimum / extent;
  }
  if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT) {
    frame->left = frame->right - std::lround(width);
  } else {
    frame->right = frame->left + std::lround(width);
  }
  if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT) {
    frame->top = frame->bottom - std::lround(height);
  } else {
    frame->bottom = frame->top + std::lround(height);
  }
}

void FlutterWindow::OnDestroy() {
  UnregisterHotKey(GetHandle(), kBossKeyId);
  media_controls_.reset();
  device_channel_.reset();
  taskbar_.Reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_ENTERSIZEMOVE) {
    edge_snap_.SetDragActive(true);
  } else if (message == WM_MOVING) {
    edge_snap_.OnMoving(reinterpret_cast<RECT*>(lparam));
  } else if (message == WM_EXITSIZEMOVE) {
    edge_snap_.SetScale(WindowScale(hwnd));
    edge_snap_.OnDragFinished();
  }

  // 自訂標題列：client area 由我哋全權決定，必須喺 window_manager
  // plugin 之前處理 WM_NCCALCSIZE。plugin 嘅 TitleBarStyle.hidden
  // 處理保留 WS_CAPTION 再用 NCCALCSIZE 遮 caption，DWM 喺視窗啟用／
  // 主題切換後重繪 frame 時會將 caption 區塗成灰帶蓋住頂部（+167
  // 已實證）。WS_CAPTION 已喺建立時移除，呢度直接令 client =
  // window rect；最大化時內縮邊框厚度，避免內容超出工作區被切走。
  if (message == WM_NCCALCSIZE) {
    // wParam=TRUE 時 lParam 係 NCCALCSIZE_PARAMS（rgrc[0] 為建議
    // window rect），FALSE 時係 RECT（建議 window rect，返回 client
    // rect）。兩者都直接以 window rect 為 client rect，最大化時內縮。
    RECT* client = wparam
                       ? &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                       : reinterpret_cast<RECT*>(lparam);
    if (!fullscreen_ && !mini_ && IsZoomed(hwnd)) {
      const int inset = FrameThickness(hwnd);
      client->left += inset;
      client->top += inset;
      client->right -= inset;
      client->bottom -= inset;
    }
    return 0;
  }

  // 未被 Flutter child 覆蓋嘅 client area（例如 resize 期間）用主題
  // 底色填滿，唔好露出系統灰色。
  if (message == WM_ERASEBKGND) {
    RECT rect;
    GetClientRect(hwnd, &rect);
    HBRUSH brush = CreateSolidBrush(window_background_);
    FillRect(reinterpret_cast<HDC>(wparam), &rect, brush);
    DeleteObject(brush);
    return 1;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_NCHITTEST: {
      // client = window rect 之後，自己按邊框厚度判定縮放熱區
      // （plugin 已喺之前處理 !resizable → HTNOWHERE）。
      // 最大化／全屏／小窗交返預設處理：小窗縮放經 Dart
      // startResizing 直接送 WM_NCLBUTTONDOWN，唔靠 hit test。
      if (fullscreen_ || mini_ || IsZoomed(hwnd)) {
        break;
      }
      const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      RECT frame;
      GetWindowRect(hwnd, &frame);
      const int border = FrameThickness(hwnd);
      const bool left = point.x < frame.left + border;
      const bool right = point.x >= frame.right - border;
      const bool top = point.y < frame.top + border;
      const bool bottom = point.y >= frame.bottom - border;
      if (top && left) return HTTOPLEFT;
      if (top && right) return HTTOPRIGHT;
      if (bottom && left) return HTBOTTOMLEFT;
      if (bottom && right) return HTBOTTOMRIGHT;
      if (left) return HTLEFT;
      if (right) return HTRIGHT;
      if (top) return HTTOP;
      if (bottom) return HTBOTTOM;
      break;
    }
    case WM_NCACTIVATE:
      if (mini_) {
        return DefWindowProc(hwnd, message, wparam, -1);
      }
      break;
    case WM_SIZING:
      if (mini_) {
        KeepMiniAspect(wparam, reinterpret_cast<RECT*>(lparam));
        return TRUE;
      }
      break;
    case WM_SYSCOMMAND:
      if (mini_ && (wparam & 0xFFF0) == SC_MOVE) {
        const LONG style = GetWindowLong(hwnd, GWL_STYLE);
        SetWindowLong(hwnd, GWL_STYLE,
                      style & ~(WS_THICKFRAME | WS_MAXIMIZEBOX));
        const LRESULT moved = DefWindowProc(hwnd, message, wparam, lparam);
        SetWindowLong(hwnd, GWL_STYLE, style);
        return moved;
      }
      break;
    case WM_DPICHANGED:
      edge_snap_.SetScale(WindowScale(hwnd));
      break;
    case WM_TIMER:
      if (wparam == mini_edge_snap::kTimerId) {
        edge_snap_.OnTimerTick();
        return 0;
      }
      break;
    case WM_HOTKEY:
      if (wparam == kBossKeyId) {
        ToggleHidden();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case MediaControls::kCommandMessage:
      if (media_controls_) media_controls_->HandleCommand(wparam, lparam);
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
