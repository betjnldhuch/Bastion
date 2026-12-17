#pragma once
#include "browser.h"

namespace desktop {
void Init(const std::wstring& dir);
bool Menu();
bool Loading();
bool Ready();
void Dismiss();
void Close();
bool Open();
void Local(const browser::Response& response);
void Tick(bool hud);
}
