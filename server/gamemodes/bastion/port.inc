// Парный рейс. Ноль означает отсутствие связи, остальные значения — ID + 1.
static gPortBatch[MAX_PLAYERS], gPortTTL[MAX_PLAYERS];
static gPortPeer[MAX_PLAYERS], gPortSince[MAX_PLAYERS], gPortBoxes[MAX_PLAYERS];

static Port_Unlink(p)
{
	new q = gPortPeer[p] - 1;
	gPortPeer[p] = 0;
	gPortBoxes[p] = 0;
	if (q >= 0) {
		gPortPeer[q] = 0;
		gPortBoxes[q] = 0;
	}
	return q;
}

stock Port_Cancel(p)
{
	new q = Port_Unlink(p);
	if (q < 0) return;
	if (Player[p][pWorking]) Job_Clear(q);
	SendClientMessage(q, COLOR_GREY, "Парный рейс отменён. Уже заработанные деньги сохранены.");
}

static bool:Port_Pending(p)
{
	if (gPortPeer[p] && !Player[p][pWorking] && GetTickCount() - gPortSince[p] >= gPortTTL[p])
		Port_Unlink(p);
	return gPortPeer[p] != 0;
}

static bool:Port_Near(p)
{
	return !GetPlayerInterior(p) && !GetPlayerVirtualWorld(p)
		&& IsPlayerInRangeOfPoint(p, 12.0, LOADER_DROP_X, LOADER_DROP_Y, LOADER_DROP_Z);
}

static bool:Port_Ready(d, l)
{
	return Player[d][pLogged] && Player[l][pLogged] && !Player[d][pWorking] && !Player[l][pWorking]
		&& Player[d][pJob] == JOB_TRUCKER && Player[l][pJob] == JOB_LOADER
		&& Jobs_InOwnVehicle(d) && Licenses_Has(d, LIC_CAR) && GetPlayerState(l) == PLAYER_STATE_ONFOOT
		&& Port_Near(d) && Port_Near(l);
}

stock bool:Cmd_Port(p)
{
	Gps_SetPoint(p, LOADER_DROP_X, LOADER_DROP_Y, LOADER_DROP_Z, "Склад порта");
	return SendClientMessage(p, COLOR_WHITE, "У склада до начала смены дальнобойщик приглашает грузчика через /jobinvite [ID].");
}

stock bool:Cmd_PortNo(p)
{
	if (!Port_Pending(p) || Player[p][pWorking]) return SendClientMessage(p, COLOR_GREY, "Нет приглашения. Завершить смену: /work.");
	Port_Cancel(p);
	return SendClientMessage(p, COLOR_WHITE, "Приглашение отменено.");
}

stock bool:Cmd_PortYes(l)
{
	if (!Port_Pending(l) || Player[l][pWorking] || Player[l][pJob] != JOB_LOADER)
		return SendClientMessage(l, COLOR_GREY, "Нет приглашения грузчику.");
	new d = gPortPeer[l] - 1;
	if (!Port_Ready(d, l)) {
		Port_Cancel(l);
		return SendClientMessage(l, COLOR_GREY, "Вернитесь к складу и повторите приглашение.");
	}
	Player[d][pWorking] = Player[l][pWorking] = 1;
	Player[d][pWorkVehicle] = GetPlayerVehicleID(d);
	Player[d][pWorkStep] = WS_PORT_WAIT;
	Player[l][pWorkStep] = 1;
	DisablePlayerCheckpoint(d);
	Jobs_Checkpoint(l, LOADER_TAKE_X, LOADER_TAKE_Y, LOADER_TAKE_Z, 1.5);
	SendClientMessage(d, COLOR_YELLOW, "Оставайся за рулём у склада до конца погрузки. Отмена: /work.");
	return SendClientMessage(l, COLOR_YELLOW, "Иди по маркерам. Ящиков: %d. Отмена: /work.", gPortBatch[l]);
}

stock bool:Cmd_JobInvite(p, const params[])
{
	new pos, arg[16], extra[2];
	if (!NextParam(params, pos, arg) || NextParam(params, pos, extra))
		return SendClientMessage(p, COLOR_WHITE, "/jobinvite ID — пригласить, /jobinvite yes — принять, /jobinvite no — отказаться или отозвать.");
	if (!strcmp(arg, "yes", true)) return Cmd_PortYes(p);
	if (!strcmp(arg, "no", true)) return Cmd_PortNo(p);
	if (!IsNumeric(arg) || strlen(arg) > 4)
		return SendClientMessage(p, COLOR_GREY, "Укажи ID грузчика или ответь /jobinvite yes либо /jobinvite no.");
	pos = 0;
	new l = NextPlayerParam(arg, pos);
	if (l == INVALID_PLAYER_ID || l == p || !Port_Ready(p, l))
		return SendClientMessage(p, COLOR_GREY, "/jobinvite [ID грузчика] у склада в порту. Водитель с правами в рабочей машине, грузчик пешком. Оба вне смены.");
	if (Port_Pending(p) || Port_Pending(l))
		return SendClientMessage(p, COLOR_GREY, "Уже есть приглашение. Подожди или отмени своё через /jobinvite no.");
	gPortPeer[p] = l + 1;
	gPortPeer[l] = p + 1;
	gPortBatch[l] = Cfg(CFG_PORT_BATCH);
	gPortTTL[p] = gPortTTL[l] = Cfg(CFG_PORT_INVITE) * 1000;
	gPortSince[p] = gPortSince[l] = GetTickCount();
	SendClientMessage(l, COLOR_YELLOW, "Дальнобойщик %s [%d] зовёт в рейс. Ящиков: %d. /jobinvite yes или /jobinvite no за %d сек.", GetRPName(p), p, gPortBatch[l], gPortTTL[l] / 1000);
	return SendClientMessage(p, COLOR_GREEN, "Приглашение отправлено. Жди у склада %d сек. Отмена: /jobinvite no.", gPortTTL[p] / 1000);
}

stock bool:Port_Checkpoint(p)
{
	new step = Player[p][pWorkStep];
	if (Player[p][pJob] == JOB_TRUCKER) {
		if (step == WS_PORT_WAIT) return true;
		if (step != WS_PORT_ROUTE) return false;
		new t = gJobTarget[p];
		if (!Jobs_InOwnVehicle(p) || GetPlayerVehicleID(p) != Player[p][pWorkVehicle]
			|| GetPlayerInterior(p) || GetPlayerVirtualWorld(p)
			|| !IsPlayerInRangeOfPoint(p, 9.0, gCityPoints[t][0], gCityPoints[t][1], gCityPoints[t][2])) {
			SendClientMessage(p, COLOR_GREY, "Доставь партию на том же грузовике к маркеру.");
			return true;
		}
		new dist = floatround(Jobs_Distance(gJobFromX[p], gJobFromY[p], gCityPoints[t][0], gCityPoints[t][1]));
		new base = TRUCK_PAY_BASE + dist * TRUCK_PAY_PER_100M / 100;
		new Float:hp;
		GetVehicleHealth(GetPlayerVehicleID(p), hp);
		if (hp < 600.0) {
			base /= 2;
			SendClientMessage(p, COLOR_ORANGE, "Грузовик повреждён. Оплата снижена вдвое.");
		}
		Job_Clear(p);
		new pay = Job_Pay(p, base);
		SendClientMessage(p, COLOR_GREEN, "Партия доставлена (%d м): +$%d. Рейс завершён.", dist, pay);
		return true;
	}
	if (Player[p][pJob] != JOB_LOADER || !gPortPeer[p]) return false;
	if (GetPlayerState(p) != PLAYER_STATE_ONFOOT || GetPlayerVirtualWorld(p) || GetPlayerInterior(p)) return true;
	if (step == 1) return !IsPlayerInRangeOfPoint(p, 2.0, LOADER_TAKE_X, LOADER_TAKE_Y, LOADER_TAKE_Z);
	if (step != 2 || !IsPlayerInRangeOfPoint(p, 2.0, LOADER_DROP_X, LOADER_DROP_Y, LOADER_DROP_Z)) return true;
	new d = gPortPeer[p] - 1;
	if (!Port_Near(d) || !Jobs_InOwnVehicle(d) || GetPlayerVehicleID(d) != Player[d][pWorkVehicle]) {
		SendClientMessage(p, COLOR_GREY, "Дождись грузовика у склада и снова войди в маркер.");
		SendClientMessage(d, COLOR_GREY, "Вернись за рулём грузовика к складу.");
		return true;
	}
	Player[p][pWorkStep] = 1;
	new count = ++gPortBoxes[p];
	if (count == gPortBatch[p]) {
		Port_Unlink(p);
		Job_Clear(p);
		new t = Jobs_RandomCityPoint(d);
		gJobTarget[d] = t;
		new Float:z;
		GetPlayerPos(d, gJobFromX[d], gJobFromY[d], z);
		Player[d][pWorkStep] = WS_PORT_ROUTE;
		Jobs_Checkpoint(d, gCityPoints[t][0], gCityPoints[t][1], gCityPoints[t][2], 8.0);
		SendClientMessage(d, COLOR_YELLOW, "Партия загружена. Доставь её по маркеру на этом грузовике.");
		SendClientMessage(p, COLOR_GREEN, "Погрузка завершена. Можно брать новую смену.");
	} else {
		SetPlayerSpecialAction(p, SPECIAL_ACTION_NONE);
		RemovePlayerAttachedObject(p, JOB_OBJECT_SLOT);
		Jobs_Checkpoint(p, LOADER_TAKE_X, LOADER_TAKE_Y, LOADER_TAKE_Z, 1.5);
		SendClientMessage(d, COLOR_WHITE, "Погрузка: %d/%d.", count, gPortBatch[p]);
	}
	new pay = Job_Pay(p, LOADER_PAY);
	SendClientMessage(p, COLOR_GREEN, "Ящик %d/%d передан: +$%d.", count, gPortBatch[p], pay);
	return true;
}

stock Port_OnVehicleSpawn(vehicleid)
{
	if (Jobs_GetVehicleJob(vehicleid) != JOB_TRUCKER) return;
	for (new p = 0; p < MAX_PLAYERS; p++) {
		if (!Player[p][pWorking] || Player[p][pJob] != JOB_TRUCKER || Player[p][pWorkVehicle] != vehicleid) continue;
		if (Player[p][pWorkStep] != WS_PORT_WAIT && Player[p][pWorkStep] != WS_PORT_ROUTE) continue;
		Job_Stop(p);
		SendClientMessage(p, COLOR_GREY, "Грузовик возвращён в парк. Парный рейс отменён.");
	}
}
