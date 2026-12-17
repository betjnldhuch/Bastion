// Живой авторынок. Объявление действительно только на площадке.
// В диалогах хранится уникальный номер объявления, а не только слот продавца.
static const Float:gAutoSites[][3] = {
	{2784.0,-1840.0,9.81}, {-2770.0,-282.0,7.04}, {1670.0,2200.0,10.82}, {-182.0,1105.0,19.74}
};
static const gAutoSiteNames[][32] = {
	"Авторынок LS", "Авторынок SF", "Авторынок LV", "Авторынок Fort Carson"
};
#define AM_ROWS 20
#define AM_RANGE 32.0
enum E_AD
{
	adSerial, adSite, adCar, adDb, adPrice, adUntil, adBuyer, adBuyerDb, adRequestUntil
}
enum E_AM_DIALOG
{
	amPrompt, amUntil, amDb, amSite, amOffer, amBuyerDb, amPage, amCount, amRows[AM_ROWS]
}
static gAutoMk[sizeof gAutoSites] = { -1, ... };
static gAutoSerial;
static gAutoAd[MAX_PLAYERS][E_AD];
static gAutoDialog[MAX_PLAYERS][E_AM_DIALOG];

stock AutoMarket_Init()
{
	for (new i; i < sizeof gAutoSites; i++)
	{
		new Float:x = gAutoSites[i][0], Float:y = gAutoSites[i][1], Float:z = gAutoSites[i][2];
		gAutoMk[i] = Marker_Create(MK_AUTOMARKET,i+1,gAutoSiteNames[i],1274,x,y,z,0,0,GPS_TRANSPORT);
		Marker_SetLabel(gAutoMk[i],"Авторынок • /automarket\n{FFFFFF}За рулём — выставить\nПешком — выбрать авто",COLOR_GREEN,25.0);
	}
}

static AM_CancelBids(playerid)
{
	for (new i; i < MAX_PLAYERS; i++)
		if (gAutoAd[i][adSerial] && gAutoAd[i][adBuyer] == playerid)
			gAutoAd[i][adRequestUntil] = 0;
}

stock AutoMarket_OnDisconnect(playerid)
{
	gAutoAd[playerid][adSerial] = 0;
	gAutoDialog[playerid][amPrompt] = 0;
	AM_CancelBids(playerid);
}

static AM_Site(playerid)
{
	for (new i; i < sizeof gAutoSites; i++)
		if (Marker_InRange(playerid,gAutoMk[i],AM_RANGE)) return i;
	return -1;
}

static bool:AM_Car(s,site,v,dbid)
{
	if (!District_Street(s) || AM_Site(s) != site || gPlayerVeh[s] != v || gPlayerVehDb[s] != dbid || dbid <= 0) return false;
	if (!District_RoadVehicle(v) || gVehOwner[v] != Player[s][pDbId] || gVehCargo[v] || IsTrailerAttachedToVehicle(v)) return false;
	new Float:x, Float:y, Float:z, Float:hp;
	GetVehicleHealth(v,hp);
	GetVehicleVelocity(v,x,y,z);
	if (hp < 350.0 || x*x+y*y+z*z > 0.0025) return false;
	if (!Marker_GetPos(gAutoMk[site],x,y,z) || GetVehicleDistanceFromPoint(v,x,y,z) > AM_RANGE) return false;
	return true;
}

static bool:AM_Live(s)
{
	if (!gAutoAd[s][adSerial]) return false;
	if (gettime() >= gAutoAd[s][adUntil] || !AM_Car(s,gAutoAd[s][adSite],gAutoAd[s][adCar],gAutoAd[s][adDb]))
	{
		gAutoAd[s][adSerial] = 0;
		return false;
	}
	return GetPlayerState(s) == PLAYER_STATE_ONFOOT && !IsVehicleOccupied(gAutoAd[s][adCar]);
}

static AM_Find(b,serial)
{
	if (!serial || !District_Street(b) || IsPlayerInAnyVehicle(b)) return -1;
	for (new s; s < MAX_PLAYERS; s++)
		if (s != b && gAutoAd[s][adSerial] == serial && AM_Live(s) && AM_Site(b) == gAutoAd[s][adSite]) return s;
	return -1;
}

static AM_Prompt(playerid,id)
{
	gAutoDialog[playerid][amPrompt] = id;
	gAutoDialog[playerid][amUntil] = gettime()+60;
}

static bool:AM_List(b,site,page)
{
	new text[2300], line[112], name[32], n, skip = page*AM_ROWS;
	for (new s; s < MAX_PLAYERS; s++)
	{
		if (s == b || gAutoAd[s][adSite] != site || !AM_Live(s)) continue;
		if (skip > 0) { skip--; continue; }
		if (n == AM_ROWS) { strcat(text,"\nСледующая страница"); break; }
		Hud_GetVehicleName(GetVehicleModel(gAutoAd[s][adCar]),name);
		format(line,sizeof line,"%s • $%d • %s [%d]",name,gAutoAd[s][adPrice],GetRPName(s),s);
		if (n > 0) strcat(text,"\n");
		strcat(text,line);
		gAutoDialog[b][amRows][n++] = gAutoAd[s][adSerial];
	}
	if (!n) return SendClientMessage(b,COLOR_GREY,"Пока нет предложений. Для продажи останови своё авто здесь и введи /automarket за рулём.");
	gAutoDialog[b][amSite] = site;
	gAutoDialog[b][amPage] = page;
	gAutoDialog[b][amCount] = n;
	AM_Prompt(b,DIALOG_AM_LIST);
	ShowPlayerDialog(b,DIALOG_AM_LIST,DIALOG_STYLE_LIST,gAutoSiteNames[site],"%s","Выбрать","Закрыть",text);
	return true;
}

static bool:AM_Buyer(b,price)
{
	if (Debts_BlockBuy(b)) return false;
	if (Vehicles_CountOwned(b) >= Props_MaxVehicles(b) || GetMoney(b) < price)
	{
		SendClientMessage(b,COLOR_GREY,"Не хватает денег или достигнут лимит транспорта.");
		return false;
	}
	return true;
}

static bool:AM_Transfer(s,b)
{
	new price = gAutoAd[s][adPrice], dbid = gAutoAd[s][adDb], v = gAutoAd[s][adCar];
	if (!AM_Buyer(b,price) || GetMoney(s) > cellmax-price) return false;
	for (new i=1; i < MAX_VEHICLES; i++)
		if (IsValidVehicle(i) && GetVehicleTrailer(i) == v) return false;

	// Покупатель забирает машину через штатный /cars. Его активное авто не затрагиваем.
	new Float:x, Float:y, Float:z, Float:a, query[448];
	GetVehiclePos(v,x,y,z);
	GetVehicleZAngle(v,a);
	format(query,sizeof query,"UPDATE vehicles SET owner=%d,active=0,locked=1,x=%f,y=%f,z=%f,a=%f WHERE id=%d AND owner=%d AND model=%d AND impound=0 AND (SELECT COUNT(*) FROM vehicles WHERE owner=%d)<%d",
		Player[b][pDbId],x,y,z,a,dbid,Player[s][pDbId],GetVehicleModel(v),Player[b][pDbId],Props_MaxVehicles(b));
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return false;
	if (!District_Finish(District_Change(query) && District_Balance(b,-price) && District_Balance(s,price))) return false;
	gAutoAd[s][adSerial] = 0;
	Vehicles_UnloadForPlayer(s);
	GiveMoney(b,-price,"Покупка на авторынке");
	GiveMoney(s,price,"Продажа на авторынке");
	SendClientMessage(s,COLOR_GREEN,"Транспорт №%d продан игроку %s за $%d.",dbid,GetRPName(b),price);
	SendClientMessage(b,COLOR_GREEN,"Транспорт №%d куплен у %s за $%d. Выбери его в /cars.",dbid,GetRPName(s),price);
	Quest_OnVehicle(b);
	return true;
}

stock bool:Cmd_AutoMarket(playerid,const params[])
{
	new s = playerid, opt[12], pos;
	gAutoDialog[s][amPrompt] = 0;
	if (NextParam(params,pos,opt) && !strcmp(opt,"off",true))
	{
		gAutoAd[s][adSerial] = 0;
		AM_CancelBids(s);
		return SendClientMessage(s,COLOR_WHITE,"Объявление снято, заявки отменены.");
	}
	if (!District_Street(s)) return SendClientMessage(s,COLOR_GREY,"Выйди на улицу.");
	new site = AM_Site(s), name[32];
	if (site < 0) return District_Gps(s,gAutoMk,sizeof gAutoMk,"Ближайший авторынок");
	if (GetPlayerState(s) == PLAYER_STATE_DRIVER)
	{
		new v = GetPlayerVehicleID(s);
		if (!AM_Car(s,site,v,gPlayerVehDb[s]))
			return SendClientMessage(s,COLOR_GREY,"Останови здесь личную машину или мотоцикл из салона. Сначала разгрузи и отремонтируй транспорт.");
		gAutoDialog[s][amSite] = site;
		gAutoDialog[s][amDb] = gPlayerVehDb[s];
		Hud_GetVehicleName(GetVehicleModel(v),name);
		new price = Vehicles_GetModelPrice(GetVehicleModel(v));
		AM_Prompt(s,DIALOG_AM_PRICE);
		ShowPlayerDialog(s,DIALOG_AM_PRICE,DIALOG_STYLE_INPUT,"Продажа на авторынке","%s • стоимость в салоне $%d\nУкажи цену от $%d до $%d.\nПотом выйди из машины и оставайся рядом.\nСнять объявление — /automarket off","Выставить","Отмена",name,price,price/2,price*2);
		return true;
	}
	if (AM_Live(s) && gAutoAd[s][adRequestUntil] > gettime())
	{
		new b = gAutoAd[s][adBuyer];
		if (gAutoAd[s][adBuyerDb] == Player[b][pDbId] && AM_Find(b,gAutoAd[s][adSerial]) == s)
		{
			Hud_GetVehicleName(GetVehicleModel(gAutoAd[s][adCar]),name);
			gAutoDialog[s][amOffer] = gAutoAd[s][adSerial];
			gAutoDialog[s][amBuyerDb] = Player[b][pDbId];
			AM_Prompt(s,DIALOG_AM_SELL);
			ShowPlayerDialog(s,DIALOG_AM_SELL,DIALOG_STYLE_MSGBOX,"Подтверждение продажи","Продать %s №%d игроку %s [%d] за $%d?\nМашина перейдёт покупателю сразу.","Продать","Отмена",name,gAutoAd[s][adDb],GetRPName(b),b,gAutoAd[s][adPrice]);
			return true;
		}
		gAutoAd[s][adRequestUntil] = 0;
	}
	return AM_List(s,site,0);
}

stock bool:AutoMarket_TryAlt(playerid)
{
	for (new i; i < sizeof gAutoMk; i++)
		if (Marker_InRange(playerid,gAutoMk[i],2.5)) return Cmd_AutoMarket(playerid,"");
	return false;
}

stock bool:AutoMarket_OnDialog(playerid,dialogid,response,listitem,const inputtext[])
{
	if (dialogid < DIALOG_AM_LIST || dialogid > DIALOG_AM_SELL) return false;
	new p = playerid, prompt = gAutoDialog[p][amPrompt], site = gAutoDialog[p][amSite];
	gAutoDialog[p][amPrompt] = 0;
	if (prompt != dialogid || gAutoDialog[p][amUntil] <= gettime() || !District_Street(p)) return true;
	if (dialogid == DIALOG_AM_SELL)
	{
		new b = gAutoAd[p][adBuyer];
		if (gAutoDialog[p][amOffer] != gAutoAd[p][adSerial] || gAutoDialog[p][amBuyerDb] != gAutoAd[p][adBuyerDb] || gAutoAd[p][adRequestUntil] <= gettime()) return true;
		gAutoAd[p][adRequestUntil] = 0;
		if (!IsPlayerConnected(b) || Player[b][pDbId] != gAutoDialog[p][amBuyerDb]) return true;
		if (response && AM_Find(b,gAutoAd[p][adSerial]) == p && AM_Transfer(p,b)) return true;
		SendClientMessage(b,COLOR_GREY,"Сделка на авторынке отменена.");
		return SendClientMessage(p,COLOR_GREY,"Сделка отменена. Деньги и владелец не изменились.");
	}
	if (!response || AM_Site(p) != site) return true;
	if (dialogid == DIALOG_AM_PRICE)
	{
		new v = GetPlayerVehicleID(p);
		if (GetPlayerState(p) != PLAYER_STATE_DRIVER || !AM_Car(p,site,v,gAutoDialog[p][amDb])) return true;
		new cost = Vehicles_GetModelPrice(GetVehicleModel(v));
		if (strlen(inputtext)>9 || !IsNumeric(inputtext) || strval(inputtext)<cost/2 || strval(inputtext)>cost*2)
			return SendClientMessage(p,COLOR_GREY,"Недопустимая цена. Повтори /automarket.");
		gAutoAd[p][adSerial] = ++gAutoSerial;
		gAutoAd[p][adSite] = site;
		gAutoAd[p][adCar] = v;
		gAutoAd[p][adDb] = gPlayerVehDb[p];
		gAutoAd[p][adPrice] = strval(inputtext);
		gAutoAd[p][adUntil] = gettime()+900;
		gAutoAd[p][adRequestUntil] = 0;
		return SendClientMessage(p,COLOR_GREEN,"Цена $%d на 15 мин. Выйди из авто, оставайся на рынке. Отмена — /automarket off.",gAutoAd[p][adPrice]);
	}
	new serial = gAutoDialog[p][amOffer];
	if (dialogid == DIALOG_AM_LIST)
	{
		if (listitem == AM_ROWS && gAutoDialog[p][amCount] == AM_ROWS) return AM_List(p,site,gAutoDialog[p][amPage]+1);
		if (listitem < 0 || listitem >= gAutoDialog[p][amCount]) return true;
		serial = gAutoDialog[p][amRows][listitem];
	}
	new s = AM_Find(p,serial);
	if (s < 0) return SendClientMessage(p,COLOR_GREY,"Объявление уже недоступно.");
	if (gAutoAd[s][adRequestUntil] > gettime()) return SendClientMessage(p,COLOR_GREY,"Продавец уже рассматривает заявку.");
	if (dialogid == DIALOG_AM_LIST)
	{
		new name[32], model = GetVehicleModel(gAutoAd[s][adCar]);
		Hud_GetVehicleName(model,name);
		gAutoDialog[p][amOffer] = serial;
		AM_Prompt(p,DIALOG_AM_BUY);
		ShowPlayerDialog(p,DIALOG_AM_BUY,DIALOG_STYLE_MSGBOX,"Покупка на авторынке","%s №%d • %s [%d]\nВ салоне $%d. Цена продавца $%d.\n\nЗаявка на 45 сек. После согласия продавца деньги спишутся сразу.\nОтменить заявку — /automarket off.","Купить","Отмена",name,gAutoAd[s][adDb],GetRPName(s),s,Vehicles_GetModelPrice(model),gAutoAd[s][adPrice]);
		return true;
	}
	if (!AM_Buyer(p,gAutoAd[s][adPrice])) return true;
	AM_CancelBids(p);
	gAutoAd[s][adBuyer] = p;
	gAutoAd[s][adBuyerDb] = Player[p][pDbId];
	gAutoAd[s][adRequestUntil] = gettime()+45;
	SendClientMessage(s,COLOR_YELLOW,"%s [%d] готов купить машину за $%d. Подтверди через /automarket в течение 45 секунд.",GetRPName(p),p,gAutoAd[s][adPrice]);
	return SendClientMessage(p,COLOR_GREEN,"Заявка отправлена. Оставайся на площадке пешком, дождись решения продавца.");
}
