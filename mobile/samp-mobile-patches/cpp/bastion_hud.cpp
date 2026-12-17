// The server supplies vitals over [hud]. Replace the complete player-info
// drawing pass, leaving the original weapon switching input area active.
static int s_bastionHudMode = -1; // unknown server / disabled / enabled
static int s_bastionWanted = 0;

void BastionHudMode(bool enabled) { s_bastionHudMode = enabled ? 1 : 0; }
void BastionWanted(int level) { s_bastionWanted = level; }

static float (*BastionAirInLung)(int stat) = nullptr;
static void (*BastionPlayerInfoDraw)(uintptr_t* thiz);

static void BastionPlayerInfoDraw_hook(uintptr_t* thiz)
{
    if (s_bastionHudMode < 0 || !pJavaWrapper || !pJavaWrapper->s_bastionInfo) {
        BastionPlayerInfoDraw(thiz);
        return;
    }
    if (s_bastionHudMode == 0) return; // /hud off also hides the original widget
    auto* ped = FindPlayerPed(0);
    if (!ped || ped->m_nActiveWeaponSlot >= 13) return;
    const auto& weapon = ped->m_aWeapons[ped->m_nActiveWeaponSlot];
    int air = -1;
    if (ped->m_pPlayerData && BastionAirInLung) {
        float maxAir = BastionAirInLung(8);
        float breath = ped->m_pPlayerData->m_fBreath;
        if (maxAir > 0.f && breath < maxAir)
            air = breath <= 0.f ? 0 : static_cast<int>(breath * 100.f / maxAir + .5f);
    }

    // Do not allocate or cross the Java bridge for unchanged frames.
    struct State {
        int type, clip, total, air, wanted;
        bool operator==(const State&) const = default;
    };
    static State previous{-1, 0, 0, -1, 0};
    State info{(int)weapon.dwType, (int)weapon.dwAmmoInClip, (int)weapon.dwAmmo, air, s_bastionWanted};
    if (previous == info) return;
    if (pJavaWrapper->SetPlayerInfo(info.type, info.clip, info.total, info.air, info.wanted))
        previous = info;
}

static void (*BastionPrintString)(float x, float y, uint16_t* text);
static void BastionPrintString_hook(float x, float y, uint16_t* text)
{
    BastionPrintString(x, y, text);
}

static void BastionInstallHudHooks()
{
    CHook::InlineHook("_ZN17CWidgetPlayerInfo4DrawEv", &BastionPlayerInfoDraw_hook, &BastionPlayerInfoDraw);
    BastionAirInLung = (float (*)(int))CHook::getSym("_ZN6CStats23GetFatAndMuscleModifierE17eStatModAbilities");
    CHook::InlineHook("_ZN5CFont11PrintStringEffPs", &BastionPrintString_hook, &BastionPrintString);
}
