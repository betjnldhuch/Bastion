// Общий блок Бон-Каунти. В pen_items бит 0 — пропуск, 1 — рация,
// 2–3 — группировка, 4–7 — спортивный авторитет за текущий срок.
// Заявки и события намеренно живут только до выхода из игры.
enum E_HALL
{
	hlPrompt, hlPromptUntil, hlSeller, hlTradeEnd, hlHelper, hlHelpEnd, hlHelpCooldown,
	hlShot, hlRest, hlScore, hlVote, hlCaptor, hlInviteEnd
}
static gHall[MAX_PLAYERS][E_HALL];
static gRiotEnd, gRiotNext, gHostage = INVALID_PLAYER_ID, gLeader = INVALID_PLAYER_ID, gReleaseAt;
static const gCrews[][] = {"Одиночка","Север","Каньон","Сталь"};

stock Hall_Crew(p) { return (Pen_Items(p) >> 2) & 3; }
stock Hall_Respect(p) { return Pen_Done(p) + ((Pen_Items(p) >> 4) & 15); }
stock bool:Hall_Held(p) { return p == gHostage && gettime() < gReleaseAt; }
stock bool:Hall_Ready(p)
{
	return p >= 0 && p < MAX_PLAYERS && IsPlayerConnected(p) && Player[p][pLogged]
		&& GetPlayerState(p) == PLAYER_STATE_ONFOOT && Pen_CanVisit(p);
}

static Hall_Announce(const message[])
{
	for (new i; i < MAX_PLAYERS; i++)
		if (IsPlayerConnected(i) && Player[i][pLogged] && (Prison_IsInmate(i) || Prison_IsGuardOnDuty(i)))
			SendClientMessage(i,COLOR_YELLOW,"%s",message);
}

static Hall_Free()
{
	if (gHostage == INVALID_PLAYER_ID) return;
	new p = gHostage;
	gHostage = gLeader = INVALID_PLAYER_ID;
	gReleaseAt = 0;
	if (IsPlayerConnected(p) && GetPlayerSpecialAction(p) == SPECIAL_ACTION_HANDSUP)
		SetPlayerSpecialAction(p,SPECIAL_ACTION_NONE);
	Hall_Announce("Заложник освобождён. Охрана снова в строю.");
}

stock Hall_Reset(p)
{
	if (p == gHostage || p == gLeader) Hall_Free();
	new empty[E_HALL];
	gHall[p] = empty;
	for (new i; i < MAX_PLAYERS; i++)
	{
		if (gHall[i][hlSeller] == p+1) gHall[i][hlTradeEnd] = 0;
		if (gHall[i][hlHelper] == p+1) gHall[i][hlHelpEnd] = 0;
		if (gHall[i][hlCaptor] == p+1) gHall[i][hlInviteEnd] = 0;
	}
}

stock Hall_Info(p)
{
	new members;
	for (new i; i < MAX_PLAYERS; i++)
		if (Prison_IsInmate(i) && Hall_Crew(p) && Hall_Crew(i) == Hall_Crew(p)) members++;
	return ShowPlayerDialog(p,DIALOG_HELP,DIALOG_STYLE_MSGBOX,"Бон-Каунти • жизнь блока",
		"Группа %s • участников %d • авторитет %d\n/pband 1 Север, 2 Каньон, 3 Сталь. Выбор до конца срока.\nНаряд и точный бросок дают авторитет. /ball в центре площадки.\n/pmarket в кладовой. Предложить рацию /psell ID, купить /pbuy ID.\n/riot в центре двора. Трое, двое из одной группы, авторитет лидера 3.\n/hostage ID во время бунта. Охрана может освободить /freeguard.\nДля помощи снаружи попроси друга в сквере ввести /assistpen ID.",
		"Закрыть","",gCrews[Hall_Crew(p)],members,Hall_Respect(p));
}

// Один общий мяч на кольцо. Двенадцать коротких отрезков параболы,
// затем падение за кольцом. Начало броска не блокирует второе кольцо.
static gBall[2], Float:gStartX[2], Float:gStartY[2], Float:gEndY[2];

forward Hall_Flight(side,step);
public Hall_Flight(side,step)
{
	if (side<0 || side>1 || !gBall[side]) return 0;
	if (step>15)
	{
		DestroyObject(gBall[side]);
		gBall[side]=0;
		return 1;
	}
	new Float:t=float(step)/12.0, Float:endX=PR_X+(side ? 10.90 : -10.90);
	new Float:x=gStartX[side]+(endX-gStartX[side])*(t<1.0 ? t : 1.0);
	new Float:y=gStartY[side]+(gEndY[side]-gStartY[side])*(t<1.0 ? t : 1.0);
	new Float:z=PR_Z+1.9+0.97*t+10.0*t*(1.0-t);
	if (step==15) z=PR_Z+0.16;
	new Float:ox,Float:oy,Float:oz;
	GetObjectPos(gBall[side],ox,oy,oz);
	new Float:speed=floatsqroot((x-ox)*(x-ox)+(y-oy)*(y-oy)+(z-oz)*(z-oz))*10.0;
	MoveObject(gBall[side],x,y,z,speed);
	SetTimerEx("Hall_Flight",100,false,"ii",side,step+1);
	return 1;
}

static bool:Hall_Ball(p)
{
	if (!Hall_Ready(p) || !PrMap_Near(p,PM_COURT,3.0))
		return SendClientMessage(p,COLOR_GREY,"Встань в центр северной площадки и заверши наряд.");
	new now = gettime();
	if (now < gHall[p][hlRest]) return SendClientMessage(p,COLOR_GREY,"Следующий бросок через %d сек.",gHall[p][hlRest]-now);
	new Float:x,Float:y,Float:z;
	GetPlayerPos(p,x,y,z);
	new side = x>=PR_X ? 1 : 0;
	if (gBall[side]) return SendClientMessage(p,COLOR_GREY,"Дождись падения мяча или перейди на другую сторону центра.");
	new tick = GetTickCount(), elapsed = tick-gHall[p][hlShot];
	if (!gHall[p][hlShot] || elapsed < 0 || elapsed > 4000)
	{
		gHall[p][hlShot] = tick;
		SetPlayerFacingAngle(p,side ? 270.0 : 90.0);
		ApplyAnimation(p,"BSKTBALL","BBALL_idleloop",4.0,true,false,false,false,4000);
		GameTextForPlayer(p,"~y~ALT ~w~1.5 s",3000,4);
		return SendClientMessage(p,COLOR_YELLOW,"Бросок в ближнее кольцо! Через 1,5 сек. снова нажми ALT или /ball.");
	}
	gHall[p][hlShot] = 0;
	gHall[p][hlRest] = now+6;
	gStartX[side]=x;
	gStartY[side]=y;
	gEndY[side]=PR_Y+40.0+(elapsed<1200 ? -1.2 : (elapsed>1800 ? 1.2 : 0.0));
	gBall[side]=CreateObject(2114,x,y,PR_Z+1.9,0.0,0.0,0.0,36.0);
	if (gBall[side]!=INVALID_OBJECT_ID && gBall[side]) Hall_Flight(side,1);
	else gBall[side]=0;
	ApplyAnimation(p,"BSKTBALL","BBALL_Jump_Shot",4.0,false,false,false,false,1500);
	if (elapsed < 1200 || elapsed > 1800)
		return SendClientMessage(p,COLOR_GREY,"Мимо • %d мс. Цель 1200–1800 мс.",elapsed);
	gHall[p][hlScore] += 2;
	if (((Pen_Items(p)>>4)&15)<15) Pen_SetItems(p,Pen_Items(p)+16);
	PlayerPlaySound(p,1058,0.0,0.0,0.0);
	return SendClientMessage(p,COLOR_GREEN,"Попадание! Очки %d • авторитет %d.",gHall[p][hlScore],Hall_Respect(p));
}

static bool:Hall_Trade(p,t,bool:accept)
{
	if (!Hall_Ready(p) || !Hall_Ready(t) || p == t || !IsPlayerNearPlayer(p,t,2.5))
		return SendClientMessage(p,COLOR_GREY,"Оба должны быть рядом в блоке, вне смены.");
	new seller = accept ? t : p, buyer = accept ? p : t;
	if (!(Pen_Items(seller)&2) || (Pen_Items(buyer)&2) || Pen_Tokens(buyer)<2)
		return SendClientMessage(p,COLOR_GREY,"Продавцу нужна рация, покупателю — 2 жетона и свободное место.");
	if (!accept)
	{
		gHall[t][hlSeller] = p+1;
		gHall[t][hlTradeEnd] = gettime()+20;
		SendClientMessage(t,COLOR_YELLOW,"%s предлагает рацию за 2 жетона. В течение 20 сек. введи /pbuy %d.",GetRPName(p),p);
		return SendClientMessage(p,COLOR_GREEN,"Предложение отправлено.");
	}
	if (gHall[p][hlSeller]!=t+1 || gettime()>=gHall[p][hlTradeEnd])
		return SendClientMessage(p,COLOR_GREY,"Нет предложения от этого игрока.");
	gHall[p][hlTradeEnd] = 0;
	if (!Pen_TradeRadio(seller,buyer)) return SendClientMessage(p,COLOR_RED,"Сделка отменена.");
	SendClientMessage(t,COLOR_GREEN,"Получено 2 жетона за рацию.");
	return SendClientMessage(p,COLOR_GREEN,"Рация куплена. Она сократит подготовку следующего побега.");
}

static bool:Hall_Outside(p)
{
	return p>=0 && p<MAX_PLAYERS && IsPlayerConnected(p) && Player[p][pLogged] && !Player[p][pJail]
		&& !Player[p][pDuty] && !Player[p][pCuffed] && !Player[p][pDied] && !Admin_IsInAJail(p)
		&& !Admin_IsSpectating(p) && !Wound_IsWounded(p) && !Kidnap_IsTied(p)
		&& !GetPlayerInterior(p) && !GetPlayerVirtualWorld(p) && GetPlayerState(p)==PLAYER_STATE_ONFOOT
		&& IsPlayerInRangeOfPoint(p,4.0,204.65,2335.0,17.3);
}

stock Hall_Bonus(p)
{
	new bonus;
	if (Pen_Items(p)&2) bonus += 3;
	if (gRiotEnd > gettime() && gHall[p][hlVote] > gettime()) bonus += 2;
	if (gHall[p][hlHelpEnd] > gettime() && Hall_Outside(gHall[p][hlHelper]-1)) bonus += 4;
	return bonus;
}

stock Hall_Assisted(p)
{
	if (gHall[p][hlHelpEnd] > gettime() && Hall_Outside(gHall[p][hlHelper]-1))
	{
		new h = gHall[p][hlHelper]-1;
		SendClientMessage(h,COLOR_YELLOW,"Сигнал принят. Подготовка побега ускорена на 4 секунды.");
		PrStaff_Log(h,p,"Сигнал из сквера при побеге");
		Prison_MessageGuards("У восточного сквера замечен сообщник беглеца.");
	}
	gHall[p][hlHelpEnd] = 0;
}

static bool:Hall_Riot(p)
{
	new now=gettime();
	if (!Hall_Ready(p) || !PrMap_Near(p,PM_YARD,6.0) || !Hall_Crew(p))
		return SendClientMessage(p,COLOR_GREY,"Вступи в группировку и подойди к центру двора вне смены.");
	if (now < gRiotEnd) return SendClientMessage(p,COLOR_GREY,"Бунт уже идёт. До конца %d сек.",gRiotEnd-now);
	if (now < gRiotNext || Pen_ToCount() < 65) return SendClientMessage(p,COLOR_GREY,"Скоро проверка или блок под наблюдением.");
	gHall[p][hlVote] = now+30;
	new count, best, allies;
	for (new i; i<MAX_PLAYERS; i++)
	{
		if (gHall[i][hlVote]<=now || !Hall_Ready(i) || !PrMap_Near(i,PM_YARD,6.0)) continue;
		count++;
		if (Hall_Crew(i)==Hall_Crew(p)) allies++;
		best = max(best,Hall_Respect(i));
	}
	if (count<3 || best<3 || allies<2)
		return SendClientMessage(p,COLOR_YELLOW,"Сбор на 30 сек. Участники %d/3 • авторитет %d/3 • из твоей группы %d/2.",count,best,allies);
	gRiotEnd=now+60;
	gRiotNext=now+600;
	for (new i; i<MAX_PLAYERS; i++)
	{
		if (gHall[i][hlVote]<=now) continue;
		gHall[i][hlVote] = Hall_Ready(i) && PrMap_Near(i,PM_YARD,6.0) ? gRiotEnd : 0;
	}
	PrStaff_Log(p,p,"Бунт в общем блоке");
	Hall_Announce("Бунт на 60 секунд! Участники готовят побег на 2 сек. быстрее. Тревога остановит бунт.");
	return true;
}

stock Hall_Tick()
{
	if (!gRiotEnd) return;
	if (gettime()>=gRiotEnd || Pen_Locked())
	{
		gRiotEnd=0;
		for (new i; i<MAX_PLAYERS; i++) gHall[i][hlVote]=0;
		Hall_Free();
		Hall_Announce("Бунт в общем блоке завершён.");
	}
	else if (gHostage!=INVALID_PLAYER_ID && (gettime()>=gReleaseAt || !Hall_Ready(gLeader)
		|| !Prison_IsGuardOnDuty(gHostage) || !PrMap_Inside(gHostage) || !IsPlayerNearPlayer(gLeader,gHostage,4.0)))
		Hall_Free();
}

static bool:Hall_Capture(p,t,bool:accept)
{
	new now=gettime();
	if (gRiotEnd<=now || gHostage!=INVALID_PLAYER_ID || !Hall_Ready(p) || gHall[p][hlVote]<=now
		|| t<0 || t>=MAX_PLAYERS || !IsPlayerConnected(t) || !Prison_IsGuardOnDuty(t)
		|| !PrMap_Inside(t) || !IsPlayerNearPlayer(p,t,2.5) || GetPlayerState(t)!=PLAYER_STATE_ONFOOT
		|| Player[t][pCuffed] || Player[t][pDied] || Player[t][pJail] || Wound_IsWounded(t) || Kidnap_IsTied(t))
		return SendClientMessage(accept ? t : p,COLOR_GREY,"Нужны участник бунта и охранник рядом в блоке.");
	if (!accept)
	{
		gHall[t][hlCaptor]=p+1;
		gHall[t][hlInviteEnd]=now+12;
		SendClientMessage(t,COLOR_YELLOW,"Захват RP от %s. Принять на 30 сек. — /pvol %d. Выход /freeguard.",GetRPName(p),p);
		return SendClientMessage(p,COLOR_YELLOW,"Ожидай ответа охранника.");
	}
	if (gHall[t][hlCaptor]!=p+1 || gHall[t][hlInviteEnd]<=now)
		return SendClientMessage(t,COLOR_GREY,"Приглашение истекло.");
	gHall[t][hlInviteEnd]=0;
	gHostage=t;
	gLeader=p;
	gReleaseAt=min(gRiotEnd,now+30);
	SetPlayerSpecialAction(t,SPECIAL_ACTION_HANDSUP);
	PrStaff_Log(p,t,"Захват охранника во время бунта");
	Hall_Announce("Участники бунта взяли охранника в заложники. Освободить рядом — /freeguard.");
	return true;
}

stock Hall_Response(p,dialogid,response,const inputtext[])
{
	if (dialogid!=gHall[p][hlPrompt]) return;
	gHall[p][hlPrompt]=0;
	if (!response || gettime()>=gHall[p][hlPromptUntil]) return;
	if (dialogid==DIALOG_HALL_ASSIST) Hall_Command(p,"/assistpen",inputtext);
	else if (dialogid==DIALOG_HALL_RADIO) Hall_Command(p,"/pmarket","");
}

stock bool:Hall_Alt(p)
{
	if (Hall_Outside(p))
	{
		gHall[p][hlPrompt]=DIALOG_HALL_ASSIST;
		gHall[p][hlPromptUntil]=gettime()+30;
		return ShowPlayerDialog(p,DIALOG_HALL_ASSIST,DIALOG_STYLE_INPUT,"Сквер 03 • сигнал",
			"Введи ID заключённого с пропуском.\nОставайся здесь до начала побега. Сигнал действует 90 секунд.","Подать сигнал","Отмена");
	}
	if (!GetPlayerInterior(p) && !GetPlayerVirtualWorld(p) && IsPlayerInRangeOfPoint(p,5.0,184.0,2324.0,18.1))
		return ShowPlayerDialog(p,DIALOG_HELP,DIALOG_STYLE_MSGBOX,"Бон-Каунти • приёмная",
			"01  КПП слева от проезда. Подойди пешком и нажми ALT.\n02  Проезд охраны на смене.\n03  Открытый сквер за восточной аркой.\n\n/visit ID • заявка на свидание до двух минут.\n/parcel • передача еды и воды. /endvisit • завершить.\nВо время тревоги и переклички приём приостановлен.","Закрыть","");
	if (!Hall_Ready(p)) return false;
	if (PrMap_Near(p,PM_COURT,3.0)) return Hall_Ball(p);
	if (PrMap_Near(p,PM_MARKET))
	{
		gHall[p][hlPrompt]=DIALOG_HALL_RADIO;
		gHall[p][hlPromptUntil]=gettime()+20;
		return ShowPlayerDialog(p,DIALOG_HALL_RADIO,DIALOG_STYLE_MSGBOX,"Кладовая • рация",
			"Цена — 1 жетон. Нужна группировка и авторитет 3.\nРация ускоряет побег на 3 сек. Охрана может её изъять.\nПродажа игроку — /psell ID.","Купить","Отмена");
	}
	return false;
}

stock bool:Hall_Command(p,const cmd[],const params[])
{
	new pos;
	if (!strcmp(cmd,"/assistpen",true))
	{
		new t=NextPlayerParam(params,pos);
		if (!Hall_Outside(p) || !Hall_Ready(t) || p==t || !(Pen_Items(t)&1) || gettime()<gHall[p][hlHelpCooldown])
			return SendClientMessage(p,COLOR_GREY,"Подойди пешком в сквер 03 вне смены. Заключённому нужен пропуск. Сигнал раз в 90 сек.");
		gHall[t][hlHelper]=p+1;
		gHall[t][hlHelpEnd]=gettime()+90;
		gHall[p][hlHelpCooldown]=gettime()+90;
		SendClientMessage(t,COLOR_YELLOW,"Снаружи помогают с побегом! В течение 90 сек. начни /escape, пока сообщник в сквере.");
		return SendClientMessage(p,COLOR_GREEN,"Оставайся в сквере до начала побега. Сигнал действует 90 сек.");
	}
	if (!strcmp(cmd,"/freeguard",true))
	{
		if (gHostage==INVALID_PLAYER_ID || (p!=gHostage && p!=gLeader && !(Prison_IsGuardOnDuty(p)
			&& PrMap_Inside(p) && IsPlayerNearPlayer(p,gHostage,3.0))))
			return SendClientMessage(p,COLOR_GREY,"Охраннику нужно подойти к заложнику.");
		Hall_Free();
		return true;
	}
	if (!strcmp(cmd,"/pvol",true)) return Hall_Capture(NextPlayerParam(params,pos),p,true);
	if (!strcmp(cmd,"/ball",true)) return Hall_Ball(p);
	if (!strcmp(cmd,"/riot",true)) return Hall_Riot(p);
	if (!strcmp(cmd,"/hostage",true)) return Hall_Capture(p,NextPlayerParam(params,pos),false);
	if (!strcmp(cmd,"/psell",true)) return Hall_Trade(p,NextPlayerParam(params,pos),false);
	if (!strcmp(cmd,"/pbuy",true)) return Hall_Trade(p,NextPlayerParam(params,pos),true);
	if (!strcmp(cmd,"/pband",true))
	{
		if (!Hall_Ready(p)) return SendClientMessage(p,COLOR_GREY,"Доступно в общем блоке вне смены.");
		if (Hall_Crew(p) || strlen(params)!=1 || params[0]<'1' || params[0]>'3') { Hall_Info(p); return true; }
		if (!Pen_SetItems(p,Pen_Items(p) | ((params[0]-'0')<<2))) return SendClientMessage(p,COLOR_RED,"Не удалось вступить.");
		return SendClientMessage(p,COLOR_GREEN,"Ты в группировке «%s». Сдавай наряды и играй в баскетбол для авторитета.",gCrews[Hall_Crew(p)]);
	}
	if (!strcmp(cmd,"/pmarket",true))
	{
		if (!Hall_Ready(p) || !PrMap_Near(p,PM_MARKET) || Hall_Respect(p)<3 || !Hall_Crew(p) || (Pen_Items(p)&2))
			return SendClientMessage(p,COLOR_GREY,"Кладовая на северо-востоке. Нужны группа, авторитет 3 и свободное место для рации.");
		if (!Pen_BuyRadio(p)) return SendClientMessage(p,COLOR_GREY,"Покупка отменена. Цена — 1 жетон.");
		return SendClientMessage(p,COLOR_GREEN,"Рация сократит подготовку побега на 3 сек. Продать — /psell ID.");
	}
	return false;
}
