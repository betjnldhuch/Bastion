#pragma once
#include "profile.h"

namespace gtahud {
bool Install();
void SetReplaced(bool on);
bool Drawn();
bool Playing();
bool ControlsAvailable();
bool AudioAvailable();
void ApplyAudio();
bool InputFree();
profile::Keys Defaults();
extern profile::Settings settings;
bool Position(float& x, float& y);
int Clock();
int Wanted(); // -1 when the game draws its own stars
int Breath();
bool Weapon(int& type, int& clip, int& total);
}
