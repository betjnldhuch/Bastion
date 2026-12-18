#include <windows.h>
#include <cstring>

#include "MinHook.h"
#include "log.h"
#include "mapfiles.h"

namespace mapfiles {
namespace {
Open original = nullptr;

// Only retry stock, relative map definitions. Never redirect writes, mod
// overrides, absolute paths or names with traversal/alternate streams.
bool MapDefinition(const char* path, const char* mode) {
    if (!path || !mode || strcmp(mode, "rb") != 0 ||
        _strnicmp(path, "data\\maps\\", 10) != 0) return false;
    const char* name = path + 10;
    const char* p = name;
    for (; *p && *p != '.'; ++p) {
        const char c = *p;
        if (c == '\\' && p != name && p[-1] != '\\') continue;
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
            (c >= '0' && c <= '9') || c == '_') continue;
        return false;
    }
    return p != name && p[-1] != '\\' && _stricmp(p, ".ide") == 0;
}

void* __cdecl OpenGameFile(const char* path, const char* mode) {
    return OpenWithRetry(original, path, mode);
}
} // namespace

void* OpenWithRetry(Open open, const char* path, const char* mode) {
    // Let Mod Loader and GTA resolve the request normally first.
    void* file = open(path, mode);
    if (file) return file;
    const DWORD firstError = GetLastError();
    if (!MapDefinition(path, mode)) {
        SetLastError(firstError);
        return nullptr;
    }

    // LoadObjectTypes passes even a failed open straight to ReadLine.
    // Anchor retries to the executable without changing the process CWD.
    char full[MAX_PATH];
    const DWORD n = GetModuleFileNameA(nullptr, full, MAX_PATH);
    char* leaf = n && n < MAX_PATH ? strrchr(full, '\\') : nullptr;
    const char* retry = path;
    if (leaf && strlen(path) < sizeof(full) - (leaf + 1 - full)) {
        strcpy_s(leaf + 1, sizeof(full) - (leaf + 1 - full), path);
        retry = full;
    }
    DWORD error = firstError;
    constexpr DWORD delays[] = {0, 25, 75, 200, 400};
    for (DWORD delay : delays) {
        if (delay) Sleep(delay);
        file = open(retry, mode);
        if (file) {
            Log("Map IDE: %s recovered after open error %lu", path, firstError);
            return file;
        }
        error = GetLastError();
    }
    Log("Map IDE: %s unavailable, first error %lu, last %lu", path, firstError, error);
    SetLastError(error);
    return nullptr;
}

bool Install() {
    // SA 1.0 US CFileMgr::OpenFile is a jump to the game's fopen. Leave
    // modified entries alone, especially Mod Loader's own IDE call site.
    const auto game = GetModuleHandleW(nullptr);
    if (reinterpret_cast<UINT_PTR>(game) != 0x400000) return false;
    auto* entry = reinterpret_cast<void*>(0x538900);
    MEMORY_BASIC_INFORMATION region{};
    constexpr unsigned char expected[] = {0xE9, 0xD3, 0xA9, 0x2E, 0x00};
    if (!VirtualQuery(entry, &region, sizeof(region)) || region.AllocationBase != game ||
        region.State != MEM_COMMIT || (region.Protect & PAGE_GUARD) ||
        !(region.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)) ||
        memcmp(entry, expected, sizeof(expected))) return false;
    return MH_CreateHook(entry, reinterpret_cast<void*>(&OpenGameFile),
                         reinterpret_cast<void**>(&original)) == MH_OK &&
           MH_EnableHook(entry) == MH_OK;
}
} // namespace mapfiles
