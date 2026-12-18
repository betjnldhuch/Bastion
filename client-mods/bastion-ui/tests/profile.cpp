#include "../src/budget.h"
#include "../src/profile.h"
#include "../src/samp.h"

using samp::CheckSession;
using samp::SessionStep;
static_assert(CheckSession(samp::kStateConnected, false, false, 0) == SessionStep::Keep);
static_assert(CheckSession(samp::kStateConnected, false, true, 500) == SessionStep::Keep);
static_assert(CheckSession(samp::kStateConnected, true, true, 500) == SessionStep::Reconnect);
static_assert(CheckSession(samp::kStateConnected, true, false, 0) == SessionStep::Reset);
static_assert(CheckSession(samp::kStateWaitConnect, true, true, 510) == SessionStep::Reset);
static_assert(CheckSession(samp::kStateConnecting, false, false, 0) == SessionStep::Reset);
static_assert(CheckSession(samp::kStateAwaitJoin, false, true, 1000) == SessionStep::Reset);
static_assert(CheckSession(samp::kStateConnected, false, true, 30001) == SessionStep::Expire);
static_assert(CheckSession(samp::kStateConnected, true, true, 30001) == SessionStep::Reset);
static_assert(CheckSession(-1, true, true, 20) == SessionStep::Reset);

constexpr bool Adaptive() {
    overlay::Budget budget;
    unsigned t = 5000;
    int tier = budget.Step(t);
    if (tier != 1) return false;
    for (int i = 0; i < 380; ++i) tier = budget.Step(t += 16);
    if (tier != 2 || budget.Step(t += 5000) != 2) return false;
    for (int i = 0; i < 60; ++i) tier = budget.Step(t += 35);
    return tier == 0;
}
static_assert(Adaptive());
static_assert(profile::count == 14);
static_assert(profile::ToGtaVolume(100, 100) == 64);
static_assert(profile::ToGtaVolume(50, 50) == 16);
static_assert(profile::ToGtaVolume(0, 100) == 0);
static_assert(profile::ToGtaVolume(100, 0) == 0);

int main() {
    profile::Settings initial, parsed;
    initial.quality = 2;
    initial.keys[0] = 'K';
    initial.keys[10] = 'K'; // same key in a different context
    auto data = initial.Encode();
    if (!parsed.Read(data) || parsed.Encode() != data || parsed.Conflict({})) return 1;
    if (parsed.Read(data + " 0") || parsed.Read("1 120 100") || parsed.Read("3" + data.substr(1))) return 2;
    if (parsed.Encode() != data) return 3;
    profile::Keys base{};
    base[3] = 'K';
    if (!parsed.Conflict(base)) return 4;
    initial.keys[4] = 'K';
    if (!initial.Conflict({})) return 5;
    initial.keys[2] = 'T';
    if (parsed.Read(initial.Encode())) return 6;

    for (int i = 0; i <= 64; ++i)
        if (profile::ToGtaVolume(100, profile::FromGtaVolume(i)) != i) return 7;

    const std::string legacy = "2 95 115 75 0 0 0 0 0 0 0 0 0 75 0 0 0";
    if (!parsed.Read(legacy) || parsed.hasMix || parsed.Encode() != legacy + " 100 100 100 100 100 100 55") return 8;
    const std::string custom = legacy + " 0 30 100 50 150 99 0";
    if (!parsed.Read(custom) || !parsed.hasMix || parsed.Encode() != custom ||
        parsed.master != 0 || parsed.effects != 30 || parsed.radio != 100 || parsed.brightness != 50 ||
        parsed.contrast != 150 || parsed.saturation != 99 || parsed.sharpness != 0) return 9;
    for (auto bad : {" 80 30 100 100 110 90", " 101 30 10 90 110 90 25", " 0 -1 30 90 110 90 25",
                     " 0 0 101 90 110 90 25", " 0 0 30 49 110 90 25", " 0 0 30 90 151 90 25",
                     " 0 0 30 90 110 49 25", " 0 0 30 90 110 90 101", " 0 0 30 90 110 90 50x"}) {
        if (parsed.Read(legacy + bad) || parsed.Encode() != custom || !parsed.hasMix) return 10;
    }
    if (!parsed.Read(legacy) || parsed.hasMix || parsed.sharpness != 55) return 11;
    return 0;
}
