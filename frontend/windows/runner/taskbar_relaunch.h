#ifndef RUNNER_TASKBAR_RELAUNCH_H_
#define RUNNER_TASKBAR_RELAUNCH_H_

#include <windows.h>

#include <optional>
#include <string>

// EV 5 (CM 2026-12-04 14:00): in a distribution (<root>\app\ba_planner_v7.exe beside <root>\release-manifest.json and
// <root>\BA Planner v7.exe) the window tells the taskbar to reopen the app through the launcher, so a pinned icon
// still checks for updates and finishes an interrupted one. Returns the launcher path, or nothing outside one.
std::optional<std::wstring> DistributionLauncherPath(const std::wstring& app_executable);

// Sets the window's AppUserModelID and relaunch command (launcher) when this is a distribution. No-op otherwise.
void ApplyTaskbarRelaunch(HWND window);

// Window properties must be removed before the window is destroyed.
void ClearTaskbarRelaunch(HWND window);

#endif  // RUNNER_TASKBAR_RELAUNCH_H_
