// Bone County. Сотрудники и посетители. Пропуск привязан к паре аккаунтов и сроку,
// снятие формы, пересадка в другой мир или перезаход отменяют незавершённое действие.
#define PS_VISIT_SEC 120
#define PS_CAMERA_SEC 30
#define PS_BOX_SEC 120

enum E_PS
{
	psPrompt, psUntil, psTarget, psDb, psVersion, psAction, psWhy[56],
	psDutyWorld, psViewUntil, psRequestAt, psInviteAt,
	psPeer, psPeerDb, psEnd, psWorld, bool:psGuest
}
static gPS[MAX_PLAYERS][E_PS];
static gPSVersion[MAX_PLAYERS];


stock PrStaff_Init()
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS prison_journal(id INTEGER PRIMARY KEY,stamp INTEGER NOT NULL,staff INTEGER,target INTEGER,actor TEXT,prisoner TEXT,action TEXT NOT NULL)"))
		print("[Prison] Cannot create prison_journal");
}

static bool:PS_Present(p)
{
	return p >= 0 && p < MAX_PLAYERS && IsPlayerConnected(p) && Player[p][pLogged] && Player[p][pDbId] > 0 && !Spawns_LoginPending(p);
}

stock PrStaff_Log(playerid,target,const message[])
{
	new actor[MAX_PLAYER_NAME], name[MAX_PLAYER_NAME], a, b;
	if (PS_Present(playerid)) { GetPlayerName(playerid,actor,sizeof actor); a = Player[playerid][pDbId]; }
	else strcat(actor,"Система");
	if (PS_Present(target)) { GetPlayerName(target,name,sizeof name); b = Player[target][pDbId]; }
	new DBResult:r = DB_ExecuteQuery(gDB,"INSERT INTO prison_journal(stamp,staff,target,actor,prisoner,action) VALUES(%d,%d,%d,'%q','%q','%q')",
		gettime(),a,b,actor,name,message);
	if (r == DBResult:0) { print("[Prison] Journal write failed"); return 0; }
	DB_FreeResultSet(r);
	return 1;
}

static PS_Prompt(p,id,seconds=45)
{
	gPS[p][psPrompt] = id;
	gPS[p][psUntil] = gettime()+seconds;
}

static bool:PS_Journal(p)
{
	new DBResult:r = DB_ExecuteQuery(gDB,"SELECT strftime('%q',stamp,'unixepoch','localtime'),actor,prisoner,action FROM prison_journal ORDER BY id DESC LIMIT 15","%d.%m %H:%M");
	if (r == DBResult:0) return SendClientMessage(p,COLOR_GREY,"Журнал недоступен.");
	new text[3072], line[200], date[20], actor[MAX_PLAYER_NAME], name[MAX_PLAYER_NAME], action[112];
	for (new i, n=DB_GetRowCount(r); i<n; i++)
	{
		DB_GetFieldString(r,0,date,sizeof date);
		DB_GetFieldString(r,1,actor,sizeof actor);
		DB_GetFieldString(r,2,name,sizeof name);
		DB_GetFieldString(r,3,action,sizeof action);
		format(line,sizeof line,"{FFBB66}%s  %s  %s\n{FFFFFF}%s\n",date,actor,name,action);
		strcat(text,line);
		DB_SelectNextRow(r);
	}
	DB_FreeResultSet(r);
	if (!text[0]) strcat(text,"Записей пока нет.");
	PS_Prompt(p,DIALOG_PS_LOG);
	return ShowPlayerDialog(p,DIALOG_PS_LOG,DIALOG_STYLE_MSGBOX,"Журнал охраны • последние события","%s","Назад","Закрыть",text);
}

stock bool:PrStaff_Visiting(playerid) { return gPS[playerid][psEnd] != 0; }

static bool:PS_Fit(p,bool:allowDriver=false)
{
	if (!PS_Present(p)) return false;
	new PLAYER_STATE:st = GetPlayerState(p);
	return (st==PLAYER_STATE_ONFOOT || (allowDriver && st==PLAYER_STATE_DRIVER)) && !Player[p][pCuffed] && !Player[p][pDied]
		&& !Admin_IsInAJail(p) && !Admin_IsSpectating(p) && !Wound_IsWounded(p) && !Kidnap_IsTied(p);
}

static bool:PS_Guard(p,rank=1)
{
	return PS_Fit(p) && !Player[p][pJail] && Prison_IsGuardOnDuty(p) && Player[p][pRank]>=rank && !PrStaff_Visiting(p);
}

static bool:PS_Inmate(t)
{
	return PS_Present(t) && Prison_IsInmate(t) && Player[t][pJail]>0 && !Admin_IsInAJail(t);
}

static PS_SetTarget(p,t)
{
	gPS[p][psTarget] = t;
	gPS[p][psDb] = Player[t][pDbId];
	gPS[p][psVersion] = gPSVersion[t];
}

static bool:PS_Same(p,t)
{
	return PS_Present(t) && p!=t && Player[t][pDbId]==gPS[p][psDb] && gPS[p][psVersion]==gPSVersion[t];
}

static bool:PS_Close(p,t)
{
	return PrMap_Inside(p) && !Pen_Escaping(t) && IsPlayerNearPlayer(p,t,2.5);
}

// Камеры наблюдения. Охранник остаётся у пульта, управление не блокируется.
static PS_ViewOff(p)
{
	if (!gPS[p][psViewUntil]) return;
	gPS[p][psViewUntil]=0;
	if (PS_Present(p) && !Admin_IsSpectating(p)) SetCameraBehindPlayer(p);
}

static bool:PS_Cameras(p)
{
	if (gPS[p][psViewUntil]) { PS_ViewOff(p); return true; }
	if (!PS_Guard(p) || !PrMap_Near(p,PM_CAMERA,2.5))
		return SendClientMessage(p,COLOR_GREY,"Подойди к пульту видеонаблюдения на посту охраны.");
	PS_Prompt(p,DIALOG_PS_CAM);
	return ShowPlayerDialog(p,DIALOG_PS_CAM,DIALOG_STYLE_LIST,"Наблюдение • текущий блок",
		"Прогулочный двор\nКамеры 1–6\nКамеры 7–12\nВход в блок\nЗал свиданий","Смотреть","Закрыть");
}

static PS_View(p,i)
{
	static const Float:views[][4]={
		{-8.0,-7.0,5.0,6.0}, {-18.0,20.0,-5.0,23.4}, {18.0,20.0,5.0,23.4},
		{-4.0,-20.8,-4.0,-25.6}, {20.6,-21.0,25.6,-23.2}
	};
	if (i<0 || i>=sizeof views || !PrMap_Near(p,PM_CAMERA,2.5)) return;
	gPS[p][psViewUntil]=gettime()+PS_CAMERA_SEC;
	SetPlayerCameraPos(p,PR_X+views[i][0],PR_Y+views[i][1],PR_Z+3.4);
	SetPlayerCameraLookAt(p,PR_X+views[i][2],PR_Y+views[i][3],PR_Z+1.0,CAMERA_CUT);
	SendClientMessage(p,COLOR_WHITE,"Камера %d • %d сек. Вернуться — ALT или /cctv.",i+1,PS_CAMERA_SEC);
}

// При сбросе инициатора (выход, смерть, УДО) возвращаем только второго участника.
// Сначала разрываем пару с обеих сторон, чтобы Pen_Return не вызвал повторный возврат.
static bool:PS_Paired(p,t)
{
	return PS_Present(t) && PrStaff_Visiting(t) && gPS[t][psPeer]==p && Player[t][pDbId]==gPS[p][psPeerDb]
		&& gPS[t][psPeerDb]==Player[p][pDbId] && gPS[p][psGuest]!=gPS[t][psGuest];
}

static PS_VisitReturn(p)
{
	if (!PS_Present(p) || Admin_IsInAJail(p) || Player[p][pDied] || Admin_IsSpectating(p)) return;
	if (GetPlayerVirtualWorld(p)!=gPS[p][psWorld] || GetPlayerInterior(p)!=PR_INT) return;
	if (gPS[p][psGuest])
	{
		if (!Player[p][pJail]) Pen_Warp(p,PM_RELEASE,0);
	}
	else if (PS_Inmate(p)) Pen_Return(p);
	SendClientMessage(p,COLOR_WHITE,"Свидание завершено.");
}

static PS_End(p,bool:bringSelf)
{
	if (!PrStaff_Visiting(p)) return;
	new t=gPS[p][psPeer], bool:paired=PS_Paired(p,t);
	gPS[p][psEnd]=0;
	if (paired) { gPS[t][psEnd]=0; PS_VisitReturn(t); }
	if (bringSelf) PS_VisitReturn(p);
}

stock PrStaff_EndVisit(playerid) { PS_End(playerid,true); }

stock PrStaff_Reset(playerid)
{
	PS_ViewOff(playerid);
	PS_End(playerid,false);
	gPSVersion[playerid]++;
	static const empty[E_PS];
	gPS[playerid]=empty;
}

static bool:PS_Civil(p)
{
	return PS_Fit(p) && !Player[p][pJail] && !Player[p][pWanted] && !Player[p][pDuty]
		&& !Player[p][pWorking] && !PrStaff_Visiting(p) && PrMap_AtEntrance(p);
}

static bool:PS_VisitReady(p,t)
{
	if (!PS_Civil(p) || !PS_Inmate(t) || !PS_Fit(t) || !Pen_CanVisit(t) || PrStaff_Visiting(t)) return false;
	new world=Pen_World(t);
	for (new i; i<MAX_PLAYERS; i++)
		if (PrStaff_Visiting(i) && gPS[i][psWorld]==world) return false;
	return true;
}

static bool:PS_Visit(p,t)
{
	if (PrStaff_Visiting(p)) { PS_End(p,true); return true; }
	if (!PS_Civil(p) || Pen_Locked())
		return SendClientMessage(p,COLOR_GREY,"Свидания доступны у КПП вне проверок. Заверши смену и сними розыск.");
	if (t==INVALID_PLAYER_ID)
	{
		PS_Prompt(p,DIALOG_PS_VISIT);
		return ShowPlayerDialog(p,DIALOG_PS_VISIT,DIALOG_STYLE_INPUT,"Заявка на свидание",
			"Введи ID заключённого. Свидание длится до двух минут.\nПередать можно только продукты и воду из сумки.","Пригласить","Отмена");
	}
	if (gettime()<gPS[p][psInviteAt] || !PS_VisitReady(p,t))
		return SendClientMessage(p,COLOR_GREY,"Зал занят или свидание сейчас недоступно. Попробуй позже.");
	new d=GetPlayerDialogID(t);
	if (d!=-1 && !Hud_IsDialog(d)) return SendClientMessage(p,COLOR_GREY,"Заключённый занят. Повтори позже.");
	gPS[p][psInviteAt]=gettime()+20;
	PS_SetTarget(t,p);
	PS_Prompt(t,DIALOG_PS_VISIT_YES,25);
	ShowPlayerDialog(t,DIALOG_PS_VISIT_YES,DIALOG_STYLE_MSGBOX,"Вызов на свидание",
		"%s [%d] ожидает у КПП.\nПрийти в зал свиданий? Ответь в течение 25 сек.","Принять","Отказать",GetRPName(p),p);
	return SendClientMessage(p,COLOR_WHITE,"Заявка отправлена. Подожди у КПП до 25 секунд.");
}

static bool:PS_Start(p,t)
{
	if (!PS_VisitReady(p,t)) return SendClientMessage(t,COLOR_GREY,"Условия изменились, свидание недоступно.");
	new world=Pen_World(t), until=gettime()+PS_VISIT_SEC;
	gPS[p][psEnd]=gPS[t][psEnd]=until;
	gPS[p][psWorld]=gPS[t][psWorld]=world;
	gPS[p][psPeer]=t; gPS[t][psPeer]=p;
	gPS[p][psPeerDb]=Player[t][pDbId]; gPS[t][psPeerDb]=Player[p][pDbId];
	gPS[p][psGuest]=true; gPS[t][psGuest]=false;
	Pen_Warp(t,PM_VISIT,world);
	Pen_Warp(p,PM_GUEST,world);
	PrStaff_Log(p,t,"Свидание");
	SendClientMessage(t,COLOR_WHITE,"Началось свидание. Завершить — ALT у перегородки или /endvisit.");
	return SendClientMessage(p,COLOR_WHITE,"Передача — ALT у перегородки или /parcel. Выйти — ALT на выходе или /endvisit.");
}

static bool:PS_DeliveryAllowed(p,t)
{
	return PrStaff_Visiting(p) && gPS[p][psGuest] && PS_Paired(p,t) && gPS[p][psEnd]>gettime()
		&& !Pen_Locked() && PS_Fit(p) && !Player[p][pJail] && !Player[p][pWanted] && PS_Fit(t) && PS_Inmate(t)
		&& !Pen_IsIsolated(t) && !Pen_Escaping(t) && GetPlayerVirtualWorld(p)==gPS[p][psWorld]
		&& PrMap_Near(p,PM_GUEST,1.8) && PrMap_Near(t,PM_VISIT,1.8) && IsPlayerNearPlayer(p,t,4.0);
}

static bool:PS_Parcel(p)
{
	if (!PS_DeliveryAllowed(p,gPS[p][psPeer]))
		return SendClientMessage(p,COLOR_GREY,"Для передачи оба участника свидания должны подойти к перегородке.");
	PS_Prompt(p,DIALOG_PS_DELIVER);
	return ShowPlayerDialog(p,DIALOG_PS_DELIVER,DIALOG_STYLE_LIST,"Передать из сумки • по одной штуке",
		"Вода (%d)\nБургер (%d)\nХот-дог (%d)\nПицца (%d)","Передать","Отмена",
		Inv_Count(p,INV_WATER),Inv_Count(p,INV_BURGER),Inv_Count(p,INV_HOTDOG),Inv_Count(p,INV_PIZZA));
}

static PS_Deliver(p,i)
{
	static const items[]={INV_WATER,INV_BURGER,INV_HOTDOG,INV_PIZZA};
	new t=gPS[p][psPeer];
	if (i<0 || i>=sizeof items || !PS_DeliveryAllowed(p,t)) return;
	new it=items[i], before=Inv_Count(p,it), dest=Inv_Count(t,it);
	if (before<1 || dest>=Inv_GetMax(it)) { SendClientMessage(p,COLOR_GREY,"У тебя нет этой вещи или сумка получателя полна."); return; }
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return;
	new bool:removed=Inv_Remove(p,it,1), bool:added=removed && Inv_Add(t,it);
	new DBResult:r=DB_ExecuteQuery(gDB,"SELECT 1 WHERE IFNULL((SELECT amount FROM inventory WHERE owner=%d AND item=%d),0)=%d AND (SELECT amount FROM inventory WHERE owner=%d AND item=%d)=%d",Player[p][pDbId],it,before-1,Player[t][pDbId],it,dest+1);
	new bool:ok=added && r!=DBResult:0 && DB_GetRowCount(r)>0;
	if (r!=DBResult:0) DB_FreeResultSet(r);
	if (!District_Finish(ok))
	{
		if (added) Inv_Remove(t,it,1);
		if (removed) Inv_Add(p,it);
		SendClientMessage(p,COLOR_RED,"Передача отменена. Содержимое сумок восстановлено.");
		return;
	}
	new note[64];
	format(note,sizeof note,"Передача • %s",Inv_GetName(it));
	PrStaff_Log(p,t,note);
	SendClientMessage(p,COLOR_GREEN,"Передано игроку %s • %s.",GetRPName(t),Inv_GetName(it));
	SendClientMessage(t,COLOR_GREEN,"Получено от %s • %s.",GetRPName(p),Inv_GetName(it));
}


#define PS_BLOCKS ((MAX_PLAYERS + PEN_BLOCK - 1) / PEN_BLOCK)
#define PS_ALARM_SEC 60
#define PS_CONTROL_RANK 3

static bool:PS_Blocks(p)
{
	new count[PS_BLOCKS], list[2048], line[48];
	for (new i; i<MAX_PLAYERS; i++)
	{
		if (!PS_Inmate(i)) continue;
		new b=Pen_World(i)-PR_WORLD;
		if (b>=0 && b<PS_BLOCKS) count[b]++;
	}
	for (new b; b<PS_BLOCKS; b++)
	{
		format(line,sizeof line,"Блок %02d\t%d чел.\n",b+1,count[b]);
		strcat(list,line);
	}
	PS_Prompt(p,DIALOG_PS_BLOCK);
	return ShowPlayerDialog(p,DIALOG_PS_BLOCK,DIALOG_STYLE_TABLIST,"КПП • выбрать блок","%s","Войти","Отмена",list);
}

stock bool:PrStaff_Menu(playerid)
{
	new p=playerid;
	PS_ViewOff(p);
	if (!PS_Guard(p)) return SendClientMessage(p,COLOR_GREY,"Доступно охране тюрьмы на смене. Выйди из транспорта.");
	PS_Prompt(p,DIALOG_PS_MENU);
	return ShowPlayerDialog(p,DIALOG_PS_MENU,DIALOG_STYLE_LIST,"Охрана • федеральная тюрьма",
		"Список заключённых\nЛичное дело по ID\nУправление тревогой • ранг %d+\nВидеонаблюдение\nЖурнал событий\nКПП • войти или выйти из блока",
		"Выбрать","Закрыть",PS_CONTROL_RANK);
}

stock bool:PrStaff_ParoleRequest(playerid)
{
	if (!PS_Inmate(playerid)) return false;
	if (gettime()<gPS[playerid][psRequestAt])
		return SendClientMessage(playerid,COLOR_GREY,"Повторная заявка доступна через минуту после предыдущей.");
	new guards;
	for (new i; i<MAX_PLAYERS; i++)
	{
		if (!PS_Guard(i,9)) continue;
		SendClientMessage(i,COLOR_YELLOW,"Заявка на УДО • %s [%d] • срок %d мин. • задания %d/%d • /parole %d",
			GetRPName(playerid),playerid,Pen_Remaining(playerid),Pen_Done(playerid),Pen_Quota(playerid),playerid);
		guards++;
	}
	if (!guards) return SendClientMessage(playerid,COLOR_GREY,"Нет доступной охраны ранга 9+. Попробуй позже.");
	gPS[playerid][psRequestAt]=gettime()+60;
	PrStaff_Log(INVALID_PLAYER_ID,playerid,"Подана заявка на УДО");
	return SendClientMessage(playerid,COLOR_GREEN,"Заявка передана старшим сотрудникам. Решение об УДО принимают они.");
}

static bool:PS_Detail(p,t)
{
	if (!PS_Inmate(t) || p==t) return SendClientMessage(p,COLOR_GREY,"Такого заключённого в федеральной тюрьме нет.");
	PS_SetTarget(p,t);
	PS_Prompt(p,DIALOG_PS_DETAIL);
	new title[64];
	format(title,sizeof title,"%s [%d] • блок %02d",GetRPName(t),t,Pen_World(t)-PR_WORLD+1);
	return ShowPlayerDialog(p,DIALOG_PS_DETAIL,DIALOG_STYLE_LIST,title,
		"УДО • ранг 9+ • осталось %d мин. • задания %d/%d\n%s • ранг %d+\nДосмотр рядом\nИзъять незаконный пропуск",
		"Выбрать","Закрыть",Pen_Remaining(t),Pen_Done(t),Pen_Quota(t),
		Pen_IsIsolated(t) ? ("Снять карцер") : ("Карцер на 120 сек."),PS_CONTROL_RANK);
}

static bool:PS_Search(p,t,bool:seize)
{
	if (!PS_Inmate(t) || !PS_Close(p,t))
		return SendClientMessage(p,COLOR_GREY,"Подойди к заключённому в блоке на 2,5 м.");
	if (!seize)
	{
		new id[8];
		valstr(id,t);
		Cmd_Frisk(p,id);
		PrStaff_Log(p,t,"Досмотр");
	}
	if (!(Pen_Items(t)&1)) return SendClientMessage(p,COLOR_WHITE,"Незаконного пропуска нет.");
	PS_SetTarget(p,t);
	PS_Prompt(p,DIALOG_PS_SEIZE);
	return ShowPlayerDialog(p,DIALOG_PS_SEIZE,DIALOG_STYLE_MSGBOX,"Контрабанда",
		"У %s [%d] найден незаконный рабочий пропуск.\nИзъять его?","Изъять","Оставить",GetRPName(t),t);
}

enum { PS_PAROLE, PS_FLEE, PS_ISOLATE, PS_RESTORE, PS_ALARM_ON, PS_ALARM_OFF }

static bool:PS_Control(p,t,action)
{
	if (action<=PS_FLEE) return PS_Guard(p,9);
	if (!PS_Guard(p,PS_CONTROL_RANK)) return false;
	if (action>=PS_ALARM_ON) return PrMap_Near(p,PM_GUARD,2.5) && Pen_IsAlarm()==(action==PS_ALARM_OFF);
	if (Pen_Escaping(t) || Pen_IsIsolated(t)!=(action==PS_RESTORE)) return false;
	if (action==PS_ISOLATE) return PS_Close(p,t);
	return PrMap_Inside(p) && GetPlayerVirtualWorld(p)==Pen_World(t);
}

static bool:PS_Reason(p,t,action)
{
	if (!PS_Control(p,t,action))
		return SendClientMessage(p,COLOR_GREY,"Проверь ранг и условия. Для карцера подойди к заключённому, для снятия войди в его блок.");
	gPS[p][psAction]=action;
	PS_Prompt(p,DIALOG_PS_REASON);
	return ShowPlayerDialog(p,DIALOG_PS_REASON,DIALOG_STYLE_INPUT,"Основание для решения",
		"%s • %s [%d]\nУкажи причину от 3 до 55 символов. Она будет записана в журнал.","Далее","Отмена",
		(action==PS_PAROLE) ? ("УДО") : ((action==PS_ISOLATE) ? ("Карцер на 120 сек.") : ("Снять карцер")),GetRPName(t),t);
}

static bool:PS_Decide(p,t,const reason[])
{
	new a=gPS[p][psAction], why[56], len=strlen(reason);
	if (!PS_Control(p,t,a)) return SendClientMessage(p,COLOR_GREY,"Недостаточно прав или условия изменились.");
	if (len>=sizeof why) return PS_Reason(p,t,a);
	strcat(why,reason);
	StripColorCodes(why);
	new chars;
	for (new i; why[i]; i++)
	{
		if (why[i]<' ' || why[i]=='%') return PS_Reason(p,t,a);
		if (why[i]!=' ') chars++;
	}
	if (chars<3) return PS_Reason(p,t,a);
	if (a==PS_PAROLE)
	{
		gPS[p][psAction]=Pen_Escaping(t) ? PS_FLEE : PS_PAROLE;
		strmid(gPS[p][psWhy],why,0,strlen(why),56);
		PS_Prompt(p,DIALOG_PS_PAROLE,25);
		return ShowPlayerDialog(p,DIALOG_PS_PAROLE,DIALOG_STYLE_MSGBOX,"Подтверждение УДО",
			"Освободить %s [%d] по УДО?\nОсталось %d мин. • задания %d/%d\n%sОснование • %s",
			"Освободить","Отмена",GetRPName(t),t,Pen_Remaining(t),Pen_Done(t),Pen_Quota(t),
			Pen_Escaping(t) ? ("{FF6666}Идёт побег. УДО прекратит его.\n{FFFFFF}") : (""),why);
	}
	new note[96];
	format(note,sizeof note,"%s • %s",(a==PS_ISOLATE) ? ("Карцер 120 сек.") : ("Снят карцер"),why);
	if (!PrStaff_Log(p,t,note)) return SendClientMessage(p,COLOR_RED,"Не удалось записать решение в журнал.");
	Pen_Isolation(t,(a==PS_ISOLATE) ? PS_BOX_SEC : 0);
	SendClientMessage(t,COLOR_YELLOW,"Охранник %s • %s",GetRPName(p),note);
	return SendClientMessage(p,COLOR_GREEN,"%s • %s",GetRPName(t),note);
}


static bool:PS_Parole(p,t)
{
	if (!PS_Guard(p,9) || (gPS[p][psAction]!=PS_PAROLE && gPS[p][psAction]!=PS_FLEE)
		|| (gPS[p][psAction]==PS_FLEE)!=Pen_Escaping(t))
		return SendClientMessage(p,COLOR_GREY,"Условия изменились. Запроси УДО заново.");
	new note[96];
	format(note,sizeof note,"%s • %s",Pen_Escaping(t) ? ("УДО во время побега") : ("УДО"),gPS[p][psWhy]);
	if (!PrStaff_Log(p,t,note)) return SendClientMessage(p,COLOR_RED,"Не удалось записать решение в журнал.");
	SendClientMessage(t,COLOR_GREEN,"Охранник %s • %s",GetRPName(p),note);
	Pen_Free(t);
	return SendClientMessage(p,COLOR_GREEN,"%s освобождён по УДО.",GetRPName(t));
}

static bool:PS_Alert(p)
{
	new a=Pen_IsAlarm() ? PS_ALARM_OFF : PS_ALARM_ON;
	if (!PS_Control(p,INVALID_PLAYER_ID,a))
		return SendClientMessage(p,COLOR_GREY,"Тревога доступна на посту охраны с ранга %d.",PS_CONTROL_RANK);
	gPS[p][psAction]=a;
	PS_Prompt(p,DIALOG_PS_ALARM,15);
	return ShowPlayerDialog(p,DIALOG_PS_ALARM,DIALOG_STYLE_MSGBOX,"Тревога • все блоки",
		"%s", "Да","Отмена",Pen_IsAlarm() ? ("Снять тревогу?") : ("Включить тревогу на минуту?\nСвидания будут прекращены."));
}

stock bool:PrStaff_Dialog(playerid,dialogid,response,listitem,const inputtext[])
{
	if (dialogid<DIALOG_PS_MENU || dialogid>DIALOG_PS_SEIZE) return false;
	new p=playerid, t=gPS[p][psTarget], a=gPS[p][psAction], i=listitem;
	if (gPS[p][psPrompt]!=dialogid) return true;
	gPS[p][psPrompt]=0;
	if (gettime()>=gPS[p][psUntil])
	{
		SendClientMessage(p,COLOR_GREY,"Время ответа вышло. Повтори действие.");
		return true;
	}
	if (!response)
	{
		if (dialogid==DIALOG_PS_VISIT_YES && PS_Same(p,t)) SendClientMessage(t,COLOR_GREY,"Заявка на свидание отклонена.");
		return true;
	}
	if (dialogid==DIALOG_PS_VISIT_YES)
	{
		if (PS_Same(p,t)) PS_Start(t,p);
		return true;
	}
	if (dialogid==DIALOG_PS_DELIVER) { PS_Deliver(p,i); return true; }
	if (dialogid==DIALOG_PS_VISIT || dialogid==DIALOG_PS_TARGET)
	{
		new pos, id=NextPlayerParam(inputtext,pos);
		if (id==INVALID_PLAYER_ID) SendClientMessage(p,COLOR_GREY,"Введи ID игрока в сети.");
		else if (dialogid==DIALOG_PS_VISIT) PS_Visit(p,id);
		else if (PS_Guard(p)) PS_Detail(p,id);
		return true;
	}
	if (!PS_Guard(p)) return true;
	switch (dialogid)
	{
		case DIALOG_PS_BLOCK:
		{
			if (i<0 || i>=PS_BLOCKS || !PrMap_AtEntrance(p)) return true;
			gPS[p][psDutyWorld]=PR_WORLD+i;
			Pen_Warp(p,PM_ENTRY,PR_WORLD+i);
			SendClientMessage(p,COLOR_WHITE,"Блок %02d • служебное меню /guard. Выход — ALT у входа.",i+1);
		}
		case DIALOG_PS_MENU:
		{
			switch (i)
			{
				case 0: Cmd_Prisoners(p);
				case 1:
				{
					PS_Prompt(p,DIALOG_PS_TARGET);
					ShowPlayerDialog(p,DIALOG_PS_TARGET,DIALOG_STYLE_INPUT,"Личное дело","Введи ID заключённого.","Открыть","Отмена");
				}
				case 2: PS_Alert(p);
				case 3: PS_Cameras(p);
				case 4: PS_Journal(p);
				case 5:
				{
					if (PrMap_AtEntrance(p) || PrMap_Near(p,PM_ENTRY)) PrStaff_Alt(p);
					else SendClientMessage(p,COLOR_GREY,"Подойди к КПП или к выходу из блока.");
				}
			}
		}
		case DIALOG_PS_ALARM:
		{
			if ((a==PS_ALARM_ON || a==PS_ALARM_OFF) && PS_Control(p,INVALID_PLAYER_ID,a))
			{
				PrStaff_Log(p,INVALID_PLAYER_ID,(a==PS_ALARM_ON) ? ("Тревога 60 сек.") : ("Снята тревога"));
				Pen_Alarm((a==PS_ALARM_ON) ? PS_ALARM_SEC : 0);
			}
		}
		case DIALOG_PS_CAM: PS_View(p,i);
		case DIALOG_PS_LOG: PrStaff_Menu(p);
		default:
		{
			if (!PS_Same(p,t) || !PS_Inmate(t))
			{
				SendClientMessage(p,COLOR_GREY,"Заключённый недоступен. Открой дело заново.");
				return true;
			}
			switch (dialogid)
			{
				case DIALOG_PS_DETAIL:
				{
					switch (i)
					{
						case 0: PS_Reason(p,t,PS_PAROLE);
						case 1: PS_Reason(p,t,Pen_IsIsolated(t) ? PS_RESTORE : PS_ISOLATE);
						case 2,3: PS_Search(p,t,i==3);
					}
				}
				case DIALOG_PS_REASON: PS_Decide(p,t,inputtext);
				case DIALOG_PS_PAROLE: PS_Parole(p,t);
				case DIALOG_PS_SEIZE:
				{
					if (PS_Close(p,t) && (Pen_Items(t)&1) && Pen_SetItems(t,Pen_Items(t)&~1))
					{
						PrStaff_Log(p,t,"Изъят незаконный пропуск");
						SendClientMessage(t,COLOR_YELLOW,"Охранник %s изъял твой незаконный пропуск.",GetRPName(p));
						SendClientMessage(p,COLOR_GREEN,"Пропуск изъят.");
					}
					else SendClientMessage(p,COLOR_GREY,"Изъятие недоступно. Повтори досмотр.");
				}
			}
		}
	}
	return true;
}


stock bool:PrStaff_Alt(playerid)
{
	new p=playerid;
	if (gPS[p][psViewUntil]) { PS_ViewOff(p); return true; }
	if (PrStaff_Visiting(p))
	{
		if (gPS[p][psGuest] && PrMap_Near(p,PM_GUEST,1.8)) PS_Parcel(p);
		else if (PrMap_Near(p,gPS[p][psGuest] ? PM_SEARCH : PM_VISIT)) PS_End(p,true);
		else SendClientMessage(p,COLOR_GREY,"Подойди к перегородке. Завершить свидание — /endvisit.");
		return true;
	}
	if (PrMap_AtEntrance(p))
	{
		if (PS_Guard(p)) PS_Blocks(p);
		else PS_Visit(p,INVALID_PLAYER_ID);
		return true;
	}
	if (!Prison_IsGuardOnDuty(p)) return false;
	if (PrMap_Near(p,PM_ENTRY) && PS_Guard(p))
	{
		gPS[p][psDutyWorld]=0;
		Pen_Warp(p,PM_RELEASE,0);
		return true;
	}
	if (PrMap_Near(p,PM_GUARD,2.5)) { PrStaff_Menu(p); return true; }
	if (PrMap_Near(p,PM_CAMERA,2.5)) { PS_Cameras(p); return true; }
	return false;
}

stock bool:PrStaff_Command(playerid,const cmd[],const params[])
{
	new p=playerid, pos, t;
	if (!strcmp(cmd,"/guard",true)) PrStaff_Menu(p);
	else if (!strcmp(cmd,"/cctv",true)) PS_Cameras(p);
	else if (!strcmp(cmd,"/visit",true)) PS_Visit(p,NextPlayerParam(params,pos));
	else if (!strcmp(cmd,"/parcel",true)) PS_Parcel(p);
	else if (!strcmp(cmd,"/endvisit",true)) PS_End(p,true);
	else if (!strcmp(cmd,"/parole",true))
	{
		t=NextPlayerParam(params,pos);
		if (!PS_Guard(p,9)) SendClientMessage(p,COLOR_GREY,"УДО выдаёт охрана на смене с ранга 9.");
		else if (!PS_Inmate(t) || p==t) SendClientMessage(p,COLOR_GREY,"/parole [ID заключённого федеральной тюрьмы] [причина]");
		else
		{
			new why[64];
			PS_SetTarget(p,t);
			gPS[p][psAction]=PS_PAROLE;
			if (RestParam(params,pos,why)) PS_Decide(p,t,why);
			else PS_Reason(p,t,PS_PAROLE);
		}
	}
	else if (!strcmp(cmd,"/psearch",true) || !strcmp(cmd,"/pseize",true))
	{
		t=NextPlayerParam(params,pos);
		if (!PS_Guard(p)) SendClientMessage(p,COLOR_GREY,"Доступно охране тюрьмы на смене.");
		else if (!PS_Inmate(t)) SendClientMessage(p,COLOR_GREY,"%s [ID заключённого]",cmd);
		else PS_Search(p,t,!strcmp(cmd,"/pseize",true));
	}
	else return false;
	return true;
}

static bool:PS_InRoom(p)
{
	if (!PS_Fit(p) || !PrMap_Inside(p) || GetPlayerVirtualWorld(p)!=gPS[p][psWorld]) return false;
	new Float:x,Float:y,Float:z;
	GetPlayerPos(p,x,y,z);
	if (gPS[p][psGuest])
		return !Player[p][pJail] && !Player[p][pWanted] && !Player[p][pDuty] && x>=PR_X+PM_GUEST_WEST && y<PR_Y+PM_VISIT_WALL;
	return PS_Inmate(p) && !Pen_Escaping(p) && !Pen_IsIsolated(p) && y>=PR_Y+PM_VISIT_WALL && PrMap_Near(p,PM_VISIT,3.0);
}

stock PrStaff_Tick(playerid)
{
	new p=playerid;
	PrMap_GateSensor(p, Prison_IsGuardOnDuty(p) && PS_Fit(p,true) && !Player[p][pJail] && !PrStaff_Visiting(p));
	if (gPS[p][psViewUntil] && (gettime()>=gPS[p][psViewUntil] || !PS_Guard(p) || !PrMap_Near(p,PM_CAMERA,2.5))) PS_ViewOff(p);
	if (gPS[p][psDutyWorld])
	{
		if (GetPlayerVirtualWorld(p)!=gPS[p][psDutyWorld] || GetPlayerInterior(p)!=PR_INT) gPS[p][psDutyWorld]=0;
		else if (!Prison_IsGuardOnDuty(p) && PS_Fit(p) && !Player[p][pJail])
		{
			gPS[p][psDutyWorld]=0;
			Pen_Warp(p,PM_RELEASE,0);
		}
	}
	if (!PrStaff_Visiting(p)) return;
	new t=gPS[p][psPeer];
	if (gettime()>=gPS[p][psEnd] || !PS_Paired(p,t) || Pen_Locked() || !PS_InRoom(p) || !PS_InRoom(t)) PS_End(p,true);
}
