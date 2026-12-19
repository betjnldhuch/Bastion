// Побег из Бон-Каунти. В accounts хранится сама попытка до её разрешения.
// После перезапуска сервера прерванную погоню закрывает Pen_Load.
#define PB_RADIUS 3.5
#define PB_LEGS   5

// В каждой строке первая точка — выход за периметр, остальные нужно пройти пешком.
static const Float:gPBPath[][PB_LEGS+1][3] =
{
	{
		{185.0,2405.0,16.48}, {219.0,2414.0,16.95}, {248.0,2455.0,16.48},
		{299.0,2475.0,16.48}, {345.0,2498.0,16.48}, {395.0,2478.0,16.48}
	},
	{
		{112.0,2332.0,17.87}, {65.0,2294.0,21.66}, {-48.0,2280.0,39.38},
		{-205.0,2256.0,30.99}, {-310.0,2230.0,49.56}, {-380.0,2225.0,42.09}
	}
};

enum E_PB
{
	pbOwner, pbOffer, pbOfferAt, pbRoute, pbStep, pbDeadline, pbStart, bool:pbHeard
}
static gPB[MAX_PLAYERS][E_PB];

static PB_Spot(route) { return route == 1 ? PM_TUNNEL : PM_FREIGHT; }
static PB_Prep(route) { return route == 1 ? 24 : 12; }
static PB_Time(route) { return route == 1 ? 85 : 165; }

static bool:PB_OwnPoint(p)
{
	new route = gPB[p][pbRoute]-1, step = gPB[p][pbStep];
	if (route < 0 || route >= sizeof gPBPath || step < 1 || step > PB_LEGS) return false;
	new Float:x, Float:y, Float:z, Float:radius;
	if (!IsPlayerCheckpointActive(p) || !GetPlayerCheckpoint(p,x,y,z,radius)) return false;
	return floatabs(x-gPBPath[route][step][0]) < 0.02 && floatabs(y-gPBPath[route][step][1]) < 0.02
		&& floatabs(z-gPBPath[route][step][2]) < 0.02 && floatabs(radius-PB_RADIUS) < 0.02;
}

stock Breakout_Reset(playerid)
{
	if (IsPlayerConnected(playerid) && gPB[playerid][pbOwner] == Player[playerid][pDbId])
	{
		if (PB_OwnPoint(playerid)) DisablePlayerCheckpoint(playerid);
		if (GetPlayerDialogID(playerid) == DIALOG_PEN_ESCAPE) HidePlayerDialog(playerid);
		if (gPB[playerid][pbRoute] && !gPB[playerid][pbStep] && !Player[playerid][pCuffed] && !Wound_IsWounded(playerid))
			ClearAnimations(playerid);
	}
	static const empty[E_PB];
	gPB[playerid] = empty;
}

stock bool:Breakout_Menu(playerid)
{
	new p = playerid;
	if (!Prison_IsInmate(p) || Admin_IsInAJail(p)) return SendClientMessage(p,COLOR_GREY,"Побег доступен заключённым федеральной тюрьмы.");
	if (Pen_Escaping(p)) return SendClientMessage(p,COLOR_GREY,"Побег уже начался. Следи за отсчётом и красными метками.");
	gPB[p][pbOffer] = 0;
	new wait = Pen_EscapeWait(p);
	if (wait > 0) return SendClientMessage(p,COLOR_GREY,"После прошлой попытки охрана начеку ещё %d мин. %02d сек.",wait/60,wait%60);
	new route = PrMap_Near(p,PM_TUNNEL) ? 1 : (PrMap_Near(p,PM_FREIGHT) ? 2 : 0);
	if (!route || !(Pen_Items(p)&1))
		return ShowPlayerDialog(p,DIALOG_HELP,DIALOG_STYLE_MSGBOX,"Два пути из Бон-Каунти",
			"Сдай три наряда и купи рабочий пропуск в лавке за 3 жетона.\nЗаверши смену через /pwork. У точки выхода нажми ALT или введи /escape.\n\n{FFCA62}Коллектор на севере двора{FFFFFF}\nДолгая подготовка. Охрана услышит шум. Короткий рывок к аэродрому.\n\n{FFCA62}Машина снабжения на юго-востоке{FFFFFF}\nТихий выезд за периметр. Длинный путь через холмы к Лас-Брухас.",
			"Закрыть","");
	if (!Pen_CanVisit(p) || GetPlayerState(p) != PLAYER_STATE_ONFOOT)
		return SendClientMessage(p,COLOR_GREY,"Закончи работу или свидание и дождись открытия камер.");
	new prep = PB_Prep(route)-Hall_Bonus(p);
	if (Pen_ToCount() <= prep+1)
		return SendClientMessage(p,COLOR_GREY,"До переклички не хватит времени. Дождись открытия камер.");
	gPB[p][pbOwner] = Player[p][pDbId];
	gPB[p][pbOffer] = route;
	gPB[p][pbOfferAt] = gettime();
	return ShowPlayerDialog(p,DIALOG_PEN_ESCAPE,DIALOG_STYLE_MSGBOX,route == 1 ? ("Коллектор • аэродром") : ("Фургон • Лас-Брухас"),
		"%s\nОставайся на месте %d сек. Затем беги через %d меток за %d сек.\n\nПонадобится один пропуск. Новая попытка через %d мин.\nПри успехе — свобода и 6 звёзд розыска.\nЗа провал, посадку в транспорт или выход из игры +%d мин. к сроку.",
		"Рискнуть","Отмена",route == 1 ? ("Сними решётку. Охрана услышит шум до выхода.") : ("Спрячься в кузове. Тревогу поднимут за КПП."),
		prep,PB_LEGS,PB_Time(route),PRISON_ESCAPE_COOLDOWN/60,PRISON_ESCAPE_FAIL_ADD);
}

stock bool:Breakout_Dialog(playerid,response,listitem)
{
	#pragma unused listitem
	new p = playerid, route = gPB[p][pbOffer];
	gPB[p][pbOffer] = 0;
	if (!response || !route || Pen_Escaping(p)) return true;
	if (gPB[p][pbOwner] != Player[p][pDbId] || gettime()-gPB[p][pbOfferAt] > 25
		|| !Pen_CanVisit(p) || !PrMap_Near(p,PB_Spot(route)) || GetPlayerState(p) != PLAYER_STATE_ONFOOT
		|| IsPlayerCheckpointActive(p) || Pen_EscapeWait(p) > 0 || !(Pen_Items(p)&1))
		return SendClientMessage(p,COLOR_GREY,"Условия изменились. Проверь пропуск и подойди к выходу ещё раз.");
	new prep = PB_Prep(route)-Hall_Bonus(p);
	if (Pen_ToCount() <= prep+1)
		return SendClientMessage(p,COLOR_GREY,"Скоро перекличка. Попытка не начата, пропуск остался у тебя.");
	if (!Pen_BeginEscape(p,route)) return SendClientMessage(p,COLOR_GREY,"Не удалось начать побег. Пропуск сохранён.");
	PrWork_Stop(p);
	gPB[p][pbRoute] = route;
	gPB[p][pbDeadline] = gettime()+prep;
	Hall_Assisted(p);
	PrStaff_Log(INVALID_PLAYER_ID,p,route == 1 ? ("Попытка побега через коллектор") : ("Попытка побега в фургоне"));
	if (route == 1) ApplyAnimation(p,"BOMBER","BOM_Plant_Loop",4.1,true,false,false,false,0,SYNC_ALL);
	else ApplyAnimation(p,"MISC","pickup_box",4.1,true,false,false,false,0,SYNC_ALL);
	SendClientMessage(p,COLOR_YELLOW,"%s Не отходи от места %d сек.",route == 1 ? ("Расшатай крепления решётки.") : ("Укройся за ящиками."),prep);
	return true;
}

stock Breakout_Fail(playerid,bool:bringBack)
{
	if (!Pen_Escaping(playerid)) return;
	new p = playerid, msg[144], bool:outdoors = gPB[p][pbStep] != 0;
	Breakout_Reset(p);
	Pen_FailEscape(p);
	PrStaff_Log(INVALID_PLAYER_ID,p,"Побег сорван. К сроку добавлено 15 мин.");
	format(msg,sizeof msg,"[Бон-Каунти] Побег %s [%d] сорван. Срок увеличен на %d мин.",GetRPName(p),p,PRISON_ESCAPE_FAIL_ADD);
	Prison_MessageGuards(msg);
	if (outdoors) Faction_MessageLaw(msg);
	if (!IsPlayerConnected(p)) return;
	SendClientMessage(p,COLOR_RED,"Побег сорван. К сроку +%d мин. Осталось %d мин.",PRISON_ESCAPE_FAIL_ADD,Pen_Remaining(p));
	if (bringBack)
	{
		// После задержания снаружи охранник не сможет снять наручники через стену.
		Faction_Uncuff(p);
		Pen_Return(p);
	}
}

static PB_SendLocation(p)
{
	new msg[144], route = gPB[p][pbRoute], step = gPB[p][pbStep];
	format(msg,sizeof msg,"[Побег] %s [%d] замечен %s. Перехватить пешком, задержание /cuff %d.",
		GetRPName(p),p,route == 1 ? ((step == 1) ? ("у северной стены") : ("на взлётной полосе")) : ((step == 1) ? ("у западной стены") : ("в холмах к Лас-Брухас")),p);
	Prison_MessageGuards(msg);
	Faction_MessageLaw(msg);
}

static PB_Next(p)
{
	new route = gPB[p][pbRoute]-1, step = ++gPB[p][pbStep];
	gPB[p][pbStart] = GetTickCount();
	if (!SetPlayerCheckpoint(p,gPBPath[route][step][0],gPBPath[route][step][1],gPBPath[route][step][2],PB_RADIUS))
	{
		Breakout_Fail(p,true);
		return;
	}
	if (step == 1 || step == 3) PB_SendLocation(p);
	PlayerPlaySound(p,1057,0.0,0.0,0.0);
	if (step == PB_LEGS) SendClientMessage(p,COLOR_YELLOW,"Последний рывок! Ещё одна метка, и погоня окончена.");
}

static PB_Launch(p)
{
	new route = gPB[p][pbRoute]-1;
	Pen_Alarm(45);
	ClearAnimations(p);
	SetPlayerInterior(p,0);
	SetPlayerVirtualWorld(p,0);
	SetPlayerPos(p,gPBPath[route][0][0],gPBPath[route][0][1],gPBPath[route][0][2]);
	SetPlayerFacingAngle(p,route == 0 ? 281.0 : 129.0);
	SetCameraBehindPlayer(p);
	gPB[p][pbDeadline] = gettime()+PB_Time(route+1);
	SendClientMessage(p,COLOR_RED,"Тревога! %s Беги по меткам. Не садись в транспорт.",route == 0 ? ("Впереди аэродром.") : ("Держись в холмах."));
	PB_Next(p);
}

static bool:PB_Fit(p)
{
	return gPB[p][pbOwner] == Player[p][pDbId] && Prison_IsInmate(p) && Player[p][pJail] > 0
		&& GetPlayerState(p) == PLAYER_STATE_ONFOOT && !Player[p][pCuffed] && !Player[p][pDied]
		&& !Wound_IsWounded(p) && !Kidnap_IsTied(p) && !Admin_IsInAJail(p) && !Admin_IsSpectating(p);
}

static Float:PB_Length(route,step)
{
	new Float:dx = gPBPath[route][step][0]-gPBPath[route][step-1][0];
	new Float:dy = gPBPath[route][step][1]-gPBPath[route][step-1][1];
	return floatsqroot(dx*dx+dy*dy);
}

static bool:PB_InPursuit(p)
{
	if (!PB_Fit(p) || gettime() >= gPB[p][pbDeadline] || !PB_OwnPoint(p)
		|| GetPlayerVirtualWorld(p) != 0 || GetPlayerInterior(p) != 0) return false;
	new r = gPB[p][pbRoute]-1, step = gPB[p][pbStep];
	return IsPlayerInRangeOfPoint(p,PB_Length(r,step)+55.0,gPBPath[r][step][0],gPBPath[r][step][1],gPBPath[r][step][2]);
}

stock Breakout_Tick(playerid)
{
	new p = playerid;
	if (!Pen_Escaping(p)) return;
	new left = gPB[p][pbDeadline]-gettime(), route = gPB[p][pbRoute];
	if (gPB[p][pbStep])
	{
		if (!PB_InPursuit(p)) { Breakout_Fail(p,true); return; }
		GameTextForPlayer(p,"~r~%d:%02d ~w~%d/%d",1100,4,left/60,left%60,gPB[p][pbStep],PB_LEGS);
		if (left <= 5) PlayerPlaySound(p,1056,0.0,0.0,0.0);
		return;
	}
	if (!PB_Fit(p) || !route || Pen_Locked() || Pen_IsIsolated(p) || GetPlayerVirtualWorld(p) != Pen_World(p)
		|| !PrMap_Near(p,PB_Spot(route),2.5) || IsPlayerCheckpointActive(p))
	{
		Breakout_Fail(p,true);
		return;
	}
	if (left <= 0) { PB_Launch(p); return; }
	if (route == 1 && left <= 10 && !gPB[p][pbHeard])
	{
		gPB[p][pbHeard] = true;
		new msg[144];
		format(msg,sizeof msg,"[Бон-Каунти] Блок %02d. В коллекторе слышен скрежет. Проверьте север двора!",Pen_World(p)-PR_WORLD+1);
		Prison_MessageGuards(msg);
		SendClientMessage(p,COLOR_RED,"Заскрежетала решётка! Охрана услышала шум.");
	}
	GameTextForPlayer(p,"~y~%d",1100,4,left);
	if (left <= 3) PlayerPlaySound(p,1056,0.0,0.0,0.0);
}

stock bool:Breakout_Checkpoint(playerid)
{
	new p = playerid;
	if (!Pen_Escaping(p) || !PB_OwnPoint(p)) return false;
	new route = gPB[p][pbRoute]-1, step = gPB[p][pbStep];
	// Проверка на сервере. Скорость с запасом на рассинхрон и оба радиуса меток.
	if (!PB_InPursuit(p) || !IsPlayerInRangeOfPoint(p,PB_RADIUS+1.5,gPBPath[route][step][0],gPBPath[route][step][1],gPBPath[route][step][2])
		|| float(GetTickCount()-gPB[p][pbStart])*0.015 + 11.0 < PB_Length(route,step))
	{
		Breakout_Fail(p,true);
		return true;
	}
	DisablePlayerCheckpoint(p);
	if (step < PB_LEGS)
	{
		PB_Next(p);
		return true;
	}
	PrStaff_Log(INVALID_PLAYER_ID,p,route == 0 ? ("Ушёл от погони на аэродроме") : ("Ушёл от погони у Лас-Брухас"));
	Pen_Clear(p);
	SetPlayerSkin(p,Player[p][pSkin]);
	Player[p][pWanted] = 6;
	SetPlayerWantedLevel(p,6);
	Account_Save(p);
	GameTextForPlayer(p,"~g~ESCAPED!",3000,4);
	PlayerPlaySound(p,1058,0.0,0.0,0.0);
	SendClientMessage(p,COLOR_RED,"Ты оторвался от погони! Тебя ищет полиция. Розыск — 6 звёзд.");
	new msg[144];
	format(msg,sizeof msg,"[Побег] %s [%d] скрылся. Объявлен в розыск — 6 звёзд.",GetRPName(p),p);
	Prison_MessageGuards(msg);
	Faction_MessageLaw(msg);
	return true;
}
