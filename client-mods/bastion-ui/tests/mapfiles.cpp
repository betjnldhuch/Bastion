#include <windows.h>
#include <cstdio>
#include <string>
#include "../src/mapfiles.h"

namespace {
constexpr char ide[] = "data\\maps\\interior\\savehous.ide";
int calls, logs, successAt;
std::string opened, mode;

void* __cdecl TryOpen(const char* name, const char* access) {
    opened = name;
    mode = access;
    if (++calls == successAt) return &calls;
    SetLastError(calls == 1 ? ERROR_SHARING_VIOLATION : ERROR_ACCESS_DENIED);
    return nullptr;
}

void Reset(int success) {
    calls = logs = 0;
    successAt = success;
}
}

void Log(const char*, ...) { ++logs; }

int main() {
    using mapfiles::OpenWithRetry;
    char exe[MAX_PATH]{};
    const DWORD n = GetModuleFileNameA(nullptr, exe, MAX_PATH);
    if (!n || n >= MAX_PATH) return 1;
    const auto dir = std::string(exe).substr(0, std::string(exe).rfind('\\') + 1);

    Reset(1);
    if (OpenWithRetry(TryOpen, ide, "rb") != &calls || calls != 1 || logs || opened != ide) return 2;
    Reset(3);
    if (OpenWithRetry(TryOpen, ide, "rb") != &calls || calls != 3 || logs != 1 ||
        opened != dir + ide || mode != "rb") return 3;
    Reset(2);
    if (!OpenWithRetry(TryOpen, "DATA\\MAPS\\LA\\LAn2.IDE", "rb") || calls != 2) return 4;
    Reset(0);
    if (OpenWithRetry(TryOpen, ide, "rb") || GetLastError() != ERROR_ACCESS_DENIED ||
        calls != 6 || logs != 1) return 5;

    for (const char* other : {"data\\vehicles.ide", "data\\maps\\..\\hidden.ide",
             "data\\maps\\a.ide.bak", "data\\maps\\a.ide:alt", "data\\maps\\a.ipl",
             "modloader\\world\\a.ide", "C:\\data\\maps\\a.ide", "data\\maps\\.ide"}) {
        Reset(2);
        if (OpenWithRetry(TryOpen, other, "rb") || GetLastError() != ERROR_SHARING_VIOLATION ||
            calls != 1 || logs || opened != other) return 6;
    }
    for (const char* access : {"wb", "r+", "rb+", "ab"}) {
        Reset(2);
        if (OpenWithRetry(TryOpen, ide, access) || calls != 1 || logs || mode != access) return 7;
    }
    puts("Map IDE: normal, temporary, permanent and unrelated open tests passed");
    return 0;
}
