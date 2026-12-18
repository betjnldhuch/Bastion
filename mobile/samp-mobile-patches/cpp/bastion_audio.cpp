// Included in game/hooks.cpp alongside the existing CAudioEngine::Service hook.
#include <atomic>
#include "bastion_profiles.h"

namespace {
// A negative master means no pending change. A negative channel keeps GTA's
// startup setting until the player first edits that channel in Bastion.
struct AudioRequest {
    int8_t master, effects, music, reserved;
};
std::atomic<AudioRequest> pendingAudio{AudioRequest{-1, -1, -1, 0}};
std::atomic<int> initialAudio{-1};
}

extern "C" JNIEXPORT jint JNICALL
Java_com_gta_game_BastionPause_initialGameAudio(JNIEnv*, jclass)
{
    return initialAudio.load(std::memory_order_relaxed);
}

extern "C" JNIEXPORT void JNICALL
Java_com_gta_game_BastionPause_configureAudio(JNIEnv*, jclass, jint master, jint effects, jint music)
{
    if (master < 0 || master > 100 || effects < -1 || effects > 100 || music < -1 || music > 100) return;
    pendingAudio.store({static_cast<int8_t>(master), static_cast<int8_t>(effects), static_cast<int8_t>(music), 0},
                       std::memory_order_relaxed);
}

static void BastionApplyAudio(uintptr_t engine)
{
    using Setter = void (*)(uintptr_t, int8_t);
    static const auto effects = reinterpret_cast<Setter>(dlsym(CHook::lib, "_ZN12CAudioEngine22SetEffectsMasterVolumeEa"));
    static const auto music = reinterpret_cast<Setter>(dlsym(CHook::lib, "_ZN12CAudioEngine20SetMusicMasterVolumeEa"));
    // The pinned client does not install CMobileSettings::InjectHooks. Read the
    // engine's original table and keep the player's GTA preferences intact.
    static_assert(sizeof(MobileSettings) == 40 && offsetof(MobileSettings, value) == 16);
    static const auto settings = static_cast<const MobileSettings*>(dlsym(CHook::lib, "_ZN14MobileSettings8settingsE"));
    if (!effects || !music || !settings) return;
    int defaults = initialAudio.load(std::memory_order_relaxed);
    if (defaults < 0) {
        if (!settings[MS_SFXVolume].name || !settings[MS_MusicVolume].name) return;
        defaults = Bastion::volumePercent(settings[MS_SFXVolume].value)
                 | (Bastion::volumePercent(settings[MS_MusicVolume].value) << 8);
        initialAudio.store(defaults, std::memory_order_relaxed);
    }
    if (pendingAudio.load(std::memory_order_relaxed).master < 0) return;
    auto volume = pendingAudio.exchange({-1, -1, -1, 0}, std::memory_order_relaxed);
    effects(engine, Bastion::gameVolume(volume.master, volume.effects < 0 ? defaults & 255 : volume.effects));
    music(engine, Bastion::gameVolume(volume.master, volume.music < 0 ? defaults >> 8 : volume.music));
}
