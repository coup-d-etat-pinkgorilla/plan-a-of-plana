#include "flutter_window.h"

#include <tlhelp32.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <iterator>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "taskbar_relaunch.h"

namespace {
constexpr char kWindowChannel[] = "ba_planner/window_dock";
// SF1: grant foreground rights to the current backend child only, right before
// an explicit input-section approval or an inventory session start (before the
// dock) (lib/services/foreground_grant_service.dart).
constexpr char kAllowBackendForeground[] = "allow_backend_foreground";
// IFG3: read-only foreground window category (planner / other / none). Changes
// no window or foreground state. Also a key in every grant response.
constexpr char kForegroundOwner[] = "foreground_owner";
// ASFW_ANY is never accepted or passed.
constexpr DWORD kAnyProcess = static_cast<DWORD>(-1);

struct ProcessEntry {
  DWORD pid;
  DWORD parent;
};

bool ListProcesses(std::vector<ProcessEntry>* entries) {
  HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return false;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  bool ok = ::Process32FirstW(snapshot, &entry) != FALSE;
  while (ok) {
    entries->push_back({entry.th32ProcessID, entry.th32ParentProcessID});
    ok = ::Process32NextW(snapshot, &entry) != FALSE;
  }
  ::CloseHandle(snapshot);
  return !entries->empty();
}

bool ProcessCreationTime(DWORD pid, ULONGLONG* created) {
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  FILETIME creation{}, exited{}, kernel{}, user{};
  const bool ok =
      ::GetProcessTimes(process, &creation, &exited, &kernel, &user) != FALSE;
  ::CloseHandle(process);
  if (!ok) return false;
  *created = (static_cast<ULONGLONG>(creation.dwHighDateTime) << 32) |
             creation.dwLowDateTime;
  return true;
}

bool ProcessImagePath(DWORD pid, std::wstring* path) {
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  wchar_t buffer[MAX_PATH * 2]{};
  DWORD size = static_cast<DWORD>(std::size(buffer));
  const bool ok =
      ::QueryFullProcessImageNameW(process, 0, buffer, &size) != FALSE;
  ::CloseHandle(process);
  if (!ok) return false;
  path->assign(buffer, size);
  return true;
}

std::wstring Lowercase(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return value;
}

// py.exe/pyw.exe (Windows Python launcher) or a venv redirector
// (<venv>\Scripts\python(w).exe next to <venv>\pyvenv.cfg) re-launches the real
// interpreter as its own child process.
bool IsPythonLauncher(const std::wstring& image) {
  const auto slash = image.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return false;
  const std::wstring name = Lowercase(image.substr(slash + 1));
  if (name == L"py.exe" || name == L"pyw.exe") return true;
  if (name != L"python.exe" && name != L"pythonw.exe") return false;
  const std::wstring folder = image.substr(0, slash);
  const auto parent = folder.find_last_of(L"\\/");
  if (parent == std::wstring::npos) return false;
  const std::wstring config = folder.substr(0, parent) + L"\\pyvenv.cfg";
  const DWORD attributes = ::GetFileAttributesW(config.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// IFG3: who owns the foreground window right now, as one of three closed
// values. No PID, window title, class name or process name leaves the runner.
const char* ForegroundOwnerCategory() {
  HWND foreground = ::GetForegroundWindow();
  if (!foreground) return "none";
  DWORD owner = 0;
  ::GetWindowThreadProcessId(foreground, &owner);
  return owner == ::GetCurrentProcessId() ? "planner" : "other";
}

flutter::EncodableValue GrantResponse(const char* code, bool granted,
                                      const char* target, DWORD last_error,
                                      const char* foreground_owner) {
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("code"), flutter::EncodableValue(code)},
      {flutter::EncodableValue("granted"), flutter::EncodableValue(granted)},
      {flutter::EncodableValue("target"), flutter::EncodableValue(target)},
      {flutter::EncodableValue("last_error"),
       flutter::EncodableValue(static_cast<int64_t>(last_error))},
      {flutter::EncodableValue(kForegroundOwner),
       flutter::EncodableValue(foreground_owner)},
  });
}

// Allows exactly one process, the backend interpreter, to take the foreground.
// Calls AllowSetForegroundWindow only while this planner owns the foreground
// window and only for its own direct child (or that launcher's single child).
// No system setting or synthetic input is used to bypass foreground limits.
// IFG3: every response carries the foreground owner category read once at the
// start; the foreground check uses that same reading.
flutter::EncodableValue AllowBackendForeground(int64_t requested) {
  const char* const owner = ForegroundOwnerCategory();
  if (requested <= 0 || requested >= static_cast<int64_t>(kAnyProcess)) {
    return GrantResponse("invalid_pid", false, "none", 0, owner);
  }
  const DWORD self = ::GetCurrentProcessId();
  const DWORD pid = static_cast<DWORD>(requested);
  if (pid == self) return GrantResponse("invalid_pid", false, "none", 0, owner);
  if (std::string(owner) != "planner") {
    return GrantResponse("not_foreground", false, "none", 0, owner);
  }
  std::vector<ProcessEntry> processes;
  ULONGLONG self_created = 0;
  ULONGLONG pid_created = 0;
  std::wstring image;
  if (!ListProcesses(&processes) || !ProcessCreationTime(self, &self_created) ||
      !ProcessCreationTime(pid, &pid_created) ||
      !ProcessImagePath(pid, &image)) {
    return GrantResponse("query_failed", false, "none", 0, owner);
  }
  const auto row = std::find_if(
      processes.begin(), processes.end(),
      [pid](const ProcessEntry& entry) { return entry.pid == pid; });
  // A reused PID would be younger than its recorded parent relation allows.
  if (row == processes.end() || row->parent != self ||
      pid_created < self_created) {
    return GrantResponse("not_child", false, "none", 0, owner);
  }
  DWORD target = pid;
  const char* target_kind = "self";
  if (IsPythonLauncher(image)) {
    std::vector<DWORD> children;
    for (const auto& entry : processes) {
      if (entry.parent != pid || entry.pid == pid) continue;
      ULONGLONG child_created = 0;
      if (!ProcessCreationTime(entry.pid, &child_created)) {
        return GrantResponse("query_failed", false, "none", 0, owner);
      }
      if (child_created >= pid_created) children.push_back(entry.pid);
    }
    if (children.empty()) {
      return GrantResponse("interpreter_not_found", false, "none", 0, owner);
    }
    if (children.size() > 1) {
      return GrantResponse("interpreter_ambiguous", false, "none", 0, owner);
    }
    target = children.front();
    target_kind = "child";
  }
  if (target == 0 || target == kAnyProcess || target == self) {
    return GrantResponse("invalid_pid", false, "none", 0, owner);
  }
  if (::AllowSetForegroundWindow(target)) {
    return GrantResponse("granted", true, target_kind, 0, owner);
  }
  const DWORD error = ::GetLastError();
  return GrantResponse("allow_failed", false, target_kind, error, owner);
}

bool ParseTargetHandle(const std::string& target_id, HWND* target) {
  constexpr char prefix[] = "hwnd:";
  if (target_id.rfind(prefix, 0) != 0) return false;
  try {
    const auto raw = std::stoull(target_id.substr(sizeof(prefix) - 1), nullptr, 16);
    *target = reinterpret_cast<HWND>(static_cast<uintptr_t>(raw));
    return ::IsWindow(*target) != FALSE;
  } catch (...) {
    return false;
  }
}

int RectWidth(const RECT& rect) { return rect.right - rect.left; }

// R-105 B-1: minimum client area in logical pixels.
constexpr int kMinimumClientWidth = 1024;
constexpr int kMinimumClientHeight = 600;

void ApplyMinimumClientSize(HWND window, MINMAXINFO* info) {
  const UINT dpi = FlutterDesktopGetDpiForHWND(window);
  RECT frame = {0, 0, MulDiv(kMinimumClientWidth, dpi, 96),
                MulDiv(kMinimumClientHeight, dpi, 96)};
  if (!::AdjustWindowRectEx(
          &frame, static_cast<DWORD>(::GetWindowLongPtr(window, GWL_STYLE)),
          FALSE,
          static_cast<DWORD>(::GetWindowLongPtr(window, GWL_EXSTYLE)))) {
    return;
  }
  info->ptMinTrackSize.x = frame.right - frame.left;
  info->ptMinTrackSize.y = frame.bottom - frame.top;
}
int RectHeight(const RECT& rect) { return rect.bottom - rect.top; }
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  ConfigureWindowChannel();
  // EV 5: a pinned taskbar icon reopens the app through the launcher (distribution only).
  ApplyTaskbarRelaunch(GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RestoreFromScanDock();
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::ConfigureWindowChannel() {
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kWindowChannel,
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "dock") {
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!arguments) {
            result->Error("invalid_arguments", "dock requires arguments");
            return;
          }
          const auto item = arguments->find(flutter::EncodableValue("target_id"));
          if (item == arguments->end() ||
              !std::holds_alternative<std::string>(item->second)) {
            result->Error("invalid_target", "target_id is missing");
            return;
          }
          flutter::EncodableMap response;
          if (!DockBesideTarget(std::get<std::string>(item->second), &response)) {
            result->Error("dock_failed", "could not dock beside the game window");
            return;
          }
          result->Success(flutter::EncodableValue(response));
          return;
        }
        if (call.method_name() == "restore") {
          RestoreFromScanDock();
          result->Success();
          return;
        }
        if (call.method_name() == kAllowBackendForeground) {
          // A missing or non-integer pid stays 0 and is answered invalid_pid.
          int64_t pid = 0;
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (arguments) {
            const auto item = arguments->find(flutter::EncodableValue("pid"));
            if (item != arguments->end()) {
              // Not "small": <rpcndr.h> defines small as a macro for char.
              if (const auto* pid32 = std::get_if<int32_t>(&item->second)) {
                pid = *pid32;
              } else if (const auto* pid64 =
                             std::get_if<int64_t>(&item->second)) {
                pid = *pid64;
              }
            }
          }
          result->Success(AllowBackendForeground(pid));
          return;
        }
        if (call.method_name() == kForegroundOwner) {
          // IFG3: read-only; no AllowSetForegroundWindow, SetForegroundWindow
          // or window move.
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue(kForegroundOwner),
               flutter::EncodableValue(ForegroundOwnerCategory())},
          }));
          return;
        }
        result->NotImplemented();
      });
}

bool FlutterWindow::DockBesideTarget(const std::string& target_id,
                                     flutter::EncodableMap* result) {
  HWND target = nullptr;
  if (!ParseTargetHandle(target_id, &target)) return false;
  RestoreFromScanDock();

  HWND planner = GetHandle();
  RECT game{};
  planner_restore_placement_ = {sizeof(WINDOWPLACEMENT)};
  target_restore_placement_ = {sizeof(WINDOWPLACEMENT)};
  if (!planner ||
      !::GetWindowPlacement(planner, &planner_restore_placement_) ||
      !::GetWindowPlacement(target, &target_restore_placement_) ||
      !::GetWindowRect(target, &game)) {
    return false;
  }
  const HMONITOR monitor = ::MonitorFromWindow(target, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{sizeof(info)};
  if (!::GetMonitorInfo(monitor, &info)) return false;
  const RECT work = info.rcWork;

  const int game_width = RectWidth(game);
  const int game_height = RectHeight(game);
  const int panel_width = static_cast<int>(std::lround(game_height * 3.0 / 8.0));
  // R-56 (user 2026-11-28 17:30): scans run only in a 1280x720 game window, so the
  // dock never resizes the game. A shrunken game would be refused at scan start
  // (unsupported_scan_resolution). Without room for the game and the panel on this
  // monitor, docking fails and the scan goes on without the panel.
  const bool resized = false;
  if (game_width + panel_width > RectWidth(work) || game_height > RectHeight(work)) {
    return false;
  }

  int game_left = game.left;
  int game_top = std::clamp(game.top, work.top, work.bottom - game_height);
  bool place_right = work.right - (game_left + game_width) >= panel_width;
  if (!place_right && game_left - work.left < panel_width) {
    // Move both windows as one group. Position only: the game keeps its size, so
    // ratio-based game input remains valid.
    game_left = work.left;
    place_right = true;
  }
  int panel_left = place_right ? game_left + game_width : game_left - panel_width;
  if (panel_left < work.left || panel_left + panel_width > work.right) return false;

  // A maximized window ignores or later overwrites normal-position geometry.
  // Restore both windows before sizing them, then make the game foreground only
  // after the dock has reached its final 3:8 bounds.
  dock_target_ = target;
  scan_docked_ = true;
  ::ShowWindow(target, SW_RESTORE);
  ::ShowWindow(planner, SW_RESTORE);
  if (!::SetWindowPos(target, nullptr, game_left, game_top, game_width,
                      game_height, SWP_NOZORDER | SWP_NOOWNERZORDER)) {
    RestoreFromScanDock();
    return false;
  }
  if (!::SetWindowPos(planner, HWND_TOPMOST, panel_left, game_top, panel_width,
                      game_height, SWP_NOACTIVATE | SWP_SHOWWINDOW)) {
    RestoreFromScanDock();
    return false;
  }
  ::SetForegroundWindow(target);

  result->insert({flutter::EncodableValue("side"),
                  flutter::EncodableValue(place_right ? "right" : "left")});
  result->insert({flutter::EncodableValue("width"),
                  flutter::EncodableValue(panel_width)});
  result->insert({flutter::EncodableValue("height"),
                  flutter::EncodableValue(game_height)});
  result->insert({flutter::EncodableValue("game_resized"),
                  flutter::EncodableValue(resized)});
  return true;
}

void FlutterWindow::RestoreFromScanDock() {
  if (!scan_docked_) return;
  HWND planner = GetHandle();
  if (dock_target_ && ::IsWindow(dock_target_)) {
    ::SetWindowPlacement(dock_target_, &target_restore_placement_);
  }
  if (planner) {
    ::SetWindowPos(planner, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    ::SetWindowPlacement(planner, &planner_restore_placement_);
    ::SetForegroundWindow(planner);
  }
  dock_target_ = nullptr;
  scan_docked_ = false;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_GETMINMAXINFO:
      // R-105 B-1 (CM 12-04 14:00): the app is drawn for at least 1024x600 logical pixels (a 1366x768 screen at 100%
      // still fits). Not while docked beside the game: that panel is narrower on purpose.
      if (dock_target_ == nullptr) {
        ApplyMinimumClientSize(hwnd, reinterpret_cast<MINMAXINFO*>(lparam));
      }
      break;
    case WM_DESTROY:
      // EV 5: window properties go before the window does (the handle is still valid here).
      ClearTaskbarRelaunch(hwnd);
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
