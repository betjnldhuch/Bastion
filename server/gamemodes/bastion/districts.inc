// Общие проверки уличных сделок. В открытом диалоге игрок мог сменить мир или состояние.
stock bool:District_Ready(playerid)
{
	return IsPlayerConnected(playerid) && Player[playerid][pLogged] && !Spawns_LoginPending(playerid)
		&& !Player[playerid][pCuffed] && !Player[playerid][pJail] && !Prison_IsInmate(playerid)
		&& !Admin_IsInAJail(playerid) && !Admin_IsSpectating(playerid)
		&& !Kidnap_IsTied(playerid) && !Wound_IsWounded(playerid)
		&& (GetPlayerState(playerid) == PLAYER_STATE_ONFOOT || GetPlayerState(playerid) == PLAYER_STATE_DRIVER);
}

stock bool:District_Street(playerid)
{
	return District_Ready(playerid) && GetPlayerInterior(playerid) == 0 && GetPlayerVirtualWorld(playerid) == 0;
}

// Вызывать внутри транзакции. Защита от устаревшей цены, владельца или повторного ответа.
stock bool:District_Change(const query[])
{
	if (!CityProperty_Exec(query)) return false;
	new DBResult:r = DB_ExecuteQuery(gDB, "SELECT changes()");
	if (r == DBResult:0) return false;
	new changed = DB_GetFieldInt(r, 0);
	DB_FreeResultSet(r);
	return changed == 1;
}

// Сначала сохраняем новый баланс в той же транзакции, после COMMIT синхронизируем через GiveMoney.
stock bool:District_Balance(playerid, delta)
{
	new cash = GetMoney(playerid), query[128];
	if ((delta > 0 && cash > cellmax - delta) || (delta < 0 && cash < -delta)) return false;
	format(query, sizeof query, "UPDATE accounts SET money=%d WHERE id=%d", cash + delta, Player[playerid][pDbId]);
	return District_Change(query);
}

stock bool:District_Finish(bool:ok)
{
	if (ok && CityProperty_Exec("COMMIT")) return true;
	CityProperty_Exec("ROLLBACK");
	return false;
}

stock bool:District_Gps(playerid, const markers[], count, const title[])
{
	new Float:x, Float:y, Float:z, Float:best = 99999.0, nearest = -1;
	for (new i; i < count; i++)
	{
		new m = markers[i];
		if (!Marker_GetPos(m,x,y,z) || !Marker_VisibleTo(playerid,m) || Marker_GetWorld(m) || Marker_GetInterior(m)) continue;
		new Float:d = GetPlayerDistanceFromPoint(playerid,x,y,z);
		if (d < best) { best = d; nearest = m; }
	}
	if (!Marker_GetPos(nearest,x,y,z)) return SendClientMessage(playerid,COLOR_GREY,"Нет доступных точек.");
	Gps_SetPoint(playerid,x,y,z,title);
	return true;
}

stock District_BusinessIcon(kind)
{
	switch (kind)
	{
		case BIZ_BAR, BIZ_CLUB: return 49;
		case BIZ_GUNS: return 6;
		case BIZ_CASINO: return 25;
		case BIZ_FUEL: return 13;
		case BIZ_FASTFOOD: return 10;
	}
	return 24;
}
