#include "taskbar_relaunch.h"

#include <objbase.h>
#include <propsys.h>
#include <shellapi.h>

#include <cstring>
#include <cwctype>

namespace {

// propkey.h values, spelled out so no extra library is linked for them.
constexpr GUID kAppUserModel = {
    0x9F4C2855, 0x9F79, 0x4B39, {0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3}};
const PROPERTYKEY kAppUserModelId = {kAppUserModel, 5};
const PROPERTYKEY kRelaunchCommand = {kAppUserModel, 2};
const PROPERTYKEY kRelaunchIconResource = {kAppUserModel, 3};
const PROPERTYKEY kRelaunchDisplayName = {kAppUserModel, 4};

constexpr wchar_t kAppUserModelIdValue[] = L"PlanAofPlana.BAPlannerV7";
constexpr wchar_t kDisplayName[] = L"Plan A of Plana";
constexpr wchar_t kLauncherName[] = L"BA Planner v7.exe";

bool FileExists(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring Parent(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? std::wstring() : path.substr(0, slash);
}

std::wstring Name(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

bool SetText(IPropertyStore* store, const PROPERTYKEY& key,
             const std::wstring& value) {
  PROPVARIANT variant;
  ::PropVariantInit(&variant);
  const size_t bytes = (value.size() + 1) * sizeof(wchar_t);
  variant.pwszVal = static_cast<wchar_t*>(::CoTaskMemAlloc(bytes));
  if (variant.pwszVal == nullptr) return false;
  std::memcpy(variant.pwszVal, value.c_str(), bytes);
  variant.vt = VT_LPWSTR;
  const HRESULT result = store->SetValue(key, variant);
  ::PropVariantClear(&variant);
  return SUCCEEDED(result);
}

void Clear(IPropertyStore* store, const PROPERTYKEY& key) {
  PROPVARIANT empty;
  ::PropVariantInit(&empty);
  store->SetValue(key, empty);
}

std::wstring ModulePath() {
  std::wstring buffer(MAX_PATH, L'\0');
  for (;;) {
    const DWORD length = ::GetModuleFileNameW(
        nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (length == 0) return std::wstring();
    if (length < buffer.size()) {
      buffer.resize(length);
      return buffer;
    }
    buffer.resize(buffer.size() * 2);
  }
}

}  // namespace

std::optional<std::wstring> DistributionLauncherPath(
    const std::wstring& app_executable) {
  const std::wstring app_directory = Parent(app_executable);
  std::wstring folder = Name(app_directory);
  for (auto& character : folder) {
    character = static_cast<wchar_t>(std::towlower(character));
  }
  if (folder != L"app") return std::nullopt;
  const std::wstring root = Parent(app_directory);
  if (root.empty()) return std::nullopt;
  const std::wstring launcher = root + L"\\" + kLauncherName;
  if (!FileExists(root + L"\\release-manifest.json") || !FileExists(launcher)) {
    return std::nullopt;
  }
  return launcher;
}

void ApplyTaskbarRelaunch(HWND window) {
  const std::wstring app_executable = ModulePath();
  const auto launcher = DistributionLauncherPath(app_executable);
  if (!launcher) return;
  IPropertyStore* store = nullptr;
  if (FAILED(::SHGetPropertyStoreForWindow(window, IID_PPV_ARGS(&store)))) {
    return;
  }
  // The relaunch properties are only read together with an AppUserModelID; it is set last.
  const bool relaunch =
      SetText(store, kRelaunchCommand, L"\"" + *launcher + L"\"") &&
      SetText(store, kRelaunchDisplayName, kDisplayName) &&
      SetText(store, kRelaunchIconResource, app_executable + L",0");
  if (relaunch) SetText(store, kAppUserModelId, kAppUserModelIdValue);
  store->Release();
}

void ClearTaskbarRelaunch(HWND window) {
  if (!DistributionLauncherPath(ModulePath())) return;
  IPropertyStore* store = nullptr;
  if (FAILED(::SHGetPropertyStoreForWindow(window, IID_PPV_ARGS(&store)))) {
    return;
  }
  Clear(store, kAppUserModelId);
  Clear(store, kRelaunchCommand);
  Clear(store, kRelaunchDisplayName);
  Clear(store, kRelaunchIconResource);
  store->Release();
}
