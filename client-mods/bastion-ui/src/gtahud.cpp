// GTA SA 1.0 US. Layouts: plugin-sdk/game_sa and gta-reversed/source/game_sa.
// Keep radar, route, crosshair, mission text and other non-player elements intact.
#include "gtahud.h"
#include <windows.h>
#include <cmath>
#include <cstdint>
#include "MinHook.h"
#include "log.h"

namespace gtahud {
profile::Settings settings;
namespace {
constexpr uintptr_t kPlayers = 0xB7CD98;
constexpr uintptr_t kPedPlayerData = 0x480;
constexpr uintptr_t kPedWeapons = 0x5A0;
constexpr uintptr_t kPedActiveSlot = 0x718;
using VoidFn = void(__cdecl*)();
VoidFn originalInfo = nullptr, originalWanted = nullptr, originalPads = nullptr;
bool installed = false, replaced = false, controls = false, stars = false;
bool audioChecked = false, audioAvailable = false;
DWORD lastInfo = 0;
float breathMax = 0.f;

// plugin-sdk GameVersion.cpp, CMenuManager and CAudioEngine for SA 1.0 US.
// The game's menu preferences are read only. Invoke its own mixer, never the OS mixer.
constexpr uintptr_t kFrontEnd = 0xBA6748;
constexpr uintptr_t kAudioEngine = 0xB6BC90;
constexpr uintptr_t kSetEffects = 0x506E10, kSetMusic = 0x506DE0;
using SetVolume = void(__thiscall*)(void*, char);

bool GameCode(uintptr_t address) {
    MEMORY_BASIC_INFORMATION region{};
    if (!VirtualQuery(reinterpret_cast<void*>(address), &region, sizeof region)) return false;
    return region.AllocationBase == GetModuleHandleW(nullptr) && region.State == MEM_COMMIT &&
        !(region.Protect & PAGE_GUARD) && (region.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY));
}

bool InitAudio() {
    if (reinterpret_cast<uintptr_t>(GetModuleHandleW(nullptr)) != 0x400000 ||
        !GameCode(0x401000) || !GameCode(kSetEffects) || !GameCode(kSetMusic)) return false;
    __try {
        uint32_t build = *reinterpret_cast<const uint32_t*>(0x401000);
        if (build != 0x53EC8B55 && build != 0x16197BE9) return false;
        auto* prefs = reinterpret_cast<const uint8_t*>(kFrontEnd);
        int effects = prefs[0x4F], radio = prefs[0x50];
        if (effects > 64 || radio > 64) return false;
        if (!settings.hasMix) {
            settings.effects = profile::FromGtaVolume(effects);
            settings.radio = profile::FromGtaVolume(radio);
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}

bool Hook(uintptr_t addr, void* detour, VoidFn& orig) {
    MEMORY_BASIC_INFORMATION mbi;
    if (!VirtualQuery(reinterpret_cast<void*>(addr - 3), &mbi, sizeof mbi) || !(mbi.Protect & 0xF0)) return false;
    const auto* p = reinterpret_cast<const uint8_t*>(addr);
    if (p[-1] != 0xC3 && p[-1] != 0xCC && p[-1] != 0x90 && p[-3] != 0xC2) return false;
    auto target = reinterpret_cast<void*>(addr);
    return MH_CreateHook(target, detour, reinterpret_cast<void**>(&orig)) == MH_OK &&
           MH_EnableHook(target) == MH_OK;
}

void __cdecl Info() {
    lastInfo = GetTickCount();
    if (!replaced) originalInfo();
}

void __cdecl Stars() {
    if (!replaced || Wanted() < 0) originalWanted();
}

struct Binding { int code, priority; };
struct Action { Binding keys[4]; };
static_assert(sizeof(Action) == 0x20);
Action& Entry(size_t idx) {
    return reinterpret_cast<Action*>(0xB70198 + 0xB70)[profile::actions[idx]];
}

// WASD is typically the second slot after the arrow keys.
Binding& Keyboard(Action& a) {
    int k = a.keys[1].code;
    return a.keys[1].priority && ((k >= 'A' && k <= 'Z') || !a.keys[0].priority) ? a.keys[1] : a.keys[0];
}

void __cdecl UpdatePads() {
    if (!replaced || !InputFree()) {
        originalPads();
        return;
    }
    // Override keyboard only while GTA polls input. Never write into gta_sa.set.
    Binding saved[profile::count][2];
    for (size_t i = 0; i < profile::count; ++i) {
        if (!settings.keys[i]) continue;
        auto& a = Entry(i);
        saved[i][0] = a.keys[0];
        saved[i][1] = a.keys[1];
        auto& key = Keyboard(a);
        key.code = settings.keys[i];
        if (!key.priority) key.priority = 1;
    }
    originalPads();
    for (size_t i = 0; i < profile::count; ++i) {
        if (!settings.keys[i]) continue;
        auto& a = Entry(i);
        a.keys[0] = saved[i][0];
        a.keys[1] = saved[i][1];
    }
    if (settings.sensitivity != 100) {
        auto* delta = reinterpret_cast<float*>(0xB73418 + 0xC); // NewMouseControllerState.x, y
        const float factor = settings.sensitivity / 100.f;
        delta[0] *= factor;
        delta[1] *= factor;
    }
}

uintptr_t Player() { return *reinterpret_cast<uintptr_t*>(kPlayers); }
uintptr_t Data() {
    auto p = Player();
    return p ? *reinterpret_cast<uintptr_t*>(p + kPedPlayerData) : 0;
}
} // namespace

bool Install() {
    if (!Hook(0x58EAF0, reinterpret_cast<void*>(&Info), originalInfo)) return false;
    installed = true;
    stars = Hook(0x58D9A0, reinterpret_cast<void*>(&Stars), originalWanted);
    controls = Hook(0x541DD0, reinterpret_cast<void*>(&UpdatePads), originalPads);
    Log("Bastion HUD: stars=%d controls=%d", stars, controls);
    return true;
}

bool ControlsAvailable() { return controls; }
bool AudioAvailable() { return audioAvailable; }
void ApplyAudio() {
    if (!audioAvailable || !settings.hasMix || !Playing()) return;
    __try {
        auto* engine = reinterpret_cast<void*>(kAudioEngine);
        const auto effects = static_cast<char>(profile::ToGtaVolume(settings.master, settings.effects));
        const auto radio = static_cast<char>(profile::ToGtaVolume(settings.master, settings.radio));
        reinterpret_cast<SetVolume>(kSetEffects)(engine, effects);
        reinterpret_cast<SetVolume>(kSetMusic)(engine, radio);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        audioAvailable = false;
        Log("GTA audio: mixer unavailable");
    }
}
bool Playing() { return installed && !*reinterpret_cast<volatile uint8_t*>(0xBA67A4); }
bool InputFree() {
    return Playing() && !*reinterpret_cast<volatile uint16_t*>(0xB73458 + 0x10E);
}
profile::Keys Defaults() {
    profile::Keys keys{};
    if (controls) for (size_t i = 0; i < keys.size(); ++i) keys[i] = Keyboard(Entry(i)).code;
    return keys;
}
void SetReplaced(bool on) {
    replaced = installed && on;
    if (replaced && !audioChecked && Playing()) {
        audioChecked = true;
        audioAvailable = InitAudio();
        if (audioAvailable) ApplyAudio();
        else Log("GTA audio: unsupported executable or mixer");
    }
    if (!replaced) breathMax = 0.f;
}
bool Drawn() { return !installed || (Playing() && GetTickCount() - lastInfo < 300); }

bool Position(float& x, float& y) {
    if (!installed) return false;
    __try {
        auto p = Player();
        if (!p) return false;
        auto matrix = *reinterpret_cast<uintptr_t*>(p + 0x14);
        auto* v = reinterpret_cast<float*>(matrix ? matrix + 0x30 : p + 4);
        x = v[0];
        y = v[1];
        return std::abs(x) <= 3000 && std::abs(y) <= 3000;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}

int Clock() {
    if (!replaced) return -1;
    auto* time = reinterpret_cast<uint8_t*>(0xB70152);
    return time[1] * 60 + time[0];
}

int Wanted() {
    if (!replaced || !stars) return -1;
    __try {
        auto data = Data();
        auto wanted = data ? *reinterpret_cast<uintptr_t*>(data) : 0;
        int n = wanted ? *reinterpret_cast<int*>(wanted + 0x2C) : -1;
        return n >= 0 && n <= 6 ? n : -1;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}

int Breath() {
    if (!replaced) return -1;
    __try {
        auto data = Data();
        if (!data) return -1;
        float air = *reinterpret_cast<float*>(data + 0x44);
        if (!(air >= 0.f && air < 100000.f)) return -1;
        if (air > breathMax) breathMax = air;
        if (air >= breathMax) return -1;
        return static_cast<int>(100.f * air / breathMax + 0.5f);
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}

bool Weapon(int& type, int& clip, int& total) {
    if (!replaced) return false;
    __try {
        auto ped = Player();
        if (!ped) return false;
        int slot = *reinterpret_cast<uint8_t*>(ped + kPedActiveSlot);
        if (slot > 12) return false;
        const int* w = reinterpret_cast<const int*>(ped + kPedWeapons + 0x1C * slot);
        type = w[0];
        clip = w[2];
        total = w[3];
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    return type >= 0 && type <= 46;
}
} // namespace gtahud
