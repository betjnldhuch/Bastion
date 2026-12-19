forward bool:Hall_Held(p);
forward bool:Hall_Alt(p);
forward bool:Hall_Command(p,const cmd[],const params[]);
// Bone County. Срок и прогресс хранятся в одной строке accounts.
// pJail=1 при истёкшем времени и долге по работе сохраняет запреты старых систем.
#define PEN_KPZ     Cfg(CFG_PEN_KPZ)
#define PEN_JOBS    Cfg(CFG_PEN_JOBS)
#define PEN_BLOCK   (PM_BAYS * 2)
#define PEN_CHECK   480
#define PEN_LOCK    45

enum E_PEN
{
	pnQueue, pnSeconds, pnQuota, pnDone, pnTokens, pnItems, pnSolitary, pnCooldown,
	pnAttempt, pnDue, pnLawyer, pnLaw, pnActive, pnSlot, pnMeal, pnMed, pnRest, pnGym
}
static gPen[MAX_PLAYERS][E_PEN];
static bool:gPenReady, bool:gPenLocked;
static gPenAlarm, gPenCycle;
static bool:gPenBusy[MAX_PLAYERS];
static Float:gPenLast[MAX_PLAYERS][3];

stock bool:Pen_Enabled() { return gPenReady; }
stock bool:Pen_IsAlarm() { return gettime() < gPenAlarm; }
stock Pen_ToCount() { return max(0,PEN_CHECK-PEN_LOCK-gPenCycle); }
stock bool:Pen_Locked() { return Pen_IsAlarm() || gPenCycle >= PEN_CHECK - PEN_LOCK; }
stock Pen_Alarm(seconds) { gPenAlarm = gettime() + seconds; }
stock Pen_Quota(playerid) { return gPen[playerid][pnQuota]; }
stock Pen_Done(playerid) { return gPen[playerid][pnDone]; }
stock Pen_Tokens(playerid) { return gPen[playerid][pnTokens]; }
stock Pen_Items(playerid) { return gPen[playerid][pnItems]; }
stock Pen_Remaining(playerid) { return gPen[playerid][pnDue] ? 0 : Player[playerid][pJail]; }
stock bool:Pen_Escaping(playerid) { return gPen[playerid][pnAttempt] != 0; }
stock bool:Pen_IsIsolated(playerid) { return gPen[playerid][pnSolitary] > gettime(); }
stock Pen_World(playerid) { return gPen[playerid][pnSlot] < 0 ? 0 : PR_WORLD; }
stock Pen_Cell(playerid) { return gPen[playerid][pnSlot] % PEN_BLOCK / 2; }

static Pen_Label(spot, const text[])
{
	new Float:x, Float:y, Float:z;
	PrMap_Point(spot,x,y,z);
	Create3DTextLabel(text,0xF5D095FF,x,y,z+0.35,5.0,-1,true);
}

stock Pen_Init()
{
	if (Place_First(PL_CELL) != -1) { print("[Prison] Custom /place cell layout retained"); return; }
	static const columns[][] = {
		"pen_queue","pen_seconds","pen_quota","pen_done","pen_tokens","pen_items","pen_solitary",
		"pen_cooldown","pen_attempt","pen_due","pen_lawyer","pen_law","pen_active"
	};
	for (new n; n < sizeof columns; n++) DB_AddColumn("accounts",columns[n],"INTEGER NOT NULL DEFAULT 0");
	new DBResult:r = DB_ExecuteQuery(gDB,"SELECT pen_queue,pen_seconds,pen_quota,pen_done,pen_tokens,pen_items,pen_solitary,pen_cooldown,pen_attempt,pen_due,pen_lawyer,pen_law,pen_active FROM accounts LIMIT 0");
	if (r == DBResult:0) { print("[Prison] Schema unavailable"); return; }
	DB_FreeResultSet(r);
	if (!PrMap_Build()) { print("[Prison] Layout unavailable"); return; }
	gPenReady = true;
	PrStaff_Init();
	new Float:x, Float:y, Float:z;
	PrMap_Point(PM_GATE,x,y,z);
	new gateMarker = Marker_Create(MK_PRISON,0,"Тюрьма Бон-Каунти",1318,x,y,z,0,0,GPS_GOV);
	if (Marker_IsValid(gateMarker)) Marker_SetLabel(gateMarker,"КПП • Вход для посетителей\nALT — свидания и охрана | /prison");
	Create3DTextLabel("Служебный проезд • охрана на смене\nКПП и свидания — слева • ALT",0xF5D095FF,PM_GATE_X,PM_GATE_Y-1.0,18.75,12.0,0,true);
	for (new c; c<PM_BAYS; c++)
	{
		new sign[32];
		PrMap_Cell(c,x,y,z);
		format(sign,sizeof sign,"Камера %02d",c+1);
		Create3DTextLabel(sign,0xFFCE8BFF,x,y-2.0,z+0.85,8.0,-1,true);
	}
	Pen_Label(PM_WORK,"Бригадир\nALT | /pwork");
	Pen_Label(PM_DELIVERY,"Приёмка нарядов");
	Pen_Label(PM_SHOP,"Лавка • ALT");
	Pen_Label(PM_GUARD,"Пост охраны • ALT");
	Pen_Label(PM_ENTRY,"КПП • выход охраны • ALT");
	Pen_Label(PM_VISIT,"Свидания • ALT для выхода");
	Pen_Label(PM_GUEST,"Передачи • ALT");
	Pen_Label(PM_SEARCH,"Выход • ALT");
	Pen_Label(PM_CAMERA,"Видеонаблюдение • ALT");
	Pen_Label(PM_CANTEEN,"Столовая • ALT");
	Pen_Label(PM_MED,"Медпункт • ALT");
	Pen_Label(PM_GYM,"Тренировка • ALT");
	Pen_Label(PM_SHOWER,"Душевая • ALT");
	Pen_Label(PM_TUNNEL,"Решётка коллектора • /escape");
	Pen_Label(PM_FREIGHT,"Машина снабжения • /escape");
	Pen_Label(PM_COURT,"Баскетбол • ALT дважды | /ball");
	Pen_Label(PM_MARKET,"Кладовая • ALT | /pmarket");
	Create3DTextLabel("Общий сквер • вход свободный\nПомощь заключённому • ALT | /assistpen [id]",0xFFCE8BFF,204.65,2335.0,17.6,16.0,0,true);
	Create3DTextLabel("Зал ожидания • ALT\nРасписание и правила посещения",0xFFCE8BFF,184.0,2324.0,18.6,14.0,0,true);
	print("[Prison] Bone County ready");
}

stock bool:Pen_Save(p)
{
	if (!gPenReady || !Player[p][pDbId]) return false;
	new sql[512];
	format(sql,sizeof sql,"UPDATE accounts SET jail=%d,prison=%d,pen_queue=%d,pen_seconds=%d,pen_quota=%d,pen_done=%d,pen_tokens=%d,pen_items=%d,pen_solitary=%d,pen_cooldown=%d,pen_attempt=%d,pen_due=%d,pen_lawyer=%d,pen_law=%d,pen_active=%d WHERE id=%d",
		Player[p][pJail],Prison_IsInmate(p),gPen[p][pnQueue],gPen[p][pnSeconds],Pen_Quota(p),Pen_Done(p),
		Pen_Tokens(p),Pen_Items(p),gPen[p][pnSolitary],gPen[p][pnCooldown],gPen[p][pnAttempt],gPen[p][pnDue],
		gPen[p][pnLawyer],gPen[p][pnLaw],gPen[p][pnActive],Player[p][pDbId]);
	if (District_Change(sql)) return true;
	printf("[Prison] Failed to save account %d",Player[p][pDbId]);
	return false;
}

static Pen_Vacate(p)
{
	if (gPen[p][pnSlot] >= 0 && Prison_IsInmate(p)) gPenBusy[gPen[p][pnSlot]] = false;
	gPen[p][pnSlot] = -1;
}

stock Pen_Clear(p,bool:save = true)
{
	if (!gPenReady) return;
	Court_EndOffer(p);
	Law_ClearPass(p);
	Pen_Vacate(p);
	Prison_SetInmate(p,false);
	Breakout_Reset(p);
	PrWork_Stop(p);
	PrStaff_Reset(p);
	Hall_Reset(p);
	new cooldown = gPen[p][pnCooldown], points = gPen[p][pnLaw], active = gPen[p][pnActive];
	new empty[E_PEN];
	gPen[p] = empty;
	gPen[p][pnSlot] = -1;
	gPen[p][pnCooldown] = cooldown;
	gPen[p][pnLaw] = points;
	gPen[p][pnActive] = active;
	Player[p][pJail] = 0;
	if (save) Pen_Save(p);
}

stock Pen_Load(p)
{
	new empty[E_PEN];
	gPen[p] = empty;
	gPen[p][pnSlot] = -1;
	if (!gPenReady) return;
	PrStaff_Reset(p);
	Hall_Reset(p);
	GetPlayerPos(p,gPenLast[p][0],gPenLast[p][1],gPenLast[p][2]);
	new DBResult:r = DB_ExecuteQuery(gDB,"SELECT pen_queue,pen_seconds,pen_quota,pen_done,pen_tokens,pen_items,pen_solitary,pen_cooldown,pen_attempt,pen_due,pen_lawyer,pen_law,pen_active FROM accounts WHERE id=%d",Player[p][pDbId]);
	if (r == DBResult:0) return;
	if (DB_GetRowCount(r))
		for (new i; i < _:pnSlot; i++) gPen[p][E_PEN:i] = DB_GetFieldInt(r,i);
	DB_FreeResultSet(r);
	// Старые сроки без отметки об этапе остаются в своём учреждении без новой нормы.
	if (Player[p][pJail] <= 0)
	{
		if (gPen[p][pnQueue] || Pen_Quota(p) || gPen[p][pnLawyer] || Pen_Escaping(p) || gPen[p][pnSeconds] || Pen_Done(p) || Pen_Items(p) || gPen[p][pnDue] || gPen[p][pnSolitary]) Pen_Clear(p);
		return;
	}
	if (Pen_Escaping(p))
	{
		Pen_FailEscape(p);
	}
	Pen_Adjust(p);
}

stock Pen_Adjust(p,bool:extended = false)
{
	if (!gPenReady) return;
	if (extended || Player[p][pJail] > 1) gPen[p][pnDue] = 0;
	if (!Prison_IsInmate(p) && gPen[p][pnQueue] >= Player[p][pJail])
	{
		gPen[p][pnQueue] = 0;
		gPen[p][pnQuota] = 0;
	}
	Pen_Save(p);
}

stock Pen_Start(p, minutes, stars)
{
	if (!gPenReady) { Player[p][pJail] = minutes; return; }
	Job_Stop(p);
	Licenses_Abort(p);
	Gps_Clear(p);
	if (Prison_IsInmate(p)) SetPlayerSkin(p,Player[p][pSkin]);
	Pen_Clear(p,false);
	Player[p][pJail] = minutes;
	if (minutes >= PRISON_MIN_TERM)
	{
		gPen[p][pnQueue] = PEN_KPZ;
		gPen[p][pnQuota] = PEN_JOBS * (stars ? stars : min(6,(minutes+9)/10));
	}
	Pen_Save(p);
	SendClientMessage(p,COLOR_YELLOW,"КПЗ — %d мин. Тюрьма — %d мин. Работа — %d заданий. /prison",gPen[p][pnQueue] ? PEN_KPZ : minutes,gPen[p][pnQueue] ? minutes-PEN_KPZ : 0,Pen_Quota(p));
}

stock Pen_Warp(playerid,spot,world)
{
	new Float:x, Float:y, Float:z;
	PrMap_Point(spot,x,y,z);
	if (IsPlayerInAnyVehicle(playerid)) RemovePlayerFromVehicle(playerid,true);
	SetPlayerInterior(playerid,world ? PR_INT : 0);
	SetPlayerVirtualWorld(playerid,world);
	SetPlayerPos(playerid,x,y,z);
	PrMap_Stream(playerid);
	SetPlayerFacingAngle(playerid,spot == PM_VISIT ? 180.0 : 0.0);
	SetCameraBehindPlayer(playerid);
	Player[playerid][pHouseInside] = -1;
}

stock Pen_Return(p)
{
	if (!Prison_IsInmate(p) || Pen_Escaping(p)) return;
	if (gPen[p][pnSlot] == -1)
	{
		for (new i; i<MAX_PLAYERS; i++)
		{
			if (gPenBusy[i]) continue;
			gPen[p][pnSlot] = i;
			gPenBusy[i] = true;
			break;
		}
	}
	if (Admin_IsInAJail(p)) return;
	ResetPlayerWeapons(p);
	Player[p][pHouseInside] = -1;
	if (IsPlayerInAnyVehicle(p)) RemovePlayerFromVehicle(p,true);
	Faction_Uncuff(p);
	Inv_ResetMask(p);
	SetPlayerSkin(p,Docs_IsFemale(Player[p][pSkin]) ? 191 : 268);
	if (Pen_IsIsolated(p)) { Pen_Warp(p,PM_ISOLATION,Pen_World(p)); return; }
	new Float:x,Float:y,Float:z;
	PrMap_Cell(Pen_Cell(p),x,y,z);
	SetPlayerInterior(p,PR_INT);
	SetPlayerVirtualWorld(p,Pen_World(p));
	SetPlayerPos(p,x,y+(gPen[p][pnSlot]%2 ? 0.5 : -0.5),z);
	PrMap_Stream(p);
	SetPlayerFacingAngle(p,180.0);
	SetCameraBehindPlayer(p);
}

stock bool:Pen_Restore(playerid)
{
	if (!Prison_IsInmate(playerid)) return false;
	Pen_Interrupted(playerid);
	Pen_Return(playerid);
	return true;
}

stock bool:Pen_Release(playerid)
{
	new bool:inside = Prison_IsInmate(playerid);
	Faction_Uncuff(playerid);
	Pen_Clear(playerid);
	if (inside) SetPlayerSkin(playerid,Player[playerid][pSkin]);
	if (!Admin_IsInAJail(playerid))
	{
		if (!inside) return false;
		Pen_Warp(playerid,PM_RELEASE,0);
	}
	SendClientMessage(playerid,COLOR_GREEN,"Уголовный срок снят.");
	Account_Save(playerid);
	return true;
}

stock Pen_Free(playerid) { Jail_Release(playerid); }
stock Pen_Isolation(playerid,seconds)
{
	PrWork_Stop(playerid);
	PrStaff_Reset(playerid);
	gPen[playerid][pnSolitary] = seconds > 0 ? gettime()+min(seconds,120) : 0;
	Pen_Save(playerid);
	Pen_Return(playerid);
}

stock bool:Pen_CanWork(playerid)
{
	return Prison_IsInmate(playerid) && Player[playerid][pJail] && !Admin_IsInAJail(playerid)
		&& !Player[playerid][pCuffed] && !Player[playerid][pDied] && !Wound_IsWounded(playerid)
		&& !Kidnap_IsTied(playerid) && !Pen_IsIsolated(playerid) && !Pen_Escaping(playerid)
		&& !Pen_Locked() && !PrStaff_Visiting(playerid) && PrMap_Inside(playerid)
		&& GetPlayerVirtualWorld(playerid) == Pen_World(playerid);
}

stock bool:Pen_CanVisit(playerid) { return Pen_CanWork(playerid) && !PrWork_Active(playerid); }

stock bool:Pen_Reward(playerid)
{
	if (!Pen_CanWork(playerid)) return false;
	gPen[playerid][pnDone]++;
	gPen[playerid][pnTokens]++;
	if (Pen_Save(playerid))
	{
		SendClientMessage(playerid,COLOR_GREEN,"Наряд сдан. Работа %d/%d. Жетоны %d.",Pen_Done(playerid),Pen_Quota(playerid),Pen_Tokens(playerid));
		return true;
	}
	SendClientMessage(playerid,COLOR_RED,"Не удалось сохранить наряд. Сообщи администрации.");
	gPen[playerid][pnDone]--;
	gPen[playerid][pnTokens]--;
	return false;
}

stock bool:Pen_SetItems(playerid,mask)
{
	new old = Pen_Items(playerid);
	gPen[playerid][pnItems] = mask;
	if (Pen_Save(playerid)) return true;
	gPen[playerid][pnItems] = old;
	return false;
}

stock bool:Pen_Spend(playerid,amount,bool:escapeItem)
{
	if (!Pen_CanWork(playerid) || amount <= 0 || Pen_Tokens(playerid)<amount || (escapeItem && (Pen_Items(playerid)&1))) return false;
	gPen[playerid][pnTokens] -= amount;
	if (Pen_SetItems(playerid,Pen_Items(playerid) | (escapeItem ? 1 : 0))) return true;
	gPen[playerid][pnTokens] += amount;
	return false;
}

stock Pen_LawChance(p)
{
	if (gPen[p][pnLaw] >= 80) return Cfg(CFG_PEN_HIGH);
	if (gPen[p][pnLaw] >= 50) return Cfg(CFG_PEN_LOW);
	return 0;
}

stock bool:Pen_Leniency(officer,p)
{
	if (!gPenReady) return false;
	new chance = Pen_LawChance(p);
	if (!chance || random(100) >= chance)
	{
		gPen[p][pnLaw] = max(0,gPen[p][pnLaw] - 10);
		return false;
	}
	Account_Save(p);
	SendClientMessage(p,COLOR_GREEN,"Благодаря законопослушности тебя отпустили. Розыск снят.");
	SendClientMessage(officer,COLOR_YELLOW,"Задержанный освобождён за законопослушность. Премия за арест не начислена.");
	PrStaff_Log(officer,p,"Освобождение за законопослушность");
	return true;
}

// В зачёт идут только секунды движения вне розыска и наказаний.
static Pen_Active(p)
{
	if (Player[p][pWanted] || Admin_IsInAJail(p) || gPen[p][pnLaw] >= 100 || Player[p][pDied] || Admin_IsSpectating(p)) return;
	if (GetPlayerState(p) != PLAYER_STATE_ONFOOT && GetPlayerState(p) != PLAYER_STATE_DRIVER) return;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(p,x,y,z);
	if (floatabs(x-gPenLast[p][0])+floatabs(y-gPenLast[p][1])+floatabs(z-gPenLast[p][2]) < 0.4) return;
	gPenLast[p][0]=x;
	gPenLast[p][1]=y;
	gPenLast[p][2]=z;
	if (++gPen[p][pnActive] < 3600)
	{
		if (!(gPen[p][pnActive] % 300)) Pen_Save(p);
		return;
	}
	gPen[p][pnActive] = 0;
	gPen[p][pnLaw] = min(100,gPen[p][pnLaw]+2);
	Pen_Save(p);
	SendClientMessage(p,COLOR_GREEN,"Законопослушность +2. Теперь %d из 100.",gPen[p][pnLaw]);
}

stock Pen_EscapeWait(playerid) { return max(0,gPen[playerid][pnCooldown]-gettime()); }

stock bool:Pen_BeginEscape(playerid,route)
{
	if (route < 1 || route > 2 || !Pen_CanVisit(playerid) || !(Pen_Items(playerid)&1) || Pen_EscapeWait(playerid)) return false;
	new old = gPen[playerid][pnCooldown];
	gPen[playerid][pnAttempt] = route;
	gPen[playerid][pnCooldown] = gettime() + PRISON_ESCAPE_COOLDOWN;
	if (Pen_SetItems(playerid,Pen_Items(playerid)&~3)) return true;
	gPen[playerid][pnCooldown] = old;
	gPen[playerid][pnAttempt] = 0;
	return false;
}

stock Pen_FailEscape(playerid)
{
	if (!Pen_Escaping(playerid)) return;
	gPen[playerid][pnAttempt] = 0;
	Player[playerid][pJail] = Pen_Remaining(playerid) + PRISON_ESCAPE_FAIL_ADD;
	gPen[playerid][pnDue] = 0;
	Pen_Save(playerid);
}

stock Pen_Interrupted(p)
{
	if (!gPenReady) return;
	PrStaff_Reset(p);
	Hall_Reset(p);
	PrWork_Stop(p);
	if (Pen_Escaping(p)) Breakout_Fail(p,false);
	else Breakout_Reset(p);
}

stock Pen_Disconnect(p)
{
	if (!gPenReady) return;
	Pen_Interrupted(p);
	PrMap_ClearDetails(p);
	if (Player[p][pLogged]) Pen_Save(p);
	if (Prison_IsInmate(p)) Pen_Vacate(p);
	Prison_SetInmate(p,false);
}

static Pen_Transfer(p)
{
	Court_EndOffer(p);
	Law_ClearPass(p);
	Prison_SetInmate(p,true);
	Pen_Save(p);
	Pen_Return(p);
	PrStaff_Log(INVALID_PLAYER_ID,p,"Этап из КПЗ");
	SendClientMessage(p,COLOR_YELLOW,"Этап в Бон-Каунти. Осталось %d мин. и %d заданий. Меню /prison, работа /pwork.",Pen_Remaining(p),Pen_Quota(p));
	new line[144];
	format(line,sizeof line,"[Бон-Каунти] Поступил %s [%d]. Срок %d мин.",GetRPName(p),p,Pen_Remaining(p));
	Prison_MessageGuards(line);
}

static bool:Pen_Served(p)
{
	return gPen[p][pnDue] && Pen_Done(p)>=Pen_Quota(p) && !Pen_Escaping(p);
}

stock Pen_Countdown(p)
{
	if (gPen[p][pnDue])
	{
		if (Pen_Served(p)) Jail_Release(p);
		return;
	}
	if (++gPen[p][pnSeconds] < 60)
	{
		if (gPen[p][pnSeconds] == 30) Pen_Save(p);
		return;
	}
	gPen[p][pnSeconds] = 0;
	if (Player[p][pJail] <= 1)
	{
		gPen[p][pnDue] = 1;
		if (Pen_Served(p)) { Jail_Release(p); return; }
		if (Pen_Escaping(p)) SendClientMessage(p,COLOR_YELLOW,"Срок истёк во время побега. Заверши маршрут.");
		else SendClientMessage(p,COLOR_YELLOW,"Время вышло. Для освобождения заверши работу (%d/%d). Выбор задания — /pwork.",Pen_Done(p),Pen_Quota(p));
	}
	else
	{
		Player[p][pJail]--;
		if (gPen[p][pnQueue] > 0 && --gPen[p][pnQueue] == 0) { Pen_Transfer(p); return; }
		SendClientMessage(p,COLOR_GREY,"Осталось %d мин. Задания %d/%d. Подробности /prison.",Pen_Remaining(p),Pen_Done(p),Pen_Quota(p));
	}
	Pen_Save(p);
}

static Pen_Keep(p)
{
	if (!Prison_IsInmate(p))
	{
		if (gPen[p][pnSeconds] % 5 || Law_MayLeaveCell(p)) return;
		if (Place_First(PL_KPZ) != -1)
		{
			if (Place_Nearby(p,PL_KPZ,15.0) == -1) Jail_PutInCell(p);
		}
		else if (GetPlayerInterior(p) != JAIL_INTERIOR || GetPlayerVirtualWorld(p) != 0 || !IsPlayerInRangeOfPoint(p,15.0,JAIL_X,JAIL_Y,JAIL_Z)) Jail_PutInCell(p);
		return;
	}
	if (Pen_Escaping(p)) { Breakout_Tick(p); return; }
	PrWork_Tick(p);
	if (gPen[p][pnSolitary] && !Pen_IsIsolated(p))
	{
		gPen[p][pnSolitary] = 0;
		Pen_Save(p);
		Pen_Return(p);
		SendClientMessage(p,COLOR_GREEN,"Карцер закончен. Возвращайся к распорядку.");
		return;
	}
	if (PrMap_Inside(p) && GetPlayerVirtualWorld(p) == Pen_World(p))
	{
		new Float:x, Float:y, Float:z;
		GetPlayerPos(p,x,y,z);
		// Внутрь служебного сектора, карцера или гостевой половины через стену не пройти.
		if (Pen_IsIsolated(p))
		{
			if (x < PR_X+PM_ISO_EAST && y < PR_Y+PM_ISO_NORTH) return;
		}
		else if (Pen_Locked())
		{
			if (PrMap_InCell(p,Pen_Cell(p))) return;
		}
		else if (!(x<PR_X+PM_STAFF_EAST && y<PR_Y+PM_STAFF_NORTH) && !(x>=PR_X+PM_GUEST_WEST && y<PR_Y+PM_VISIT_WALL)) return;
	}
	PrWork_Stop(p);
	PrStaff_EndVisit(p);
	Pen_Return(p);
}

stock Pen_Second()
{
	gPenCycle = (gPenCycle + 1) % PEN_CHECK;
	new bool:changed = Pen_Locked() != gPenLocked;
	if (changed)
	{
		gPenLocked = Pen_Locked();
		PrMap_Lock(gPenLocked);
	}
	for (new p; p<MAX_PLAYERS; p++)
	{
		if (!IsPlayerConnected(p) || !Player[p][pLogged] || Spawns_LoginPending(p)) continue;
		PrMap_Stream(p);
		PrStaff_Tick(p);
		if (!Player[p][pJail]) { Pen_Active(p); continue; }
		Pen_Countdown(p);
		if (!Player[p][pJail] || Admin_IsInAJail(p) || Player[p][pDied] || GetPlayerState(p)==PLAYER_STATE_WASTED) continue;
		if (Prison_IsInmate(p))
		{
			if (changed && gPenLocked) SendClientMessage(p,COLOR_RED,"Блок закрыт. Заключённым вернуться в камеры.");
			else if (changed) SendClientMessage(p,COLOR_GREEN,"Камеры открыты. Бригадир принимает заявки на работу.");
			if (gPenCycle == PEN_CHECK - PEN_LOCK - 15) SendClientMessage(p,COLOR_YELLOW,"Через 15 секунд перекличка. Сдай наряд до закрытия камер на 45 секунд.");
		}
		Pen_Keep(p);
	}
	PrMap_GateTick();
	Hall_Tick();
}

static bool:Pen_Menu(p)
{
	if (Admin_IsInAJail(p)) return SendClientMessage(p,COLOR_GREY,"Деморган назначает администрация. Обычный срок учитывается отдельно.");
	if (!Player[p][pJail])
	{
		if (Prison_IsGuardOnDuty(p)) return PrStaff_Menu(p);
		new Float:x,Float:y,Float:z;
		PrMap_Point(PM_GATE,x,y,z);
		Gps_SetPoint(p,x,y,z,"Тюрьма Бон-Каунти");
		return SendClientMessage(p,COLOR_YELLOW,"КПП 01 • ALT, /visit [id]. Сквер 03 открыт всем. Законопослушность %d/100. Шанс избежать ареста %d%%.",gPen[p][pnLaw],Pen_LawChance(p));
	}
	new seconds = max(0,Pen_Remaining(p)*60-gPen[p][pnSeconds]);
	if (!Prison_IsInmate(p))
	{
		new wait = max(0,gPen[p][pnQueue]*60-gPen[p][pnSeconds]);
		return ShowPlayerDialog(p,DIALOG_HELP,DIALOG_STYLE_MSGBOX,"КПЗ • дело задержанного",
			"Осталось %d мин. %02d сек.\n%s %d мин. %02d сек.\nЗаданий в тюрьме %d\n\nАдвокат может предложить защиту через /free.\nАпелляция в суд — /appeal.\nЗаконопослушность %d/100.",
			"Закрыть","",seconds/60,seconds%60,wait ? ("До этапа") : ("Без этапа. До выхода"),wait ? wait/60 : seconds/60,wait ? wait%60 : seconds%60,Pen_Quota(p),gPen[p][pnLaw]);
	}
	new title[64];
	format(title,sizeof title,"Общий блок • камера %02d • осталось %d:%02d",Pen_Cell(p)+1,seconds/60,seconds%60);
	return ShowPlayerDialog(p,DIALOG_PEN_MENU,DIALOG_STYLE_LIST,title,
		"Наряды • выполнено %d из %d\nЛавка • %d жетонов\nЗапросить УДО у охраны 9+\nПлан побега\nРаспорядок • %s\nАдвокат и суд\nДействие рядом • ALT\nЖизнь блока • группировки и спорт",
		"Открыть","Закрыть",Pen_Done(p),Pen_Quota(p),Pen_Tokens(p),Pen_IsIsolated(p) ? ("карцер") : (Pen_Locked() ? ("закрыто") : ("камеры открыты")));
}

stock bool:Pen_Dialog(p,dialogid,response,listitem,const inputtext[])
{
	if (!gPenReady) return false;
	if (dialogid==DIALOG_HALL_ASSIST || dialogid==DIALOG_HALL_RADIO)
	{
		Hall_Response(p,dialogid,response,inputtext);
		return true;
	}
	if (dialogid==DIALOG_PEN_ESCAPE) return Breakout_Dialog(p,response,listitem);
	if (dialogid!=DIALOG_PEN_MENU)
		return PrWork_Dialog(p,dialogid,response,listitem,inputtext) || PrStaff_Dialog(p,dialogid,response,listitem,inputtext);
	if (!response || !Prison_IsInmate(p) || Admin_IsInAJail(p)) return true;
	switch (listitem)
	{
		case 0: PrWork_Menu(p);
		case 1: if (!PrShop_Menu(p)) SendClientMessage(p,COLOR_YELLOW,"Подойди к лавке в западной части двора и нажми ALT.");
		case 2: PrStaff_ParoleRequest(p);
		case 3: Breakout_Menu(p);
		case 4: ShowPlayerDialog(p,DIALOG_HELP,DIALOG_STYLE_MSGBOX,"Распорядок",
			"Для выхода нужны и время, и выполненная норма.\nНаряды у бригадира в центре двора.\nСтоловая, душ, медпункт и лавка на западе.\nСвидания и передачи на юге. Управление — ALT.\nПерекличка каждые 8 минут на 45 секунд.\nТревога и карцер прерывают смену. Сданные задания сохраняются.\nДо конца карцера %d сек. До плановой переклички %d сек.",
			"Закрыть","",max(0,gPen[p][pnSolitary]-gettime()),max(0,PEN_CHECK-PEN_LOCK-gPenCycle));
		case 5: SendClientMessage(p,COLOR_YELLOW,"Защита по предложению адвоката (/free). Для апелляции используй /appeal. УДО — только охрана 9+.");
		case 7: Hall_Info(p);
		case 6: if (!Pen_Alt(p)) SendClientMessage(p,COLOR_GREY,"Подойди к доступной точке внутри блока.");
	}
	return true;
}

stock bool:Pen_Alt(playerid)
{
	if (Hall_Alt(playerid)) return true;
	if (PrStaff_Alt(playerid)) return true;
	if (!Pen_CanWork(playerid)) return false;
	if (PrMap_Near(playerid,PM_WORK)) return PrWork_Menu(playerid);
	if (PrMap_Near(playerid,PM_SHOP)) return PrShop_Menu(playerid);
	if (PrMap_Near(playerid,PM_TUNNEL) || PrMap_Near(playerid,PM_FREIGHT)) return Breakout_Menu(playerid);
	if (PrWork_Active(playerid)) return false;
	new now = gettime();
	if (PrMap_Near(playerid,PM_CANTEEN))
	{
		if (now < gPen[playerid][pnMeal]) return SendClientMessage(playerid,COLOR_GREY,"Следующая порция через %d сек.",gPen[playerid][pnMeal]-now);
		gPen[playerid][pnMeal] = now + 300;
		Needs_Feed(playerid,25);
		ApplyAnimation(playerid,"FOOD","EAT_Burger",4.1,false,false,false,false,2800);
		return SendClientMessage(playerid,COLOR_GREEN,"Обед получен. Сытость %d%%.",Needs_GetHunger(playerid));
	}
	if (PrMap_Near(playerid,PM_MED))
	{
		if (now < gPen[playerid][pnMed]) return SendClientMessage(playerid,COLOR_GREY,"Следующий осмотр через %d сек.",gPen[playerid][pnMed]-now);
		new Float:hp;
		GetPlayerHealth(playerid,hp);
		if (hp >= 100.0) return SendClientMessage(playerid,COLOR_GREY,"Лечение не требуется.");
		gPen[playerid][pnMed] = now + 180;
		SetPlayerHealth(playerid,hp > 75.0 ? 100.0 : hp+25.0);
		return SendClientMessage(playerid,COLOR_GREEN,"Фельдшер обработал раны.");
	}
	if (PrMap_Near(playerid,PM_SHOWER))
	{
		if (now < gPen[playerid][pnRest]) return SendClientMessage(playerid,COLOR_GREY,"Душ уже принят.");
		gPen[playerid][pnRest] = now + 60;
		ApplyAnimation(playerid,"GRAFFITI","spraycan_fire",4.1,true,false,false,false,4000);
		return SendClientMessage(playerid,COLOR_GREEN,"Ты освежился после смены.");
	}
	if (PrMap_Near(playerid,PM_GYM))
	{
		if (now < gPen[playerid][pnGym]) return SendClientMessage(playerid,COLOR_GREY,"Переведи дыхание.");
		gPen[playerid][pnGym] = now + 10;
		ApplyAnimation(playerid,"GYMNASIUM","gym_free_A",4.1,true,false,false,false,6500);
		return SendClientMessage(playerid,COLOR_GREEN,"Начат тренировочный подход.");
	}
	return false;
}

stock bool:Pen_Command(playerid,const cmd[],const params[])
{
	if (!strcmp(cmd,"/prison",true)) return Pen_Menu(playerid);
	if (!strcmp(cmd,"/pwork",true)) return PrWork_Menu(playerid);
	if (!strcmp(cmd,"/escape",true)) return Breakout_Menu(playerid);
	return Hall_Command(playerid,cmd,params) || PrStaff_Command(playerid,cmd,params);
}

// Отказ от предложения не тратит попытку. КПЗ и тюрьма учитываются отдельно.
stock Pen_DefenseChance(p)
{
	if (!gPenReady) return 100;
	if (Pen_Escaping(p) || (gPen[p][pnLawyer] & (Prison_IsInmate(p) ? 2 : 1))) return 0;
	return Cfg(Prison_IsInmate(p) ? CFG_PEN_FREE_PRISON : CFG_PEN_FREE_KPZ);
}

stock Pen_DefenseRoll(p,lawyer)
{
	if (!gPenReady) return 1;
	new chance = Pen_DefenseChance(p);
	if (!chance) return -1;
	new old = gPen[p][pnLawyer];
	gPen[p][pnLawyer] |= Prison_IsInmate(p) ? 2 : 1;
	if (!Pen_Save(p))
	{
		gPen[p][pnLawyer] = old;
		return -1;
	}
	new won = random(100) < chance;
	PrStaff_Log(lawyer,p,won ? ("Защита удовлетворена") : ("Защита отклонена"));
	return won;
}

// Оба баланса, результат и отметка о попытке меняются в одной транзакции.
// Отказ суда (0) оплачивается. Техническая ошибка (-1) не расходует попытку.
stock Pen_PayDefense(p,lawyer,fee,bail)
{
	if (p == lawyer || fee < LAWYER_FEE_MIN || fee > LAWYER_FEE_MAX || bail < 0
		|| GetMoney(p) < fee + bail || GetMoney(lawyer) > cellmax - fee
		|| Econ_GetTreasury() > cellmax - bail || !CityProperty_Exec("BEGIN IMMEDIATE")) return -1;
	new old = gPen[p][pnLawyer];
	new result = Pen_DefenseRoll(p,lawyer);
	new total = fee + (result == 1 ? bail : 0);
	new bool:ok = result >= 0 && District_Balance(p,-total) && District_Balance(lawyer,fee);
	if (!District_Finish(ok))
	{
		gPen[p][pnLawyer] = old;
		return -1;
	}
	GiveMoney(p,-total,result ? ("адвокат и залог") : ("защита адвоката"));
	GiveMoney(lawyer,fee,"гонорар адвоката");
	return result;
}

stock bool:Pen_BuyRadio(p)
{
	if (Pen_Tokens(p)<=0 || (Pen_Items(p)&2)) return false;
	gPen[p][pnTokens]--;
	if (Pen_SetItems(p,Pen_Items(p)|2)) return true;
	gPen[p][pnTokens]++;
	return false;
}

stock bool:Pen_TradeRadio(seller,buyer)
{
	if (seller==buyer || !(Pen_Items(seller)&2) || (Pen_Items(buyer)&2) || Pen_Tokens(buyer)<2) return false;
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return false;
	gPen[seller][pnItems] &= ~2;
	gPen[buyer][pnItems] |= 2;
	gPen[seller][pnTokens] += 2;
	gPen[buyer][pnTokens] -= 2;
	if (District_Finish(Pen_Save(seller) && Pen_Save(buyer))) return true;
	gPen[seller][pnItems] |= 2;
	gPen[buyer][pnItems] &= ~2;
	gPen[seller][pnTokens] -= 2;
	gPen[buyer][pnTokens] += 2;
	return false;
}
