#include "../src/budget.h"
#include "../src/profile.h"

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
    return 0;
}
