#include "desktop.h"
#include "gtahud.h"
#include "overlay.h"
#include "samp.h"
#include "text.h"
#include <cstdio>
#include <charconv>

namespace desktop {
namespace {
bool ready = false, menu = false, loading = true;
DWORD started = 0, lastPosition = 0;
std::wstring path;
int previousTime = -2, previousStars = -2;

void Call(const std::string& code) {
    if (ready) browser::ExecJs("window.BastionDesk && BastionDesk." + code);
}
void Locate() {
    float x, y;
    if (gtahud::Position(x,y))
        Call("locate(" + std::to_string(static_cast<int>(x)) + "," + std::to_string(static_cast<int>(y)) + ")");
    else Call("locate(null,null)");
    lastPosition = GetTickCount();
}
} // namespace

void Init(const std::wstring& dir) {
    path = dir + L"\\player.ini";
    wchar_t buffer[256]{};
    GetPrivateProfileStringW(L"Bastion", L"Profile1", L"", buffer, 256, path.c_str());
    gtahud::settings.Read(text::WideToUtf8(buffer));
    started = GetTickCount();
}

bool Menu() { return menu; }
bool Loading() { return ready && loading; }
bool Ready() { return ready; }
void Dismiss() {
    if (!loading) return;
    loading = false;
    Call("loaded()");
}
void Close() {
    if (!menu) return;
    menu = false;
    Call("close()");
    browser::Focus(false);
    samp::SetCursor(false);
}

bool Open() {
    if (!ready || !browser::PageLoaded() || !gtahud::InputFree()) return false;
    auto defaults = gtahud::Defaults();
    if (gtahud::settings.Conflict(defaults)) gtahud::settings.keys = {};
    const bool audio = gtahud::AudioAvailable();
    std::string args = text::JsonQuote(gtahud::settings.Encode()) + ",[";
    for (size_t i = 0; i < defaults.size(); ++i)
        args += (i ? "," : "") + std::to_string(defaults[i]);
    args += gtahud::ControlsAvailable() ? "],true," : "],false,";
    Call("open(" + args + std::to_string(overlay::Tier()) + (audio ? ",true)" : ",false)"));
    Locate();
    menu = true;
    samp::SetCursor(true);
    browser::Focus(true);
    return true;
}

// Messages on this channel can never become DialogResponse or chat RPCs.
void Local(const browser::Response& r) {
    if (r.button == 0) {
        ready = true;
        Call("init(" + std::to_string(gtahud::settings.scale) + "," + (loading ? "true" : "false") + ")");
    } else if (menu && r.button == 1) {
        Close();
    } else if (menu && r.button == 5) {
        // This channel accepts a coordinate pair, never arbitrary commands.
        if (r.text.empty() || r.text.size() > 5) return;
        int y = 0;
        const auto end = r.text.data() + r.text.size();
        const auto parsed = std::from_chars(r.text.data(), end, y);
        if (parsed.ec != std::errc{} || parsed.ptr != end) return;
        if (!samp::SendMapMarker(r.listItem, y)) Call("markerFailed()");
    } else if (menu && r.button == 2) {
        profile::Settings next;
        if (r.text.size() > 160 || !next.Read(r.text) || next.Conflict(gtahud::Defaults())) {
            Call("saved(false)");
            return;
        }
        auto s = next.Encode();
        std::wstring value(s.begin(), s.end());
        if (!WritePrivateProfileStringW(L"Bastion", L"Profile1", value.c_str(), path.c_str())) {
            Call("saved(false)");
            return;
        }
        gtahud::settings = next;
        gtahud::ApplyAudio();
        Call("saved(true)");
    }
}

void Tick(bool hud) {
    const auto now = GetTickCount();
    if (loading && (hud || now - started > 30000 || samp::GetGameState() == samp::kStateConnected)) Dismiss();
    if (!ready) return;
    if (menu && (!hud || !gtahud::Playing() || !browser::PageLoaded())) Close();
    if (menu && now - lastPosition > 250) Locate();
    if (!hud) return;
    int clock = gtahud::Clock(), stars = gtahud::Wanted();
    if (clock != previousTime || stars != previousStars) {
        previousTime = clock;
        previousStars = stars;
        Call("status(" + std::to_string(clock) + "," + std::to_string(stars) + ")");
    }
}
} // namespace desktop
