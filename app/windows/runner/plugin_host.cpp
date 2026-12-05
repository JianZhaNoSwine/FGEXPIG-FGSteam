#include "plugin_host.h"

#include <shellapi.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <vector>

namespace {

const wchar_t kCursorKey[] = L"Control Panel\\Cursors";
const wchar_t kSchemesKey[] = L"Control Panel\\Cursors\\Schemes";
const wchar_t kCursorBaseSize[] = L"CursorBaseSize";
const DWORD kSetCursorBaseSize = 0x2029;
const DWORD kSetCursors = 0x0057;
const wchar_t kLiveTipClass[] = L"FGSteamLiveTipLayer";
const wchar_t kEditorHostClass[] = L"FGSteamLiveTipEditorHost";
// Near-black color key: the edit background is transparent, while pure black
// text stays visible because it is not the key color.
const COLORREF kEditorKey = RGB(1, 1, 1);

// Windows cursor roles, in the order its scheme string expects.
const wchar_t* kRoles[] = {
    L"Arrow",     L"Help",     L"AppStarting", L"Wait",
    L"crosshair", L"IBeam",    L"NWPen",       L"No",
    L"SizeNS",    L"SizeWE",   L"SizeNWSE",    L"SizeNESW",
    L"SizeAll",   L"UpArrow",  L"Hand",        L"Pin",
    L"Person",
};
const size_t kRoleCount = sizeof(kRoles) / sizeof(kRoles[0]);

LiveTipOverlay* g_overlay = nullptr;

struct WindowState {
  int64_t id = 0;
  bool draggable = false;
  bool editing = false;
  DWORD text_color = 0x00FFFFFF;  // 0x00RRGGBB, same as LiveTipPrompt.
};
std::map<HWND, WindowState> g_windows;

struct EditorState {
  int64_t id = 0;
  HWND layer = nullptr;
  HWND host = nullptr;
  HWND edit = nullptr;
  HFONT font = nullptr;
  LONG_PTR original_edit_proc = 0;
};
std::map<HWND, EditorState> g_editors;
HWND g_active_editor = nullptr;
bool g_ending_edit = false;

// Defined below, next to RenderLayer.
std::wstring NormalizeNewlines(std::wstring text);

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return L"";
  const int size = MultiByteToWideChar(
      CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return L"";
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), result.data(), size);
  return result;
}

std::string WideToUtf8(const std::wstring& value) {
  if (value.empty()) return "";
  const int size = WideCharToMultiByte(CP_UTF8, 0, value.data(),
                                       static_cast<int>(value.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) return "";
  std::string result(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), result.data(), size,
                      nullptr, nullptr);
  return result;
}

std::wstring AppDataRoot() {
  wchar_t app_data[MAX_PATH] = {0};
  const DWORD size = GetEnvironmentVariableW(L"APPDATA", app_data, MAX_PATH);
  if (size == 0 || size >= MAX_PATH) return L"";
  return std::wstring(app_data) + L"\\FGSteam";
}

// Every file produced by the 猪标 plugin lives inside its own plugin folder;
// the FGSteam cache root must stay free of plugin files and folders.
std::wstring CursorPluginRoot() {
  return AppDataRoot() + L"\\plugins\\zhubiao";
}
std::wstring BackupPath() { return CursorPluginRoot() + L"\\cursor-backup.txt"; }
std::wstring ActivePath() { return CursorPluginRoot() + L"\\cursor-active.txt"; }
std::wstring ManagedRoot() {
  return CursorPluginRoot() + L"\\cursor-schemes";
}

std::wstring BaseName(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

bool EnsureDirectory(const std::wstring& path) {
  if (path.empty()) return false;
  if (GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES) return true;
  const size_t slash = path.find_last_of(L"\\/");
  if (slash != std::wstring::npos && slash > 0) {
    if (!EnsureDirectory(path.substr(0, slash))) return false;
  }
  return CreateDirectoryW(path.c_str(), nullptr) != 0 ||
         GetLastError() == ERROR_ALREADY_EXISTS;
}

bool WriteTextFile(const std::wstring& path, const std::string& text) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos ||
      !EnsureDirectory(path.substr(0, slash))) {
    return false;
  }
  std::ofstream file(WideToUtf8(path).c_str(), std::ios::binary);
  if (!file) return false;
  file.write(text.data(), static_cast<std::streamsize>(text.size()));
  return file.good();
}

std::string ReadTextFile(const std::wstring& path) {
  std::ifstream file(WideToUtf8(path).c_str(), std::ios::binary);
  if (!file) return "";
  return std::string(std::istreambuf_iterator<char>(file),
                     std::istreambuf_iterator<char>());
}

bool RemoveTree(const std::wstring& path) {
  if (path.empty() || GetFileAttributesW(path.c_str()) ==
                          INVALID_FILE_ATTRIBUTES) {
    return true;
  }
  std::wstring list = path + L"\\*";
  WIN32_FIND_DATAW find = {};
  HANDLE handle = FindFirstFileW(list.c_str(), &find);
  if (handle != INVALID_HANDLE_VALUE) {
    do {
      const std::wstring name(find.cFileName);
      if (name == L"." || name == L"..") continue;
      const std::wstring child = path + L"\\" + name;
      if (find.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
        RemoveTree(child);
      } else {
        DeleteFileW(child.c_str());
      }
    } while (FindNextFileW(handle, &find));
    FindClose(handle);
  }
  return RemoveDirectoryW(path.c_str()) != 0;
}

// ---- Minimal JSON string/object reader for plugin.json --------------------

void SkipSpace(const std::wstring& text, size_t& pos) {
  while (pos < text.size() &&
         (text[pos] == L' ' || text[pos] == L'\t' || text[pos] == L'\r' ||
          text[pos] == L'\n')) {
    ++pos;
  }
}

int HexDigit(wchar_t ch) {
  if (ch >= L'0' && ch <= L'9') return ch - L'0';
  if (ch >= L'a' && ch <= L'f') return ch - L'a' + 10;
  if (ch >= L'A' && ch <= L'F') return ch - L'A' + 10;
  return -1;
}

bool ParseJsonString(const std::wstring& text, size_t& pos,
                     std::wstring& out) {
  SkipSpace(text, pos);
  if (pos >= text.size() || text[pos] != L'"') return false;
  ++pos;
  out.clear();
  while (pos < text.size() && text[pos] != L'"') {
    wchar_t ch = text[pos++];
    if (ch != L'\\') {
      out.push_back(ch);
      continue;
    }
    if (pos >= text.size()) return false;
    ch = text[pos++];
    switch (ch) {
      case L'"': out.push_back(L'"'); break;
      case L'\\': out.push_back(L'\\'); break;
      case L'/': out.push_back(L'/'); break;
      case L'b': out.push_back(L'\b'); break;
      case L'f': out.push_back(L'\f'); break;
      case L'n': out.push_back(L'\n'); break;
      case L'r': out.push_back(L'\r'); break;
      case L't': out.push_back(L'\t'); break;
      case L'u': {
        if (pos + 4 > text.size()) return false;
        int code = 0;
        for (int i = 0; i < 4; ++i) {
          const int digit = HexDigit(text[pos + i]);
          if (digit < 0) return false;
          code = code * 16 + digit;
        }
        pos += 4;
        out.push_back(static_cast<wchar_t>(code));
        break;
      }
      default: out.push_back(ch); break;
    }
  }
  if (pos >= text.size() || text[pos] != L'"') return false;
  ++pos;
  return true;
}

bool JsonValueForKey(const std::wstring& text, const std::wstring& key,
                     std::wstring& out, size_t from = 0) {
  const std::wstring needle = L"\"" + key + L"\"";
  const size_t found = text.find(needle, from);
  if (found == std::wstring::npos) return false;
  size_t pos = found + needle.size();
  SkipSpace(text, pos);
  if (pos >= text.size() || text[pos] != L':') return false;
  ++pos;
  return ParseJsonString(text, pos, out);
}

bool ParseCursorFiles(const std::wstring& json,
                      std::map<std::wstring, std::wstring>& files) {
  const size_t cursor = json.find(L"\"cursor\"");
  if (cursor == std::wstring::npos) return false;
  const size_t files_key = json.find(L"\"files\"", cursor);
  if (files_key == std::wstring::npos) return false;
  size_t pos = json.find(L'{', files_key);
  if (pos == std::wstring::npos) return false;
  ++pos;
  while (pos < json.size()) {
    SkipSpace(json, pos);
    if (pos < json.size() && json[pos] == L'}') return true;
    std::wstring key;
    if (!ParseJsonString(json, pos, key)) return false;
    SkipSpace(json, pos);
    if (pos >= json.size() || json[pos] != L':') return false;
    ++pos;
    std::wstring value;
    if (!ParseJsonString(json, pos, value)) return false;
    files[key] = value;
    SkipSpace(json, pos);
    if (pos < json.size() && json[pos] == L',') ++pos;
  }
  return false;
}

// ---- Registry helpers ------------------------------------------------------

bool RegReadString(HKEY hive, const std::wstring& sub_key,
                   const std::wstring& name, DWORD& type,
                   std::wstring& value) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(hive, sub_key.c_str(), 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD size = 0;
  const LPCWSTR value_name = name.empty() ? nullptr : name.c_str();
  const LONG status = RegQueryValueExW(key, value_name, nullptr, &type, nullptr,
                                       &size);
  if (status != ERROR_SUCCESS || size == 0) {
    RegCloseKey(key);
    return false;
  }
  std::vector<unsigned char> buffer(size + 2, 0);
  const LONG read = RegQueryValueExW(key, value_name, nullptr, &type,
                                     buffer.data(), &size);
  RegCloseKey(key);
  if (read != ERROR_SUCCESS) return false;
  value.assign(reinterpret_cast<const wchar_t*>(buffer.data()),
               size / sizeof(wchar_t));
  if (!value.empty() && value.back() == L'\0') value.pop_back();
  return true;
}

bool RegWriteString(HKEY hive, const std::wstring& sub_key,
                    const std::wstring& name, const std::wstring& value,
                    DWORD type = REG_EXPAND_SZ) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(hive, sub_key.c_str(), 0, nullptr, 0, KEY_WRITE, nullptr,
                      &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  const std::wstring data = value + L'\0';
  const LONG status = RegSetValueExW(
      key, name.empty() ? nullptr : name.c_str(), 0, type,
      reinterpret_cast<const BYTE*>(data.data()),
      static_cast<DWORD>(data.size() * sizeof(wchar_t)));
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

void RegDeleteValueSafe(HKEY hive, const std::wstring& sub_key,
                        const std::wstring& name) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(hive, sub_key.c_str(), 0, KEY_WRITE, &key) !=
      ERROR_SUCCESS) {
    return;
  }
  RegDeleteValueW(key, name.empty() ? nullptr : name.c_str());
  RegCloseKey(key);
}

bool RegReadDword(HKEY hive, const std::wstring& sub_key,
                  const std::wstring& name, DWORD& value) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(hive, sub_key.c_str(), 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = sizeof(value);
  const LONG status = RegQueryValueExW(key, name.c_str(), nullptr, &type,
                                       reinterpret_cast<BYTE*>(&value), &size);
  RegCloseKey(key);
  return status == ERROR_SUCCESS && type == REG_DWORD && size == sizeof(value);
}

bool RegWriteDword(HKEY hive, const std::wstring& sub_key,
                   const std::wstring& name, DWORD value) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(hive, sub_key.c_str(), 0, nullptr, 0, KEY_WRITE, nullptr,
                      &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  const LONG status = RegSetValueExW(
      key, name.c_str(), 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value),
      sizeof(value));
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

void RefreshCursors() {
  SystemParametersInfoW(kSetCursors, 0, nullptr, SPIF_SENDCHANGE);
  SystemParametersInfoW(kSetCursors, 0, nullptr, 0);
}

// Stock files shipped by Windows 10/11, in kRoles order. Some roles have a
// renamed file or an animated fallback; the second entry is used when the
// first one is not installed.
const wchar_t* kStockCursorFiles[kRoleCount][2] = {
    {L"arrow_m.cur", nullptr},      {L"help_m.cur", nullptr},
    {L"aero_working.ani", L"busy_m.cur"},
    {L"wait_m.cur", nullptr},       {L"cross_m.cur", nullptr},
    {L"beam_m.cur", nullptr},       {L"pen_m.cur", nullptr},
    {L"no_m.cur", nullptr},         {L"size1_m.cur", nullptr},
    {L"size2_m.cur", nullptr},      {L"size3_m.cur", nullptr},
    {L"size4_m.cur", nullptr},      {L"move_m.cur", nullptr},
    {L"up_m.cur", nullptr},         {L"aero_link.cur", nullptr},
    {L"pin_m.cur", nullptr},        {L"person_m.cur", nullptr},
};

std::wstring ExpandPath(const std::wstring& value) {
  const DWORD size = ExpandEnvironmentStringsW(value.c_str(), nullptr, 0);
  if (size == 0) return value;
  std::vector<wchar_t> buffer(size, L'\0');
  ExpandEnvironmentStringsW(value.c_str(), buffer.data(), size);
  return std::wstring(buffer.data());
}

// Any string value under the cursor key pointing into our managed tree means
// at least one role is still ours, including non-standard roles left by older
// versions. The registry, not the marker file, drives the header button.
bool ManagedCursorValuePresent() {
  const std::wstring managed = ManagedRoot();
  if (managed.empty()) return false;
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kCursorKey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  bool found = false;
  DWORD count = 0;
  RegQueryInfoKeyW(key, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr,
                   &count, nullptr, nullptr, nullptr, nullptr);
  for (DWORD i = 0; i < count && !found; ++i) {
    wchar_t name[256] = {0};
    DWORD name_size = sizeof(name) / sizeof(name[0]);
    DWORD type = 0;
    std::vector<unsigned char> data(2048);
    DWORD data_size = static_cast<DWORD>(data.size());
    if (RegEnumValueW(key, i, name, &name_size, nullptr, &type, data.data(),
                      &data_size) != ERROR_SUCCESS) {
      continue;
    }
    if (type != REG_SZ && type != REG_EXPAND_SZ) continue;
    data.resize(data_size);
    std::wstring value(reinterpret_cast<const wchar_t*>(data.data()),
                       data_size / sizeof(wchar_t));
    if (!value.empty() && value.back() == L'\0') value.pop_back();
    if (value.rfind(managed, 0) == 0) found = true;
  }
  RegCloseKey(key);
  return found;
}

bool IsManagedCursorActive() { return ManagedCursorValuePresent(); }

// ---- Cursor backup file ----------------------------------------------------

struct BackupEntry {
  std::wstring name;
  DWORD type = REG_SZ;
  std::wstring value;
};

std::vector<BackupEntry> ReadBackup() {
  std::vector<BackupEntry> entries;
  std::istringstream stream(ReadTextFile(BackupPath()));
  std::string line;
  while (std::getline(stream, line)) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (true) {
      const size_t tab = line.find('\t', start);
      parts.push_back(line.substr(start, tab == std::string::npos
                                            ? std::string::npos
                                            : tab - start));
      if (tab == std::string::npos) break;
      start = tab + 1;
    }
    if (parts.size() < 3) continue;
    BackupEntry entry;
    entry.type = static_cast<DWORD>(std::strtoul(parts[0].c_str(), nullptr, 10));
    entry.name = Utf8ToWide(parts[1]);
    entry.value = Utf8ToWide(parts[2]);
    entries.push_back(entry);
  }
  return entries;
}

bool WriteBackup(const std::vector<BackupEntry>& entries) {
  std::string text;
  for (const auto& entry : entries) {
    text += std::to_string(entry.type) + "\t" + WideToUtf8(entry.name) + "\t" +
            WideToUtf8(entry.value) + "\n";
  }
  return WriteTextFile(BackupPath(), text);
}

void RestoreBackup(const std::vector<BackupEntry>& entries) {
  const std::wstring schemes_prefix = std::wstring(kSchemesKey) + L"\\";
  for (const auto& entry : entries) {
    if (entry.name == kCursorBaseSize) {
      const DWORD value = static_cast<DWORD>(std::strtoul(
          WideToUtf8(entry.value).c_str(), nullptr, 10));
      RegWriteDword(HKEY_CURRENT_USER, kCursorKey, entry.name, value);
    } else if (entry.name.rfind(schemes_prefix, 0) == 0) {
      const std::wstring scheme = entry.name.substr(schemes_prefix.size());
      if (entry.value.empty()) {
        RegDeleteValueSafe(HKEY_CURRENT_USER, kSchemesKey, scheme);
      } else {
        RegWriteString(HKEY_CURRENT_USER, kSchemesKey, scheme, entry.value,
                       entry.type == 0 ? REG_SZ : entry.type);
      }
    } else if (entry.value.empty()) {
      RegDeleteValueSafe(HKEY_CURRENT_USER, kCursorKey, entry.name);
    } else {
      RegWriteString(HKEY_CURRENT_USER, kCursorKey, entry.name, entry.value,
                     entry.type == 0 ? REG_SZ : entry.type);
    }
  }
  RefreshCursors();
}

bool BackupLooksCustom(const std::vector<BackupEntry>& entries) {
  const std::wstring managed = ManagedRoot();
  if (managed.empty()) return false;
  for (const auto& entry : entries) {
    if (entry.value.rfind(managed, 0) == 0) return true;
  }
  return false;
}

// Delete every string value that points into our managed tree, including
// non-standard roles such as precisionhair written by older versions.
void RemoveManagedValues(HKEY hive, const std::wstring& sub_key) {
  const std::wstring managed = ManagedRoot();
  if (managed.empty()) return;
  HKEY key = nullptr;
  if (RegOpenKeyExW(hive, sub_key.c_str(), 0, KEY_READ | KEY_WRITE,
                    &key) != ERROR_SUCCESS) {
    return;
  }
  DWORD count = 0;
  RegQueryInfoKeyW(key, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr,
                   &count, nullptr, nullptr, nullptr, nullptr);
  for (DWORD i = count; i-- > 0;) {
    wchar_t name[256] = {0};
    DWORD name_size = sizeof(name) / sizeof(name[0]);
    DWORD type = 0;
    std::vector<unsigned char> data(2048);
    DWORD data_size = static_cast<DWORD>(data.size());
    if (RegEnumValueW(key, i, name, &name_size, nullptr, &type, data.data(),
                      &data_size) != ERROR_SUCCESS) {
      continue;
    }
    if (type != REG_SZ && type != REG_EXPAND_SZ) continue;
    data.resize(data_size);
    std::wstring value(reinterpret_cast<const wchar_t*>(data.data()),
                       data_size / sizeof(wchar_t));
    if (!value.empty() && value.back() == L'\0') value.pop_back();
    if (value.rfind(managed, 0) == 0) RegDeleteValueW(key, name);
  }
  RegCloseKey(key);
}

void RemoveManagedCursorValues() {
  RemoveManagedValues(HKEY_CURRENT_USER, kCursorKey);
}

// Older versions left their scheme entries in the Schemes subkey even when
// the marker files were gone. They keep showing up in Windows' scheme list
// and must be removed for a real "back to system default" restore.
void RemoveManagedSchemeValues() {
  RemoveManagedValues(HKEY_CURRENT_USER, kSchemesKey);
}

std::vector<BackupEntry> StockBackup() {
  std::vector<BackupEntry> entries;
  entries.push_back({L"", REG_SZ, L"Windows Default"});
  for (size_t i = 0; i < kRoleCount; ++i) {
    for (size_t j = 0; j < 2 && kStockCursorFiles[i][j] != nullptr; ++j) {
      const std::wstring path = std::wstring(L"%SystemRoot%\\Cursors\\") +
                                kStockCursorFiles[i][j];
      if (GetFileAttributesW(ExpandPath(path).c_str()) !=
          INVALID_FILE_ATTRIBUTES) {
        entries.push_back({kRoles[i], REG_EXPAND_SZ, path});
        break;
      }
    }
  }
  return entries;
}

// Fallback for a missing or unusable backup: put the stock Windows scheme
// back and drop the cursor-size override written by the plugin.
void RestoreStockCursor() {
  RemoveManagedCursorValues();
  RemoveManagedSchemeValues();
  for (size_t i = 0; i < kRoleCount; ++i) {
    RegDeleteValueSafe(HKEY_CURRENT_USER, kCursorKey, kRoles[i]);
  }
  RestoreBackup(StockBackup());
  RegDeleteValueSafe(HKEY_CURRENT_USER, kCursorKey, kCursorBaseSize);
  RefreshCursors();
}

std::vector<std::wstring> ActiveInfo() {
  std::vector<std::wstring> lines;
  std::istringstream stream(ReadTextFile(ActivePath()));
  std::string line;
  while (std::getline(stream, line)) lines.push_back(Utf8ToWide(line));
  return lines;
}

int QuantizeSize(int size) {
  int value = std::clamp(size, 32, 256);
  const int level = (value - 32 + 8) / 16;
  return 32 + std::min(level, 14) * 16;
}

void WriteCursorBaseSize(int size) {
  // The private system action persists and broadcasts the value; the
  // explicit registry write keeps the Windows settings UI in sync.
  SystemParametersInfoW(
      kSetCursorBaseSize, 0,
      reinterpret_cast<PVOID>(static_cast<uintptr_t>(size)),
      SPIF_UPDATEINIFILE | SPIF_SENDCHANGE);
  RegWriteDword(HKEY_CURRENT_USER, kCursorKey, kCursorBaseSize, size);
}

// ---- Physical cursor scaling ---------------------------------------------
//
// CursorBaseSize only resizes system cursors that ship with several embedded
// bitmap sizes. The plugin .ani files hold a single size (72 or 180 px), so
// the slider used to change the registry but never the visible pointer.
// Resample every animation frame to the requested size and repoint the
// active scheme at the rebuilt files.

uint16_t ReadU16(const std::vector<unsigned char>& data, size_t offset) {
  return static_cast<uint16_t>(data[offset] |
                               (static_cast<uint16_t>(data[offset + 1]) << 8));
}

uint32_t ReadU32(const std::vector<unsigned char>& data, size_t offset) {
  return static_cast<uint32_t>(data[offset]) |
         (static_cast<uint32_t>(data[offset + 1]) << 8) |
         (static_cast<uint32_t>(data[offset + 2]) << 16) |
         (static_cast<uint32_t>(data[offset + 3]) << 24);
}

int32_t ReadI32(const std::vector<unsigned char>& data, size_t offset) {
  return static_cast<int32_t>(ReadU32(data, offset));
}

void WriteU16(std::vector<unsigned char>& data, size_t offset,
              uint16_t value) {
  data[offset] = static_cast<unsigned char>(value & 0xFF);
  data[offset + 1] = static_cast<unsigned char>((value >> 8) & 0xFF);
}

void WriteU32(std::vector<unsigned char>& data, size_t offset,
              uint32_t value) {
  for (int i = 0; i < 4; ++i) {
    data[offset + static_cast<size_t>(i)] =
        static_cast<unsigned char>((value >> (i * 8)) & 0xFF);
  }
}

void AppendU32(std::vector<unsigned char>& data, uint32_t value) {
  for (int i = 0; i < 4; ++i) {
    data.push_back(static_cast<unsigned char>((value >> (i * 8)) & 0xFF));
  }
}

struct RiffChunk {
  std::string id;
  std::vector<unsigned char> data;
};

bool ParseRiffChunks(const std::vector<unsigned char>& bytes, size_t start,
                     size_t end, std::vector<RiffChunk>& chunks) {
  size_t pos = start;
  while (pos + 8 <= end && pos + 8 <= bytes.size()) {
    const uint32_t size = ReadU32(bytes, pos + 4);
    if (pos + 8 + static_cast<size_t>(size) > end) return false;
    RiffChunk chunk;
    chunk.id.assign(reinterpret_cast<const char*>(bytes.data() + pos), 4);
    chunk.data.assign(bytes.begin() + static_cast<ptrdiff_t>(pos + 8),
                      bytes.begin() + static_cast<ptrdiff_t>(pos + 8 + size));
    chunks.push_back(std::move(chunk));
    pos += 8 + static_cast<size_t>(size) + (size & 1);
  }
  return true;
}

void AppendRiffData(std::vector<unsigned char>& out,
                    const RiffChunk& chunk) {
  for (char ch : chunk.id) out.push_back(static_cast<unsigned char>(ch));
  AppendU32(out, static_cast<uint32_t>(chunk.data.size()));
  out.insert(out.end(), chunk.data.begin(), chunk.data.end());
  if (chunk.data.size() & 1) out.push_back(0);
}

// One "icon" chunk is a complete CUR file: ICONDIR(6) + ICONDIRENTRY(16) +
// BITMAPINFOHEADER + XOR bitmap + AND mask. Only a single 32-bpp
// uncompressed frame is resampled; anything else is copied verbatim.
std::vector<unsigned char> ScaleIconChunk(
    const std::vector<unsigned char>& src, int target) {
  if (src.size() < 22 || ReadU16(src, 4) != 1) return src;
  const size_t bih = ReadU32(src, 18);
  if (bih + 40 > src.size()) return src;
  const uint32_t header_size = ReadU32(src, bih);
  const int width = ReadI32(src, bih + 4);
  const int doubled = ReadI32(src, bih + 8);
  if (header_size < 40 || width <= 0 || width > 1024 || doubled <= 0) {
    return src;
  }
  const int height = doubled / 2;
  if (height <= 0 || height > 1024) return src;
  if (ReadU16(src, bih + 14) != 32 || ReadU32(src, bih + 16) != 0) {
    return src;
  }
  const uint32_t used = ReadU32(src, bih + 32);
  const size_t palette = used == 0 ? 0 : static_cast<size_t>(used) * 4;
  const size_t xor_start = bih + header_size + palette;
  const size_t xor_len = static_cast<size_t>(width) * height * 4;
  const int and_stride = ((width + 31) / 32) * 4;
  const size_t and_len = static_cast<size_t>(and_stride) * height;
  const size_t old_and_start = xor_start + xor_len;
  if (old_and_start + and_len > src.size()) return src;
  if (width == target && height == target) return src;

  const int t = target;
  const int new_stride = ((t + 31) / 32) * 4;
  const size_t new_xor_len = static_cast<size_t>(t) * t * 4;
  const size_t new_and_len = static_cast<size_t>(new_stride) * t;
  const size_t new_and_start = xor_start + new_xor_len;
  std::vector<unsigned char> out(src.begin(),
                                 src.begin() + static_cast<ptrdiff_t>(xor_start));
  out.resize(new_and_start + new_and_len, 0);

  // Bilinear resample of the BGRA bitmap. Both source and destination store
  // rows bottom-up, so no vertical flip is needed.
  for (int y = 0; y < t; ++y) {
    const double sy = (y + 0.5) * height / t - 0.5;
    const int y0 = std::clamp(static_cast<int>(std::floor(sy)), 0, height - 1);
    const int y1 = std::min(y0 + 1, height - 1);
    const double fy = std::clamp(sy - y0, 0.0, 1.0);
    for (int x = 0; x < t; ++x) {
      const double sx = (x + 0.5) * width / t - 0.5;
      const int x0 = std::clamp(static_cast<int>(std::floor(sx)), 0, width - 1);
      const int x1 = std::min(x0 + 1, width - 1);
      const double fx = std::clamp(sx - x0, 0.0, 1.0);
      for (int c = 0; c < 4; ++c) {
        const double a = src[xor_start + (static_cast<size_t>(y0) * width + x0) * 4 + c];
        const double b = src[xor_start + (static_cast<size_t>(y0) * width + x1) * 4 + c];
        const double d = src[xor_start + (static_cast<size_t>(y1) * width + x0) * 4 + c];
        const double e = src[xor_start + (static_cast<size_t>(y1) * width + x1) * 4 + c];
        const double upper = a + (b - a) * fx;
        const double lower = d + (e - d) * fx;
        out[xor_start + (static_cast<size_t>(y) * t + x) * 4 + c] =
            static_cast<unsigned char>(
                std::lround(upper + (lower - upper) * fy));
      }
    }
  }

  // AND mask is 1-bpp, MSB first, with rows padded to a DWORD boundary.
  for (int y = 0; y < t; ++y) {
    const int sy = std::min(height - 1, y * height / t);
    for (int x = 0; x < t; ++x) {
      const int sx = std::min(width - 1, x * width / t);
      const int bit =
          (src[old_and_start + static_cast<size_t>(sy) * and_stride + sx / 8] >>
           (7 - (sx & 7))) & 1;
      if (bit != 0) {
        out[new_and_start + static_cast<size_t>(y) * new_stride + x / 8] |=
            static_cast<unsigned char>(1 << (7 - (x & 7)));
      }
    }
  }

  // ICONDIRENTRY: size bytes, scaled hotspot and new resource length.
  out[6] = t > 255 ? 0 : static_cast<unsigned char>(t);
  out[7] = out[6];
  WriteU16(out, 10,
           static_cast<uint16_t>(static_cast<int64_t>(ReadU16(src, 10)) * t /
                                 width));
  WriteU16(out, 12,
           static_cast<uint16_t>(static_cast<int64_t>(ReadU16(src, 12)) * t /
                                 height));
  WriteU32(out, 14,
           static_cast<uint32_t>(header_size + palette + new_xor_len +
                                 new_and_len));
  WriteU32(out, 18, 22);
  // BITMAPINFOHEADER: width, doubled height and image byte count.
  WriteU32(out, bih + 4, static_cast<uint32_t>(t));
  WriteU32(out, bih + 8, static_cast<uint32_t>(t * 2));
  WriteU32(out, bih + 20,
           static_cast<uint32_t>(new_xor_len + new_and_len));
  return out;
}

bool ScaleAniFile(const std::wstring& source, const std::wstring& destination,
                  int target) {
  const size_t slash = destination.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    if (!EnsureDirectory(destination.substr(0, slash))) return false;
  }
  std::ifstream in(WideToUtf8(source).c_str(), std::ios::binary);
  if (!in) return false;
  std::vector<unsigned char> bytes(
      (std::istreambuf_iterator<char>(in)),
      std::istreambuf_iterator<char>());
  const bool animated =
      bytes.size() >= 12 && bytes[0] == 'R' && bytes[1] == 'I' &&
      bytes[2] == 'F' && bytes[3] == 'F' && bytes[8] == 'A' &&
      bytes[9] == 'C' && bytes[10] == 'O' && bytes[11] == 'N';
  if (!animated) {
    return CopyFileW(source.c_str(), destination.c_str(), FALSE) != 0;
  }
  const size_t end = std::min<size_t>(bytes.size(), 8 + ReadU32(bytes, 4));
  std::vector<RiffChunk> chunks;
  if (!ParseRiffChunks(bytes, 12, end, chunks)) return false;

  const unsigned char header[] = {'R', 'I', 'F', 'F', 0, 0, 0, 0,
                                  'A', 'C', 'O', 'N'};
  std::vector<unsigned char> out(header, header + sizeof(header));
  for (RiffChunk& chunk : chunks) {
    if (chunk.id == "LIST" && chunk.data.size() >= 4 &&
        chunk.data[0] == 'f' && chunk.data[1] == 'r' &&
        chunk.data[2] == 'a' && chunk.data[3] == 'm') {
      std::vector<RiffChunk> frames;
      if (!ParseRiffChunks(chunk.data, 4, chunk.data.size(), frames)) {
        return false;
      }
      RiffChunk rebuilt;
      rebuilt.id = "LIST";
      rebuilt.data.assign(chunk.data.begin(), chunk.data.begin() + 4);
      for (RiffChunk& frame : frames) {
        if (frame.id == "icon") {
          frame.data = ScaleIconChunk(frame.data, target);
        }
        AppendRiffData(rebuilt.data, frame);
      }
      AppendRiffData(out, rebuilt);
    } else {
      AppendRiffData(out, chunk);
    }
  }
  WriteU32(out, 4, static_cast<uint32_t>(out.size() - 8));

  std::ofstream file(WideToUtf8(destination).c_str(), std::ios::binary);
  if (!file) return false;
  file.write(reinterpret_cast<const char*>(out.data()),
             static_cast<std::streamsize>(out.size()));
  return file.good();
}

// Rebuild the active custom scheme at the requested pixel size and reload
// Windows cursors. Generated files are cached per size under the managed
// scheme directory, so repeated slider moves do not rewrite them.
bool RebuildSizedScheme(const std::wstring& plugin_id,
                        const std::wstring& scheme_name, int size) {
  if (plugin_id.empty() || scheme_name.empty()) return false;
  const std::wstring plugin_dir =
      AppDataRoot() + L"\\plugins\\" + plugin_id;
  std::ifstream in(WideToUtf8(plugin_dir + L"\\plugin.json").c_str(),
                   std::ios::binary);
  if (!in) return false;
  const std::string raw((std::istreambuf_iterator<char>(in)),
                        std::istreambuf_iterator<char>());
  std::map<std::wstring, std::wstring> files;
  if (!ParseCursorFiles(Utf8ToWide(raw), files)) return false;

  const std::wstring sized = ManagedRoot() + L"\\" + plugin_id +
                             L"\\sized-" + std::to_wstring(size);
  std::vector<std::wstring> paths;
  for (size_t i = 0; i < kRoleCount; ++i) {
    auto found = files.find(kRoles[i]);
    if (found == files.end() || found->second.empty()) return false;
    std::wstring relative = found->second;
    std::replace(relative.begin(), relative.end(), L'/', L'\\');
    if (relative.find(L"..") != std::wstring::npos) return false;
    paths.push_back(sized + L"\\" + relative);
  }

  const std::wstring marker = sized + L"\\.ready";
  const bool cached =
      GetFileAttributesW(marker.c_str()) != INVALID_FILE_ATTRIBUTES;
  if (!cached) {
    for (size_t i = 0; i < kRoleCount; ++i) {
      auto found = files.find(kRoles[i]);
      std::wstring relative = found->second;
      std::replace(relative.begin(), relative.end(), L'/', L'\\');
      if (!ScaleAniFile(plugin_dir + L"\\" + relative, paths[i], size)) {
        return false;
      }
    }
    std::ofstream done(WideToUtf8(marker).c_str(), std::ios::binary);
    if (done) done << "ok";
  }

  for (size_t i = 0; i < kRoleCount; ++i) {
    RegWriteString(HKEY_CURRENT_USER, kCursorKey, kRoles[i], paths[i]);
  }
  std::wstring scheme_value;
  for (size_t i = 0; i < kRoleCount; ++i) {
    if (i != 0) scheme_value += L",";
    scheme_value += paths[i];
  }
  RegWriteString(HKEY_CURRENT_USER, kSchemesKey, scheme_name, scheme_value);
  RefreshCursors();
  return true;
}

// ---- Live-tip layered windows ---------------------------------------------

LRESULT CALLBACK LiveTipWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  auto it = g_windows.find(hwnd);
  if (it == g_windows.end()) {
    return DefWindowProc(hwnd, msg, wparam, lparam);
  }
  if (msg == WM_NCHITTEST) {
    // The in-place editor owns the client area while it is open.
    if (it->second.editing) return HTCLIENT;
    if (it->second.draggable) return HTCAPTION;
  }
  if (msg == WM_MOVE && g_overlay != nullptr) {
    RECT rect = {0};
    if (GetWindowRect(hwnd, &rect)) {
      g_overlay->RememberPosition(it->second.id, rect.left, rect.top);
    }
  }
  // Draggable layers report HTCAPTION from WM_NCHITTEST, so Windows turns a
  // double click into WM_NCLBUTTONDBLCLK instead of WM_LBUTTONDBLCLK. Handle
  // both or the native editor never opens while the tip can be dragged.
  if ((msg == WM_LBUTTONDBLCLK || msg == WM_NCLBUTTONDBLCLK) &&
      g_overlay != nullptr) {
    g_overlay->BeginEdit(it->second.id);
    return 0;
  }
  return DefWindowProc(hwnd, msg, wparam, lparam);
}

ATOM EnsureLiveTipClass() {
  static ATOM atom = 0;
  if (atom != 0) return atom;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_DBLCLKS;
  wc.lpfnWndProc = LiveTipWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = kLiveTipClass;
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  atom = RegisterClassExW(&wc);
  return atom;
}

// ---- In-place editor hosted by the tip layer itself -----------------------

// The saved card auto-sizes to its text: RenderLayer measures with the prompt
// font, word-wraps at 70% of the work area, then adds 12px of horizontal and
// 8px of vertical padding. A fixed-width editor therefore soft-wraps a line
// that fits on the saved card - the wrap is visual only and vanishes after
// saving. Measure with the very same rules here so the editor grows along
// with the text instead of inventing line breaks.
SIZE SuggestEditSize(HWND edit) {
  SIZE size = {0, 0};
  HFONT font = reinterpret_cast<HFONT>(
      SendMessageW(edit, WM_GETFONT, 0, 0));
  HDC dc = CreateCompatibleDC(nullptr);
  if (dc == nullptr) return size;
  // GetDC(edit) has the stock system font selected. Without the real prompt
  // font a 32px prompt is measured as ~16px and the editor never grows.
  HGDIOBJ old = font != nullptr ? SelectObject(dc, font) : nullptr;
  TEXTMETRICW metrics = {};
  const bool has_metrics = GetTextMetricsW(dc, &metrics) != FALSE;
  const int line_height = has_metrics
      ? std::max(8, static_cast<int>(metrics.tmHeight +
                                     metrics.tmExternalLeading))
      : 18;

  RECT work = {0};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int max_width =
      std::max(200, static_cast<int>((work.right - work.left) * 0.7));

  const int length = GetWindowTextLengthW(edit);
  std::wstring text(static_cast<size_t>(length) + 1, L'\0');
  if (length > 0) GetWindowTextW(edit, text.data(), length + 1);
  text.resize(static_cast<size_t>(length));
  if (text.empty()) text = L" ";
  text = NormalizeNewlines(text);

  // Width and wrapped height are measured exactly like RenderLayer measures
  // the saved card, so the editor and the card agree on where lines break.
  RECT measure = {0, 0, max_width, 0};
  DrawTextW(dc, text.c_str(), -1, &measure,
            DT_LEFT | DT_TOP | DT_NOPREFIX | DT_WORDBREAK | DT_CALCRECT);
  const int measured =
      static_cast<int>(measure.bottom - measure.top);

  // Count hard newlines only. EM_GETLINECOUNT also counts soft wraps at the
  // current (narrow) width, which would leave empty rows after widening.
  int hard_lines = 1;
  for (wchar_t ch : text) {
    if (ch == L'\n') ++hard_lines;
  }
  // The native Edit uses slightly taller line metrics than DrawText.
  const int by_lines = hard_lines * (line_height + 2);

  if (old != nullptr) SelectObject(dc, old);
  DeleteDC(dc);

  size.cx = std::max(16, static_cast<int>(measure.right) + 24);
  size.cy = std::max(16, std::max(measured, by_lines) + 16);
  return size;
}

LRESULT CALLBACK EditorEditProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  if (msg == WM_ERASEBKGND) {
    // The stock Edit class erases with COLOR_WINDOW (white). The color key is
    // applied to the whole redirected surface, including child controls, so
    // any non-key pixel the Edit paints shows up as an opaque white box.
    // Repaint the erase area with the key color instead.
    RECT rect = {0};
    GetClientRect(hwnd, &rect);
    static HBRUSH key_brush = CreateSolidBrush(kEditorKey);
    FillRect(reinterpret_cast<HDC>(wparam), &rect, key_brush);
    return TRUE;
  }
  if (msg == WM_KEYDOWN && !g_ending_edit) {
    for (const auto& entry : g_editors) {
      const EditorState& state = entry.second;
      if (state.edit != hwnd) continue;
      const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
      const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
      // Only a bare Enter finishes editing. Ctrl+Enter and Shift+Enter fall
      // through to the standard multiline edit control and insert a newline.
      if (wparam == VK_RETURN && !ctrl && !shift) {
        g_overlay->EndEdit(state.id, true);
        return 0;
      }
      if (wparam == VK_ESCAPE) {
        g_overlay->EndEdit(state.id, false);
        return 0;
      }
      break;
    }
  }
  const LONG_PTR original = GetWindowLongPtrW(hwnd, GWLP_USERDATA);
  return CallWindowProcW(reinterpret_cast<WNDPROC>(original), hwnd, msg, wparam,
                         lparam);
}

// The tip layer itself is drawn with UpdateLayeredWindow, which does not
// composite child controls. Host the native edit in a separate borderless,
// color-key layered window placed exactly over the tip: black pixels turn
// transparent, so only the edit text appears on top of the original card.
LRESULT CALLBACK EditorHostWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                   LPARAM lparam) {
  auto it = g_editors.find(hwnd);
  if (msg == WM_CTLCOLOREDIT) {
    HDC dc = reinterpret_cast<HDC>(wparam);
    DWORD color = 0x00FFFFFF;
    // The edit paints during CreateWindowExW, before the state is registered.
    // Always hand back the key brush so the first paint can never fall through
    // to the system's white COLOR_WINDOW brush.
    if (it != g_editors.end()) {
      auto layer = g_windows.find(it->second.layer);
      if (layer != g_windows.end()) color = layer->second.text_color;
    }
    // prompt.color / text_color is 0x00RRGGBB, while COLORREF is 0x00BBGGRR.
    COLORREF text = RGB((color >> 16) & 0xFF, (color >> 8) & 0xFF,
                        color & 0xFF);
    // A text color equal to the color key would be turned transparent.
    if (text == kEditorKey) text = RGB(2, 2, 2);
    SetTextColor(dc, text);
    // OPAQUE text needs an explicit SetBkColor. Without it GDI fills every
    // glyph cell with the DC's default white, so the editor looks like a
    // white rectangle even though the returned brush is the color key.
    SetBkColor(dc, kEditorKey);
    static HBRUSH key_brush = CreateSolidBrush(kEditorKey);
    SetBkMode(dc, OPAQUE);
    return reinterpret_cast<LRESULT>(key_brush);
  }
  if (msg == WM_ERASEBKGND) {
    RECT rect = {0};
    GetClientRect(hwnd, &rect);
    static HBRUSH key_brush = CreateSolidBrush(kEditorKey);
    FillRect(reinterpret_cast<HDC>(wparam), &rect, key_brush);
    return TRUE;
  }
  if (msg == WM_COMMAND && it != g_editors.end()) {
    const HWND edit = reinterpret_cast<HWND>(lparam);
    if (!g_ending_edit && HIWORD(wparam) == EN_KILLFOCUS &&
        edit == it->second.edit && g_overlay != nullptr) {
      g_overlay->EndEdit(it->second.id, true);
      return 0;
    }
    // Grow both dimensions as the text changes. Widening matters most: the
    // card will be wider after saving, so a fixed-width editor would show a
    // soft wrap that is not really in the text. Growing the height keeps real
    // Ctrl/Shift+Enter newlines visible instead of scrolling them away.
    if (HIWORD(wparam) == EN_CHANGE && edit == it->second.edit &&
        g_overlay != nullptr) {
      RECT rect = {0};
      if (GetWindowRect(hwnd, &rect)) {
        const int current_width =
            std::max(16, static_cast<int>(rect.right - rect.left));
        const int current_height =
            std::max(16, static_cast<int>(rect.bottom - rect.top));
        const SIZE needed = SuggestEditSize(edit);
        // Only grow. A transient measurement (IME composition, selection
        // changes) must never shrink the editor and hide the first lines.
        const int wanted_width = static_cast<int>(needed.cx);
        const int wanted_height = static_cast<int>(needed.cy);
        const int width = std::max(current_width, wanted_width);
        const int height = std::max(current_height, wanted_height);
        if (width > current_width || height > current_height) {
          g_overlay->ResizeEdit(it->second.id, width, height);
        }
      }
      return 0;
    }
  }
  if (msg == WM_NCHITTEST) return HTCLIENT;
  if (msg == WM_LBUTTONDOWN && it != g_editors.end()) {
    SetFocus(it->second.edit);
    return 0;
  }
  if (msg == WM_CLOSE && it != g_editors.end() && g_overlay != nullptr) {
    g_overlay->EndEdit(it->second.id, false);
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

ATOM EnsureEditorHostClass() {
  static ATOM atom = 0;
  if (atom != 0) return atom;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = EditorHostWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = kEditorHostClass;
  wc.hbrBackground = reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  atom = RegisterClassExW(&wc);
  return atom;
}

HFONT CreatePromptFont(const LiveTipPrompt& prompt) {
  LOGFONTW lf = {};
  lf.lfHeight = -std::max(8, prompt.size);
  lf.lfWeight = prompt.bold ? FW_BOLD : FW_NORMAL;
  lf.lfItalic = prompt.italic ? TRUE : FALSE;
  lf.lfUnderline = prompt.underline ? TRUE : FALSE;
  lf.lfStrikeOut = prompt.strike ? TRUE : FALSE;
  lf.lfQuality = CLEARTYPE_QUALITY;
  const std::wstring face =
      prompt.font.empty() ? L"Microsoft YaHei UI" : prompt.font;
  const std::wstring font_name = face.substr(0, LF_FACESIZE - 1);
  std::copy(font_name.begin(), font_name.end(), lf.lfFaceName);
  lf.lfFaceName[font_name.size()] = L'\0';
  return CreateFontIndirectW(&lf);
}

std::wstring RenderKey(const LiveTipPrompt& prompt, bool draggable) {
  return prompt.text + L"|" + prompt.font + L"|" +
         std::to_wstring(prompt.size) + L"|" +
         std::to_wstring(prompt.color) + L"|" +
         std::to_wstring(prompt.bold) + std::to_wstring(prompt.italic) +
         std::to_wstring(prompt.underline) + std::to_wstring(prompt.strike) +
         L"|" + prompt.align + L"|" +
         std::to_wstring(static_cast<int>(prompt.opacity * 1000)) + L"|" +
         std::to_wstring(draggable);
}

UINT AlignFlag(const std::wstring& align) {
  if (align == L"center") return DT_CENTER;
  if (align == L"right") return DT_RIGHT;
  return DT_LEFT;
}

std::wstring NormalizeNewlines(std::wstring text) {
  std::wstring out;
  for (size_t i = 0; i < text.size(); ++i) {
    if (text[i] == L'\r') continue;
    if (text[i] == L'\n') out += L"\r\n";
    else out.push_back(text[i]);
  }
  return out;
}

// Coverage of a rounded rectangle in pixel coordinates. The original
// livetip.rs uses this to fade the card edges instead of clipping them with a
// hard window region, so opacity changes stay a pure black background alpha.
double RoundedCoverage(double x, double y, double width, double height,
                       double radius) {
  const double px = x + 0.5;
  const double py = y + 0.5;
  radius = std::clamp(radius, 0.0, std::min(width, height) * 0.5);
  const double qx = std::abs(px - width * 0.5) - (width * 0.5 - radius);
  const double qy = std::abs(py - height * 0.5) - (height * 0.5 - radius);
  const double distance = std::hypot(std::max(qx, 0.0), std::max(qy, 0.0)) +
                          std::min(std::max(qx, qy), 0.0) - radius;
  return std::clamp(0.5 - distance, 0.0, 1.0);
}

// Render a translucent black card with fully opaque text. The text is drawn
// into a white-on-black mask first so its antialiasing can be composited with
// per-pixel alpha; SourceConstantAlpha would fade the text as well.
bool RenderLayer(HWND hwnd, const LiveTipPrompt& prompt, HDC screen,
                 bool hide_text = false, const SIZE* forced_size = nullptr) {
  (void)hwnd;  // Layered-window alpha now handles the rounded edges.
  RECT work = {0};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int max_width =
      std::max(200, static_cast<int>((work.right - work.left) * 0.7));

  HDC dc = CreateCompatibleDC(screen);
  HDC mask_dc = CreateCompatibleDC(screen);
  if (dc == nullptr || mask_dc == nullptr) {
    if (dc != nullptr) DeleteDC(dc);
    if (mask_dc != nullptr) DeleteDC(mask_dc);
    return false;
  }

  HFONT font = CreatePromptFont(prompt);
  if (font == nullptr) {
    DeleteDC(dc);
    DeleteDC(mask_dc);
    return false;
  }
  SelectObject(dc, font);
  SelectObject(mask_dc, font);

  const std::wstring text = NormalizeNewlines(
      prompt.text.empty() ? L" " : prompt.text);
  RECT measure = {0, 0, max_width, 0};
  DrawTextW(mask_dc, text.c_str(), -1, &measure,
            DT_LEFT | DT_TOP | DT_NOPREFIX | DT_WORDBREAK | DT_CALCRECT);
  const int pad_x = 12;
  const int pad_y = 8;
  int width = std::max(16, static_cast<int>(measure.right) + pad_x * 2);
  int height = std::max(16, static_cast<int>(measure.bottom) + pad_y * 2);
  // Editing hides the rendered glyphs but keeps the card size unchanged so
  // the in-place editor lands exactly over the original text area.
  if (forced_size != nullptr && forced_size->cx > 0 && forced_size->cy > 0) {
    width = forced_size->cx;
    height = forced_size->cy;
  }

  // GDI text output onto a 32-bpp DIB section is unreliable: with a zero
  // alpha channel the glyphs are silently discarded, leaving only a plain
  // black card. Draw the coverage mask into a device-dependent bitmap with
  // an opaque black background, then read it back with GetDIBits so every
  // glyph pixel is guaranteed to be written.
  HBITMAP mask_bmp = CreateCompatibleBitmap(screen, width, height);
  if (mask_bmp == nullptr) {
    DeleteObject(font);
    DeleteDC(dc);
    DeleteDC(mask_dc);
    return false;
  }
  HGDIOBJ old_mask = SelectObject(mask_dc, mask_bmp);
  HBRUSH black_brush = CreateSolidBrush(RGB(0, 0, 0));
  RECT full = {0, 0, width, height};
  FillRect(mask_dc, &full, black_brush);
  DeleteObject(black_brush);
  SetBkMode(mask_dc, OPAQUE);
  SetBkColor(mask_dc, RGB(0, 0, 0));
  SetTextColor(mask_dc, RGB(255, 255, 255));
  RECT aligned = {pad_x, pad_y, width - pad_x, height - pad_y};
  if (!hide_text) {
    DrawTextW(mask_dc, text.c_str(), -1, &aligned,
              DT_TOP | DT_NOPREFIX | DT_WORDBREAK | AlignFlag(prompt.align));
  }

  BITMAPINFO read_info = {};
  read_info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  read_info.bmiHeader.biWidth = width;
  read_info.bmiHeader.biHeight = -height;
  read_info.bmiHeader.biPlanes = 1;
  read_info.bmiHeader.biBitCount = 32;
  read_info.bmiHeader.biCompression = BI_RGB;
  std::vector<unsigned char> mask_pixels(
      static_cast<size_t>(width) * height * 4, 0);
  // GetDIBits must not read a bitmap that is still selected into a DC.
  SelectObject(mask_dc, old_mask);
  HDC read_dc = CreateCompatibleDC(screen);
  const bool mask_ok =
      read_dc != nullptr &&
      GetDIBits(read_dc, mask_bmp, 0, height, mask_pixels.data(), &read_info,
                DIB_RGB_COLORS) != 0;
  if (read_dc != nullptr) DeleteDC(read_dc);
  if (!mask_ok) {
    DeleteObject(mask_bmp);
    DeleteObject(font);
    DeleteDC(dc);
    DeleteDC(mask_dc);
    return false;
  }

  // The output DIB is filled pixel by pixel, so no GDI drawing is needed on
  // it. Only the black card alpha comes from opacity; the text stays fully
  // opaque with its own color, matching the original compose_bits.
  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* out_bits = nullptr;
  HBITMAP out_bmp =
      CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &out_bits, nullptr, 0);
  if (out_bmp == nullptr) {
    SelectObject(mask_dc, old_mask);
    DeleteObject(mask_bmp);
    DeleteObject(font);
    DeleteDC(dc);
    DeleteDC(mask_dc);
    return false;
  }
  HGDIOBJ old_out = SelectObject(dc, out_bmp);

  const double opacity = std::clamp(prompt.opacity, 0.0, 1.0);
  const int bg_a = static_cast<int>(std::lround(opacity * 255.0));
  const int text_b = static_cast<int>(prompt.color & 0xFF);
  const int text_g = static_cast<int>((prompt.color >> 8) & 0xFF);
  const int text_r = static_cast<int>((prompt.color >> 16) & 0xFF);
  const double radius = std::min(20.0, std::min(width, height) * 0.5);
  unsigned char* out = static_cast<unsigned char*>(out_bits);
  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) {
      const size_t i = static_cast<size_t>(y) * width + x;
      const size_t p = i * 4;
      // Max over channels keeps ClearType subpixels from losing coverage.
      const int glyph =
          std::max(mask_pixels[p],
                   std::max(mask_pixels[p + 1], mask_pixels[p + 2]));
      const int background = static_cast<int>(
          std::lround(bg_a * RoundedCoverage(x, y, width, height, radius)));
      const int alpha = std::min(255, glyph + background * (255 - glyph) / 255);
      // Premultiplied text color scaled by glyph coverage only. The card
      // contributes no RGB at all, so it is pure black at every opacity.
      out[p + 0] = static_cast<unsigned char>(text_b * glyph / 255);
      out[p + 1] = static_cast<unsigned char>(text_g * glyph / 255);
      out[p + 2] = static_cast<unsigned char>(text_r * glyph / 255);
      // Layered windows hit-test by alpha: at low opacity the card body is
      // effectively transparent and only glyph pixels accept mouse input,
      // so dragging works only on the text. A floor of 1 keeps every pixel
      // of the card draggable while remaining visually invisible.
      out[p + 3] = static_cast<unsigned char>(
          RoundedCoverage(x, y, width, height, radius) > 0.0 ? std::max(1, alpha)
                                                             : 0);
    }
  }

  SIZE size = {width, height};
  POINT src = {0, 0};
  BLENDFUNCTION blend = {};
  blend.BlendOp = AC_SRC_OVER;
  blend.BlendFlags = 0;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  // A null destination keeps the dragged position: repainting on an opacity
  // change must not jump the layer back to the top-left corner.
  UpdateLayeredWindow(hwnd, screen, nullptr, &size, dc, &src, 0, &blend,
                      ULW_ALPHA);

  SelectObject(dc, old_out);
  SelectObject(mask_dc, old_mask);
  DeleteObject(out_bmp);
  DeleteObject(mask_bmp);
  DeleteObject(font);
  DeleteDC(dc);
  DeleteDC(mask_dc);
  return true;
}

}  // namespace

PluginHost& PluginHost::Instance() {
  static PluginHost instance;
  return instance;
}

LiveTipOverlay::~LiveTipOverlay() { Shutdown(); }

void LiveTipOverlay::DestroyLayer(int64_t id) {
  if (editing_id_ == id) EndEdit(id, false);
  auto found = layers_.find(id);
  if (found == layers_.end()) return;
  HWND hwnd = found->second.hwnd;
  g_windows.erase(hwnd);
  layers_.erase(found);
  if (IsWindow(hwnd)) DestroyWindow(hwnd);
}

void LiveTipOverlay::Shutdown() {
  if (editing_id_ != 0) EndEdit(editing_id_, false);
  while (!layers_.empty()) DestroyLayer(layers_.begin()->first);
  g_editors.clear();
  g_active_editor = nullptr;
  g_overlay = nullptr;
  enabled_ = false;
}

void LiveTipOverlay::RememberPosition(int64_t id, int x, int y) {
  auto layer = layers_.find(id);
  if (layer != layers_.end()) {
    layer->second.position = {x, y};
    layer->second.positioned = true;
  }
}

void LiveTipOverlay::EndEdit(int64_t id, bool save) {
  if (editing_id_ != id || g_ending_edit) return;
  g_ending_edit = true;

  HWND edit = nullptr;
  HWND host = nullptr;
  HWND layer = nullptr;
  std::wstring text;
  auto editor = g_editors.end();
  for (auto it = g_editors.begin(); it != g_editors.end(); ++it) {
    if (it->second.edit == g_active_editor) {
      editor = it;
      break;
    }
  }
  if (editor != g_editors.end()) {
    edit = editor->second.edit;
    host = editor->second.host;
    layer = editor->second.layer;
    if (edit != nullptr && IsWindow(edit)) {
      const int length = GetWindowTextLengthW(edit);
      text.assign(length > 0 ? static_cast<size_t>(length) : 0, L'\0');
      if (length > 0) GetWindowTextW(edit, text.data(), length + 1);
      while (!text.empty() &&
             (text.back() == L'\r' || text.back() == L'\n')) {
        text.pop_back();
      }
    }
    if (editor->second.original_edit_proc != 0) {
      SetWindowLongPtrW(edit, GWLP_WNDPROC,
                        editor->second.original_edit_proc);
    }
    if (editor->second.font != nullptr) DeleteObject(editor->second.font);
    g_editors.erase(editor);
  }
  editing_id_ = 0;
  g_active_editor = nullptr;

  if (layer != nullptr && IsWindow(layer)) {
    auto& state = g_windows[layer];
    state.editing = false;
    SetWindowLongPtrW(layer, GWL_EXSTYLE,
                      GetWindowLongPtrW(layer, GWL_EXSTYLE) | WS_EX_NOACTIVATE);
    if (host != nullptr && IsWindow(host)) {
      DestroyWindow(host);
    } else if (edit != nullptr && IsWindow(edit)) {
      DestroyWindow(edit);
    }

    if (save && !text.empty()) {
      for (LiveTipPrompt& prompt : prompts_) {
        if (prompt.id == id) {
          prompt.text = text;
          break;
        }
      }
    }
    auto layer_it = layers_.find(id);
    for (const LiveTipPrompt& prompt : prompts_) {
      if (prompt.id != id || layer_it == layers_.end()) continue;
      if (!IsWindow(layer_it->second.hwnd)) break;
      HDC screen = GetDC(nullptr);
      if (screen != nullptr) {
        layer_it->second.render_key.clear();
        RenderLayer(layer_it->second.hwnd, prompt, screen);
        RECT rect = {0};
        if (GetWindowRect(layer_it->second.hwnd, &rect)) {
          layer_it->second.size = {
              rect.right - rect.left, rect.bottom - rect.top};
        }
        ReleaseDC(nullptr, screen);
      }
      break;
    }
    if (save && !text.empty()) NotifyEdit(id, text);
  }
  g_ending_edit = false;
}

void LiveTipOverlay::ResizeEdit(int64_t id, int width, int height) {
  HWND host = nullptr;
  HWND edit = nullptr;
  HWND layer = nullptr;
  for (const auto& entry : g_editors) {
    if (entry.second.id == id) {
      host = entry.second.host;
      edit = entry.second.edit;
      layer = entry.second.layer;
      break;
    }
  }
  if (host == nullptr || edit == nullptr || !IsWindow(host) ||
      !IsWindow(edit)) {
    return;
  }
  RECT rect = {0};
  if (!GetWindowRect(host, &rect)) return;
  width = std::max(16, width);
  height = std::max(16, height);
  SetWindowPos(host, nullptr, rect.left, rect.top, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE);
  // Keep the edit nearly full-bleed inside the host. The previous 8px inset
  // plus the native margins made the usable width narrower than the text
  // measurement used for the card, so the last glyph wrapped to a new line.
  SetWindowPos(edit, nullptr, 4, 4, std::max(16, width - 8),
               std::max(16, height - 8), SWP_NOZORDER | SWP_NOACTIVATE);

  auto layer_it = layers_.find(id);
  if (layer == nullptr || !IsWindow(layer) || layer_it == layers_.end()) {
    return;
  }
  layer_it->second.size = {width, height};
  layer_it->second.render_key.clear();
  HDC screen = GetDC(nullptr);
  if (screen == nullptr) return;
  for (const LiveTipPrompt& prompt : prompts_) {
    if (prompt.id != id) continue;
    RenderLayer(layer, prompt, screen, true, &layer_it->second.size);
    break;
  }
  ReleaseDC(nullptr, screen);
}

void LiveTipOverlay::BeginEdit(int64_t id) {
  if (editing_id_ != 0 && editing_id_ != id) EndEdit(editing_id_, true);
  if (editing_id_ == id) {
    if (g_active_editor != nullptr && IsWindow(g_active_editor)) {
      SetFocus(g_active_editor);
    }
    return;
  }
  const LiveTipPrompt* source = nullptr;
  for (const LiveTipPrompt& prompt : prompts_) {
    if (prompt.id == id) {
      source = &prompt;
      break;
    }
  }
  auto layer_it = layers_.find(id);
  if (source == nullptr || layer_it == layers_.end() ||
      layer_it->second.hwnd == nullptr) {
    return;
  }
  HWND layer = layer_it->second.hwnd;
  RECT rect = {0};
  if (!GetWindowRect(layer, &rect)) return;

  const int width = std::max(16, static_cast<int>(rect.right - rect.left));
  const int height = std::max(16, static_cast<int>(rect.bottom - rect.top));
  if (EnsureEditorHostClass() == 0) return;
  HWND host = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST, kEditorHostClass, nullptr, WS_POPUP,
      rect.left, rect.top, width, height, nullptr, nullptr,
      GetModuleHandleW(nullptr), nullptr);
  if (host == nullptr) return;
  // The host paints black (transparent) and the edit paints only its text,
  // so the card drawn by the tip layer underneath remains visible.
  if (!SetLayeredWindowAttributes(host, kEditorKey, 255, LWA_COLORKEY)) {
    DestroyWindow(host);
    return;
  }

  // Leave WS_VISIBLE off until the state is registered: the first paint must
  // see our color-key brush, never the default white COLOR_WINDOW brush.
  DWORD style = WS_CHILD | ES_MULTILINE | ES_WANTRETURN | ES_AUTOVSCROLL;
  if (source->align == L"center") style |= ES_CENTER;
  if (source->align == L"right") style |= ES_RIGHT;
  const std::wstring initial_text = NormalizeNewlines(source->text);
  HWND edit = CreateWindowExW(
      0, L"Edit", initial_text.c_str(), style, 4, 4,
      std::max(16, width - 8), std::max(16, height - 8), host,
      nullptr, GetModuleHandleW(nullptr), nullptr);
  if (edit == nullptr) {
    DestroyWindow(host);
    return;
  }
  // Native left/right margins also steal width from the longest line.
  SendMessageW(edit, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, 0);
  HFONT font = CreatePromptFont(*source);
  if (font != nullptr) {
    SendMessageW(edit, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
  }
  SendMessageW(edit, EM_SETSEL, static_cast<WPARAM>(-1),
               static_cast<LPARAM>(-1));
  const LONG_PTR original_proc = GetWindowLongPtrW(edit, GWLP_WNDPROC);
  SetWindowLongPtrW(edit, GWLP_USERDATA, original_proc);
  SetWindowLongPtrW(edit, GWLP_WNDPROC,
                    reinterpret_cast<LONG_PTR>(EditorEditProc));

  EditorState state;
  state.id = id;
  state.layer = layer;
  state.host = host;
  state.edit = edit;
  state.font = font;
  state.original_edit_proc = original_proc;
  g_editors[host] = state;
  g_active_editor = edit;
  editing_id_ = id;
  ShowWindow(edit, SW_SHOW);

  auto& window = g_windows[layer];
  window.id = id;
  window.editing = true;
  window.text_color = source->color;
  SetWindowLongPtrW(layer, GWL_EXSTYLE,
                    GetWindowLongPtrW(layer, GWL_EXSTYLE) & ~WS_EX_NOACTIVATE);
  // Keep the card size while hiding its rendered text: the edit host now
  // draws the text at exactly the same place.
  HDC screen = GetDC(nullptr);
  if (screen != nullptr) {
    layer_it->second.render_key.clear();
    RenderLayer(layer, *source, screen, true, &layer_it->second.size);
    ReleaseDC(nullptr, screen);
  }
  ShowWindow(host, SW_SHOW);
  SetWindowPos(host, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  SetForegroundWindow(host);
  SetActiveWindow(host);
  SetFocus(edit);

  const SIZE needed = SuggestEditSize(edit);
  const int fit_width = std::max(width, static_cast<int>(needed.cx));
  const int fit_height = std::max(height, static_cast<int>(needed.cy));
  if (fit_width > width || fit_height > height) {
    ResizeEdit(id, fit_width, fit_height);
  }
}

void LiveTipOverlay::Update(bool enabled, bool draggable,
                            const std::vector<LiveTipPrompt>& prompts) {
  enabled_ = enabled;
  draggable_ = draggable;
  prompts_ = prompts;
  if (!enabled) {
    Shutdown();
    return;
  }
  g_overlay = this;

  HDC screen = GetDC(nullptr);
  if (screen == nullptr) return;

  std::set<int64_t> alive;
  int index = 0;
  for (const LiveTipPrompt& prompt : prompts) {
    if (prompt.text.empty()) continue;
    alive.insert(prompt.id);
    const bool hidden_for_edit = prompt.id == editing_id_;
    const std::wstring key =
        RenderKey(prompt, draggable) + (hidden_for_edit ? L"|edit" : L"");

    Layer* layer = nullptr;
    auto existing = layers_.find(prompt.id);
    if (existing != layers_.end()) {
      layer = &existing->second;
    } else {
      if (EnsureLiveTipClass() == 0) continue;
      HWND hwnd = CreateWindowExW(
          WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_NOACTIVATE, kLiveTipClass,
          nullptr, WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
          GetModuleHandleW(nullptr), nullptr);
      if (hwnd == nullptr) continue;
      Layer created;
      created.hwnd = hwnd;
      auto inserted = layers_.emplace(prompt.id, created);
      layer = &inserted.first->second;
      WindowState state;
      state.id = prompt.id;
      g_windows[hwnd] = state;
    }
    if (layer->hwnd == nullptr) continue;

    LONG_PTR ex = GetWindowLongPtrW(layer->hwnd, GWL_EXSTYLE);
    if (draggable) {
      ex &= ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
    } else {
      ex |= static_cast<LONG_PTR>(WS_EX_TRANSPARENT);
    }
    SetWindowLongPtrW(layer->hwnd, GWL_EXSTYLE, ex);
    g_windows[layer->hwnd].draggable = draggable;

    if (layer->render_key != key) {
      if (!RenderLayer(layer->hwnd, prompt, screen, hidden_for_edit,
                       hidden_for_edit ? &layer->size : nullptr)) {
        continue;
      }
      layer->render_key = key;
      RECT rendered = {0};
      if (GetWindowRect(layer->hwnd, &rendered)) {
        layer->size = {rendered.right - rendered.left,
                       rendered.bottom - rendered.top};
      }
    }

    if (!layer->positioned) {
      RECT rect = {0};
      GetWindowRect(layer->hwnd, &rect);
      const int width = rect.right - rect.left;
      const int height = rect.bottom - rect.top;
      RECT work = {0};
      SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
      layer->position = {
          (work.left + work.right) / 2 - width / 2,
          work.top + 80 + index * (height + 16)};
      layer->positioned = true;
    }
    SetWindowPos(layer->hwnd, HWND_TOPMOST, layer->position.x,
                 layer->position.y, 0, 0,
                 SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER | SWP_SHOWWINDOW);
    ++index;
  }

  std::vector<int64_t> stale;
  for (const auto& item : layers_) {
    if (alive.find(item.first) == alive.end()) stale.push_back(item.first);
  }
  for (int64_t id : stale) DestroyLayer(id);
  ReleaseDC(nullptr, screen);
}

// ---- Cursor scheme ported from the original Rust implementation -----------

bool PluginHost::ApplyCursor(const std::wstring& plugin_dir, int size) {
  const std::wstring manifest_path = plugin_dir + L"\\plugin.json";
  std::ifstream file(WideToUtf8(manifest_path).c_str(), std::ios::binary);
  if (!file) return false;
  std::string bytes((std::istreambuf_iterator<char>(file)),
                    std::istreambuf_iterator<char>());
  const std::wstring json = Utf8ToWide(bytes);

  std::map<std::wstring, std::wstring> files;
  if (!ParseCursorFiles(json, files)) return false;
  std::wstring scheme_name;
  if (!JsonValueForKey(json, L"name", scheme_name)) return false;
  std::wstring version;
  if (JsonValueForKey(json, L"version", version) && !version.empty()) {
    scheme_name += L" " + version;
  }
  if (scheme_name.empty()) return false;

  const std::wstring plugin_id = BaseName(plugin_dir);
  const std::wstring managed = ManagedRoot() + L"\\" + plugin_id;
  std::vector<std::wstring> paths;
  for (size_t i = 0; i < kRoleCount; ++i) {
    auto found = files.find(kRoles[i]);
    if (found == files.end() || found->second.empty()) return false;
    std::wstring relative = found->second;
    std::replace(relative.begin(), relative.end(), L'/', L'\\');
    if (relative.find(L"..") != std::wstring::npos) return false;
    const std::wstring source = plugin_dir + L"\\" + relative;
    const std::wstring destination = managed + L"\\" + relative;
    const size_t slash = destination.find_last_of(L"\\");
    if (slash != std::wstring::npos) {
      if (!EnsureDirectory(destination.substr(0, slash))) return false;
    }
    if (!CopyFileW(source.c_str(), destination.c_str(), FALSE)) return false;
    paths.push_back(destination);
  }

  std::vector<BackupEntry> backup = ReadBackup();
  if (BackupLooksCustom(backup)) {
    // A leftover backup from an older apply points at our own managed files;
    // restoring it would keep the custom scheme instead of returning to the
    // system default. Rebuild it from the stock Windows values once.
    backup = StockBackup();
  }
  if (backup.empty()) {
    DWORD type = REG_SZ;
    std::wstring value;
    if (RegReadString(HKEY_CURRENT_USER, kCursorKey, L"", type, value)) {
      backup.push_back({L"", type, value});
    }
    for (size_t i = 0; i < kRoleCount; ++i) {
      if (RegReadString(HKEY_CURRENT_USER, kCursorKey, kRoles[i], type,
                        value)) {
        backup.push_back({kRoles[i], type, value});
      }
    }
    if (RegReadString(HKEY_CURRENT_USER, kSchemesKey, scheme_name, type,
                      value)) {
      backup.push_back(
          {std::wstring(kSchemesKey) + L"\\" + scheme_name, type, value});
    }
    DWORD current_size = 32;
    if (RegReadDword(HKEY_CURRENT_USER, kCursorKey, kCursorBaseSize,
                     current_size)) {
      backup.push_back({kCursorBaseSize, REG_DWORD,
                        std::to_wstring(current_size)});
    }
  }
  if (backup.empty()) return false;
  std::wstring scheme_value;
  for (size_t i = 0; i < kRoleCount; ++i) {
    if (i != 0) scheme_value += L",";
    scheme_value += paths[i];
  }

  bool ok = true;
  for (size_t i = 0; i < kRoleCount && ok; ++i) {
    ok = RegWriteString(HKEY_CURRENT_USER, kCursorKey, kRoles[i], paths[i]);
  }
  if (ok) ok = RegWriteString(HKEY_CURRENT_USER, kCursorKey, L"", scheme_name);
  if (ok) {
    ok = RegWriteString(HKEY_CURRENT_USER, kSchemesKey, scheme_name,
                        scheme_value);
  }
  const int applied_size = QuantizeSize(size);
  // Applying a scheme must also publish the size before the scaled files
  // are wired up below.
  if (ok) WriteCursorBaseSize(applied_size);
  if (!ok) {
    RestoreBackup(backup);
    RemoveTree(managed);
    return false;
  }

  if (!WriteBackup(backup)) {
    RestoreBackup(backup);
    RemoveTree(managed);
    return false;
  }
  WriteTextFile(ActivePath(), WideToUtf8(plugin_id) + "\n" +
                                  WideToUtf8(scheme_name) + "\n");
  // Custom cursors carry only one bitmap size, so point the scheme at files
  // resampled to the slider value instead of relying on CursorBaseSize.
  if (!RebuildSizedScheme(plugin_id, scheme_name, applied_size)) {
    RestoreBackup(backup);
    RemoveTree(managed);
    DeleteFileW(BackupPath().c_str());
    DeleteFileW(ActivePath().c_str());
    return false;
  }
  return true;
}

bool PluginHost::RestoreCursor() {
  const std::vector<std::wstring> active = ActiveInfo();
  const std::vector<BackupEntry> backup = ReadBackup();
  if (backup.empty() || BackupLooksCustom(backup)) {
    // Missing marker files do not mean the custom scheme is gone. The
    // registry is the only authority: returning early here used to leave the
    // custom pointers installed while reporting success, so the restore
    // button looked like it did nothing.
    if (active.empty() && backup.empty() && !IsManagedCursorActive()) {
      RemoveManagedSchemeValues();
      DeleteFileW(BackupPath().c_str());
      DeleteFileW(ActivePath().c_str());
      return true;
    }
    // A missing backup, or one captured while an older custom scheme was
    // active, must not be replayed: restore the stock Windows scheme instead.
    RestoreStockCursor();
  } else {
    // A backup can be older and list only some roles. Clear every stale
    // cursor value first, otherwise the missing roles stay on the custom
    // scheme and the result becomes a mixed set of pointers.
    RemoveManagedCursorValues();
    for (size_t i = 0; i < kRoleCount; ++i) {
      RegDeleteValueSafe(HKEY_CURRENT_USER, kCursorKey, kRoles[i]);
    }
    RestoreBackup(backup);
    bool had_base_size = false;
    for (const BackupEntry& entry : backup) {
      if (entry.name == kCursorBaseSize) {
        // Restoring must not rebuild the scheme that was just removed.
        WriteCursorBaseSize(_wtoi(entry.value.c_str()));
        had_base_size = true;
        break;
      }
    }
    if (!had_base_size) {
      RegDeleteValueSafe(HKEY_CURRENT_USER, kCursorKey, kCursorBaseSize);
    }
  }
  if (active.size() > 1) {
    RegDeleteValueSafe(HKEY_CURRENT_USER, kSchemesKey, active[1]);
  }
  // Drop every stale managed scheme, including ones written by older versions
  // whose markers were lost, before telling Windows to reload the pointers.
  RemoveManagedSchemeValues();
  RefreshCursors();
  // Keep the backup and marker when managed files are still referenced, so
  // the next click can retry instead of losing the original scheme.
  if (IsManagedCursorActive()) return false;
  DeleteFileW(BackupPath().c_str());
  DeleteFileW(ActivePath().c_str());
  if (!active.empty()) RemoveTree(ManagedRoot() + L"\\" + active[0]);
  return true;
}

CursorState PluginHost::GetCursorState(const std::wstring& plugin_dir) const {
  CursorState state;
  const std::vector<std::wstring> active = ActiveInfo();
  const std::wstring plugin_id = BaseName(plugin_dir);
  // The registry is the source of truth; a stale marker must not keep the
  // header button showing "applied" after the scheme was restored.
  state.active =
      IsManagedCursorActive() && (active.empty() || active[0] == plugin_id);
  DWORD size = 32;
  if (RegReadDword(HKEY_CURRENT_USER, kCursorKey, kCursorBaseSize, size)) {
    state.size = QuantizeSize(static_cast<int>(size));
  }
  return state;
}

int PluginHost::SetCursorSize(int size) {
  const int applied = QuantizeSize(size);
  const std::vector<std::wstring> active = ActiveInfo();
  if (active.size() >= 2) {
    // The active custom scheme uses single-size .ani files, which Windows
    // will never scale from CursorBaseSize. Rebuild it at the requested
    // pixel size first; only publish the new base size once the files exist.
    if (!RebuildSizedScheme(active[0], active[1], applied)) {
      return -1;
    }
    WriteCursorBaseSize(applied);
    return applied;
  }
  WriteCursorBaseSize(applied);
  RefreshCursors();
  return applied;
}

void PluginHost::SetLiveTip(bool enabled, bool draggable,
                            const std::vector<LiveTipPrompt>& prompts) {
  overlay_.Update(enabled, draggable, prompts);
}

void PluginHost::OpenUrl(const std::string& url) {
  if (url.empty()) return;
  reinterpret_cast<intptr_t>(ShellExecuteA(nullptr, "open", url.c_str(),
                                           nullptr, nullptr, SW_SHOWNORMAL));
}
