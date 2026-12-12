// Included only in the temporary test copy of rp.pwn. The server owns XYZ.
new Float:labX[MAX_PLAYERS], Float:labY[MAX_PLAYERS], Float:labZ[MAX_PLAYERS];
new labTick[MAX_PLAYERS], bool:labSpawned[MAX_PLAYERS];

stock LabSpawn(playerid)
{
    GetPlayerPos(playerid, labX[playerid], labY[playerid], labZ[playerid]);
    labTick[playerid] = GetTickCount();
    labSpawned[playerid] = true;
    SetPlayerPos(playerid, labX[playerid], labY[playerid], labZ[playerid]);
    printf("LAB_RP_SPAWN %d", playerid);
}

stock LabWalk(playerid)
{
    if (!labSpawned[playerid] || !Player[playerid][pLogged] ||
        GetPlayerState(playerid) != PLAYER_STATE_ONFOOT ||
        GetPlayerInterior(playerid) != 0 || GetPlayerVirtualWorld(playerid) != 0) return;
    new now = GetTickCount(), elapsed = clamp(now - labTick[playerid], 0, 50);
    labTick[playerid] = now;
    if (IsPlayerControllable(playerid) && GetPlayerDialogID(playerid) == INVALID_DIALOG_ID)
    {
        new KEY:keys, ud, lr;
        GetPlayerKeys(playerid, keys, ud, lr);
        new Float:dx = float(clamp(lr, -128, 128)) / 128.0;
        new Float:dy = -float(clamp(ud, -128, 128)) / 128.0;
        new Float:length = floatsqroot(dx * dx + dy * dy);
        if (length > 1.0) { dx /= length; dy /= length; }
        labX[playerid] += dx * 0.003 * elapsed;
        labY[playerid] += dy * 0.003 * elapsed;
    }
    SetPlayerPos(playerid, labX[playerid], labY[playerid], labZ[playerid]);
}
