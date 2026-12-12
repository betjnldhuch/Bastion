#include <open.mp>

// Disposable one-player mode. No account, RP database or production scripts.
new Float:posX, Float:posY, lastTick, stepPhase;

main() {}

public OnGameModeInit()
{
    AddPlayerClass(0, 100.0, 200.0, 10.0, 0.0);
    print("LAB_READY");
    return 1;
}

public OnPlayerConnect(playerid)
{
    print("LAB_CONNECT");
    return 1;
}

public OnPlayerRequestClass(playerid, classid)
{
    return classid == 0;
}

public OnPlayerRequestSpawn(playerid)
{
    print("LAB_REQUEST");
    return 1;
}

public OnPlayerSpawn(playerid)
{
    posX = 100.0;
    posY = 200.0;
    lastTick = GetTickCount();
    stepPhase = 0;
    SetPlayerPos(playerid, posX, posY, 10.0);
    print("LAB_SPAWN");
    return 1;
}

public OnPlayerUpdate(playerid)
{
    if (GetPlayerState(playerid) != PLAYER_STATE_ONFOOT) return 0;
    new KEY:keys, ud, lr;
    GetPlayerKeys(playerid, keys, ud, lr);
    new now = GetTickCount();
    new elapsed = clamp(now - lastTick, 0, 50);
    lastTick = now;
    new Float:dx = float(clamp(lr, -128, 128)) / 128.0;
    new Float:dy = -float(clamp(ud, -128, 128)) / 128.0;
    new Float:length = floatsqroot(dx * dx + dy * dy);
    if (length > 1.0) { dx /= length; dy /= length; }
    posX += dx * 0.003 * elapsed;
    posY += dy * 0.003 * elapsed;
    SetPlayerPos(playerid, posX, posY, 10.0);
    if (!stepPhase && ud < 0 && !lr) { print("LAB_FORWARD"); stepPhase = 1; }
    else if (stepPhase == 1 && lr > 0 && !ud) { print("LAB_TURN"); stepPhase = 2; }
    else if (stepPhase == 2 && !lr && !ud) { print("LAB_STOP"); stepPhase = 3; }
    return 1;
}
