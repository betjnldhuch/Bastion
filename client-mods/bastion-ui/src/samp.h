#pragma once
#include <cstdint>
#include <string>

// Адреса внутри samp.dll для поддерживаемых версий клиента (из SAMP-API, MIT).
namespace samp {

struct Offsets {
    const char* name;
    uintptr_t dialogShow;     // CDialog::Show
    uintptr_t dialogHide;     // CDialog::Hide
    uintptr_t refDialog;      // CDialog* singleton
    uintptr_t refNetGame;     // CNetGame* singleton
    uintptr_t getRakClient;   // CNetGame::GetRakClient (0 — читать поле rakClientField)
    uintptr_t rakClientField; // смещение CNetGame::m_pRakClient
    uintptr_t refGame;        // CGame* singleton
    uintptr_t setCursorMode;  // CGame::SetCursorMode
    uintptr_t gameStateField; // смещение CNetGame::m_nGameState
};

// Ждёт samp.dll и определяет версию. false — версия не поддерживается.
bool Detect();
uintptr_t Base();
const Offsets& Get();
uint32_t EntryPoint();

void SetCursor(bool visible);
bool SendDialogResponse(int dialogId, int button, int listItem, const std::string& cp1251Text);
bool SendCommand(const std::string& cp1251Command);
bool SendMapMarker(int x, int y);

// Состояние подключения CNetGame (0.3.7: 9 — ждёт подключения, 13 — подключается,
// 14 — в игре, 15 — ждёт входа). -1 — нет CNetGame.
enum { kStateWaitConnect = 9, kStateConnecting = 13, kStateConnected = 14, kStateAwaitJoin = 15 };

// The server forgets /__bui on every disconnect, including a host restart.
// The client may have entered its own reconnect loop before the next Present.
enum class SessionStep { Keep, Reset, Reconnect, Expire };
constexpr bool Joining(int state) {
    return state == kStateWaitConnect || state == kStateConnecting || state == kStateAwaitJoin;
}
constexpr SessionStep CheckSession(int state, bool disconnected, bool armed, uint32_t elapsedMs) {
    if (state < 0 || Joining(state)) return SessionStep::Reset;
    if (disconnected)
        return armed && elapsedMs <= 30000 ? SessionStep::Reconnect : SessionStep::Reset;
    return armed && elapsedMs > 30000 ? SessionStep::Expire : SessionStep::Keep;
}

bool Disconnected();
int GetGameState();
void SetGameState(int state);

}  // namespace samp
