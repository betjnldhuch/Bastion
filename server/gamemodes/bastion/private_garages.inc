// Личные боксы не используют таблицу garages (СТО и штрафстоянки).
// Индекс + 1 — постоянный номер бокса и маркера. Новые строки добавлять только в конец.
enum E_PRIVATE_BOX
{
	pgArea[24], pgCost, Float:pgX, Float:pgY, Float:pgZ, Float:pgAngle,
	Float:pgParkX, Float:pgParkY, Float:pgParkZ
}
static const gPrivateBoxes[][E_PRIVATE_BOX] =
{
	{ "Fort Carson", 150000, -360.766, 1192.758, 19.742, 180.0, -360.766, 1189.958, 19.292 },
	{ "Verdant Meadows", 150000, 428.484, 2546.516, 16.232, 90.0, 425.684, 2546.516, 15.844 },
	{ "Palomino Creek", 150000, 2229.242, 167.234, 27.477, 180.0, 2231.242, 164.434, 27.022 },
	{ "Dillimore", 150000, 786.008, -494.367, 17.336, 180.0, 786.008, -497.167, 16.886 },
	{ "Ganton", 250000, 2505.523, -1689.492, 13.550, 0.0, 2505.523, -1686.692, 13.097 },
	{ "Mulholland", 350000, 1352.984, -625.208, 109.133, 19.2, 1352.064, -622.563, 108.683 },
	{ "El Corona", 250000, 1698.906, -2090.242, 13.547, 180.0, 1698.906, -2093.042, 13.097 },
	{ "Santa Maria Beach", 250000, 322.414, -1770.531, 4.752, 180.0, 322.414, -1773.331, 4.359 },
	{ "Calton Heights", 250000, -2107.195, 898.430, 76.711, 0.0, -2105.195, 901.230, 76.261 },
	{ "Hashbury", 250000, -2455.617, -123.062, 26.090, 90.0, -2458.417, -123.062, 25.473 },
	{ "Paradiso", 350000, -2694.008, 819.945, 49.984, 180.0, -2696.008, 817.145, 49.378 },
	{ "Rockshore East", 250000, 2448.047, 698.078, 11.461, 90.0, 2445.247, 698.078, 11.011 },
	{ "Red Sands West", 250000, 1407.141, 1904.688, 11.461, 90.0, 1404.341, 1902.688, 11.011 },
	{ "Prickle Pine", 250000, 1280.195, 2529.812, 10.820, 270.0, 1282.995, 2529.812, 10.370 },
	{ "Whitewood Estates", 250000, 928.047, 2014.062, 11.461, 90.0, 925.247, 2012.062, 11.011 },
	{ "Dillimore", 150000, 762.994, -504.231, 17.336, 180.0, 762.994, -507.231, 16.886 },
	{ "Dillimore", 150000, 757.772, -581.942, 17.336, 90.0, 754.772, -581.942, 16.886 },
	{ "Palomino Creek", 150000, 2187.853, -46.511, 27.477, 270.0, 2190.853, -46.511, 27.027 },
	{ "Palomino Creek", 150000, 2444.095, -54.215, 27.477, 0.0, 2444.095, -51.215, 27.027 },
	{ "LV North", 250000, 1644.997, 2603.298, 10.820, 180.0, 1644.997, 2600.298, 10.370 },
	{ "LV North", 250000, 1633.576, 2746.720, 10.820, 180.0, 1633.576, 2743.720, 10.370 },
	{ "LV Northeast", 250000, 1928.544, 2657.774, 10.820, 180.0, 1928.544, 2654.774, 10.370 },
	{ "LV Northeast", 250000, 2063.333, 2657.774, 10.820, 180.0, 2063.333, 2654.774, 10.370 },
	{ "LS North", 250000, 1460.428, -629.542, 95.719, 179.5, 1460.402, -632.542, 95.310 },
	{ "LS North", 250000, 1540.391, -841.722, 64.336, 90.1, 1537.391, -841.729, 64.132 },
	{ "SF South", 250000, -2721.135, -181.465, 4.336, 270.0, -2718.135, -181.465, 3.886 },
	{ "SF South", 250000, -2793.787, -92.395, 7.188, 90.0, -2796.787, -92.395, 6.738 },
	{ "SF West", 250000, -2637.011, 166.693, 4.328, 180.0, -2637.011, 163.693, 3.878 },
	{ "SF West", 250000, -2721.163, 6.871, 4.336, 270.0, -2718.163, 6.871, 3.886 },
	{ "SF North", 250000, -2015.688, 887.201, 45.445, 270.0, -2012.688, 887.201, 44.995 },
	{ "LS Temple", 250000, 1112.563, -732.418, 100.133, 90.1, 1109.563, -732.424, 99.929 },
	{ "LS Temple", 250000, 1024.980, -774.622, 103.000, 180.5, 1025.006, -777.622, 102.693 },
	{ "LS Hills", 350000, 908.327, -662.682, 116.890, 236.0, 910.814, -664.359, 116.481 },
	{ "LS Hills", 350000, 795.833, -838.275, 60.633, 190.5, 796.379, -841.225, 60.185 },
	{ "LS Richman", 350000, 690.886, -1075.458, 49.422, 60.0, 688.288, -1073.958, 49.013 },
	{ "LS Richman", 350000, 479.668, -1093.897, 82.359, 358.0, 479.772, -1090.899, 81.950 },
	{ "ГСК Северный", 150000, 1611.549, 2808.210, 10.820, 0.0, 1611.549, 2811.210, 10.370 },
	{ "ГСК Северный", 150000, 1648.010, 2808.210, 10.820, 0.0, 1648.010, 2811.210, 10.370 },
	{ "ГСК Северный", 150000, 1666.237, 2808.210, 10.820, 0.0, 1666.237, 2811.210, 10.370 },
	{ "ГСК Дохерти", 150000, -2618.834, 91.718, 4.336, 270.0, -2615.334, 91.718, 3.886 },
	{ "ГСК Дохерти", 150000, -2618.834, 105.778, 4.336, 270.0, -2615.834, 105.778, 3.886 },
	{ "ГСК Дохерти", 150000, -2618.838, 118.426, 4.336, 270.0, -2615.838, 118.426, 3.886 },
	{ "ГСК Дохерти", 150000, -2618.828, 134.356, 4.336, 270.0, -2615.828, 134.356, 3.886 },
	{ "ГСК Океан", 150000, -2793.790, 101.207, 7.188, 90.0, -2797.290, 101.207, 6.738 },
	{ "ГСК Океан", 150000, -2793.790, 117.086, 7.188, 90.0, -2796.790, 117.086, 6.738 },
	{ "ГСК Океан", 150000, -2793.788, 135.684, 7.188, 90.0, -2797.288, 135.684, 6.738 },
	{ "ГСК Паломино", 150000, 2254.613, -134.389, 27.477, 0.0, 2254.613, -131.389, 27.027 },
	{ "ГСК Паломино", 150000, 2263.225, -135.703, 27.477, 0.0, 2263.225, -132.703, 27.027 },
	{ "ГСК Паломино", 150000, 2299.024, -124.215, 27.477, 0.0, 2299.024, -121.215, 27.027 }
};

#define PG_WORLD 600000
#define PG_X 2750.0
#define PG_Y -2700.0
#define PG_Z 1500.0

static gBoxMk[sizeof gPrivateBoxes] = { -1, ... };
static gBoxOwner[sizeof gPrivateBoxes];
static gBoxChoice[MAX_PLAYERS] = { -1, ... };
static gBoxPrompt[MAX_PLAYERS];

static bool:Box_Shell()
{
	// Один пустой зал, отдельный виртуальный мир для каждого владельца.
	static const Float:panels[][5] = {
		{0.0,0.0,-0.086,90.0,0.0}, {0.0,0.0,4.086,90.0,0.0},
		{-4.8,0.0,-1.25,0.0,0.0}, {4.8,0.0,-1.25,0.0,0.0},
		{0.0,4.8,-1.25,0.0,90.0}, {0.0,-4.8,-1.25,0.0,90.0}
	};
	new objects[sizeof panels];
	for (new i; i < sizeof panels; i++)
	{
		new o = CreateObject(19377,PG_X+panels[i][0],PG_Y+panels[i][1],PG_Z+panels[i][2],0.0,panels[i][3],panels[i][4],80.0);
		if (o == INVALID_OBJECT_ID)
		{
			for (new j; j < i; j++) DestroyObject(objects[j]);
			return false;
		}
		objects[i] = o;
		if (i == 0) SetObjectMaterial(o,0,10101,"2notherbuildsfe","Bow_Abpave_Gen",0xFF989EA4);
		else if (i == 1 || i == 5) SetObjectMaterial(o,0,10765,"airportgnd_sfse","white",i == 1 ? 0xFFE5E5DC : 0xFF334957);
		else SetObjectMaterial(o,0,9514,"711_sfw","brick",0xFFD8CCBD);
	}
	return true;
}

static Box_Label(g)
{
	new text[144];
	Marker_SetDefaultModel(gBoxMk[g],gBoxOwner[g] ? 1272 : 1273);
	if (gBoxOwner[g])
		format(text,sizeof text,"Гараж №%d • %s\n{FFFFFF}Частная собственность\nALT или /garage",g+1,gPrivateBoxes[g][pgArea]);
	else
		format(text,sizeof text,"Гараж №%d • %s\n{FFFFFF}Продаётся за $%d\nALT или /garage",g+1,gPrivateBoxes[g][pgArea],gPrivateBoxes[g][pgCost]);
	Marker_SetLabel(gBoxMk[g],text,gBoxOwner[g] ? COLOR_ORANGE : COLOR_GREEN,12.0);
}

stock PrivateGarage_Init()
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS private_garages(id INTEGER PRIMARY KEY, owner INTEGER UNIQUE)")) return;
	if (!Box_Shell()) { print("[Garages] Could not create interior"); return; }
	new query[448], name[32], count;
	for (new g; g < sizeof gPrivateBoxes; g++)
	{
		new Float:x = gPrivateBoxes[g][pgX], Float:y = gPrivateBoxes[g][pgY], Float:z = gPrivateBoxes[g][pgZ];
		// Владелец сохраняет бокс даже после ручных перестановок на сервере.
		format(query,sizeof query,"INSERT OR IGNORE INTO private_garages(id) SELECT %d WHERE NOT EXISTS(SELECT 1 FROM (SELECT x,y,z FROM houses WHERE oint=0 AND oworld=0 UNION ALL SELECT x,y,z FROM businesses WHERE oint=0 AND oworld=0 UNION ALL SELECT x,y,z FROM garages) WHERE abs(x-(%f))<4 AND abs(y-(%f))<4 AND abs(z-(%f))<4)",g+1,x,y,z);
		if (!CityProperty_Exec(query)) continue;
		new DBResult:r = DB_ExecuteQuery(gDB,"SELECT IFNULL(owner,0) FROM private_garages WHERE id=%d",g+1);
		if (r == DBResult:0) continue;
		if (!DB_GetRowCount(r)) { DB_FreeResultSet(r); continue; }
		gBoxOwner[g] = DB_GetFieldInt(r,0);
		DB_FreeResultSet(r);
		format(name,sizeof name,"Гараж %d • %s",g+1,gPrivateBoxes[g][pgArea]);
		gBoxMk[g] = Marker_Create(MK_PRIVATE_GARAGE,g+1,name,gBoxOwner[g] ? 1272 : 1273,x,y,z,0,0,GPS_TRANSPORT,gPrivateBoxes[g][pgAngle]);
		if (gBoxMk[g] < 0) continue;
		Box_Label(g);
		count++;
	}
	printf("[Garages] %d private boxes",count);
}

stock PrivateGarage_Reset(playerid)
{
	gBoxChoice[playerid] = -1;
	gBoxPrompt[playerid] = 0;
}

static Box_Mine(playerid)
{
	for (new g; g < sizeof gPrivateBoxes; g++)
		if (gBoxOwner[g] == Player[playerid][pDbId]) return g;
	return -1;
}

static Box_Near(playerid, Float:range)
{
	for (new g; g < sizeof gPrivateBoxes; g++)
		if (Marker_InRange(playerid,gBoxMk[g],range)) return g;
	return -1;
}

static bool:Box_Park(playerid,g)
{
	new v = GetPlayerVehicleID(playerid), Float:x, Float:y, Float:z;
	if (GetPlayerState(playerid) != PLAYER_STATE_DRIVER || v != gPlayerVeh[playerid] || !District_RoadVehicle(v))
		return SendClientMessage(playerid,COLOR_GREY,"Подъедь за рулём личного наземного транспорта.");
	GetVehicleVelocity(v,x,y,z);
	if (x*x+y*y+z*z > 0.0025 || IsTrailerAttachedToVehicle(v))
		return SendClientMessage(playerid,COLOR_GREY,"Сначала остановись и отцепи прицеп.");
	for (new i; i < MAX_PLAYERS; i++)
		if (i != playerid && IsPlayerConnected(i) && GetPlayerVehicleID(i) == v)
			return SendClientMessage(playerid,COLOR_GREY,"Сначала высади пассажиров.");
	Marker_GetPos(gBoxMk[g],x,y,z);
	if (floatabs(x-gPrivateBoxes[g][pgX])+floatabs(y-gPrivateBoxes[g][pgY])+floatabs(z-gPrivateBoxes[g][pgZ]) > 0.5)
		return SendClientMessage(playerid,COLOR_GREY,"Ворота перенесены. Выбери безопасное место и используй /park.");
	x = gPrivateBoxes[g][pgParkX];
	y = gPrivateBoxes[g][pgParkY];
	z = gPrivateBoxes[g][pgParkZ];
	for (new i=1; i < MAX_VEHICLES; i++)
	{
		if (i == v || !IsValidVehicle(i) || GetVehicleVirtualWorld(i)) continue;
		if (GetVehicleTrailer(i) == v || GetVehicleDistanceFromPoint(i,x,y,z) < 4.5)
			return SendClientMessage(playerid,COLOR_GREY,"Место занято или машина на буксире.");
	}
	SetVehiclePos(v,x,y,z);
	SetVehicleZAngle(v,gPrivateBoxes[g][pgAngle]);
	return Cmd_Park(playerid);
}

static bool:Box_Deal(playerid,g,bool:buy)
{
	new account = Player[playerid][pDbId], cost = gPrivateBoxes[g][pgCost], query[160];
	if (buy && Debts_BlockBuy(playerid)) return true;
	if (buy && (gBoxOwner[g] || Box_Mine(playerid) >= 0 || GetMoney(playerid) < cost))
		return SendClientMessage(playerid,COLOR_GREY,"Гараж занят, у тебя уже есть бокс или недостаточно денег.");
	if (!buy && gBoxOwner[g] != account) return true;
	new delta = buy ? -cost : cost/2;
	if (buy) format(query,sizeof query,"UPDATE private_garages SET owner=%d WHERE id=%d AND owner IS NULL",account,g+1);
	else format(query,sizeof query,"UPDATE private_garages SET owner=NULL WHERE id=%d AND owner=%d",g+1,account);
	if (!CityProperty_Exec("BEGIN IMMEDIATE") || !District_Finish(District_Change(query) && District_Balance(playerid,delta)))
		return SendClientMessage(playerid,COLOR_RED,"Сделка отменена. Деньги и владелец не изменились.");
	gBoxOwner[g] = buy ? account : 0;
	GiveMoney(playerid,delta,"Личный гараж");
	Box_Label(g);
	if (buy) return SendClientMessage(playerid,COLOR_GREEN,"Гараж №%d куплен за $%d. ALT у ворот или /garage за рулём.",g+1,cost);
	return SendClientMessage(playerid,COLOR_GREEN,"Гараж №%d продан за $%d.",g+1,delta);
}

stock bool:Cmd_Garage(playerid)
{
	PrivateGarage_Reset(playerid);
	if (!District_Ready(playerid)) return true;
	new g = GetPlayerVirtualWorld(playerid)-PG_WORLD;
	if (g >= 0 && g < sizeof gPrivateBoxes && GetPlayerInterior(playerid) == 1)
	{
		new Float:x, Float:y, Float:z;
		if (!Marker_GetPos(gBoxMk[g],x,y,z)) return true;
		SetPlayerInterior(playerid,0);
		SetPlayerVirtualWorld(playerid,0);
		SetPlayerPos(playerid,x,y,z);
		SetPlayerFacingAngle(playerid,gPrivateBoxes[g][pgAngle]);
		SetCameraBehindPlayer(playerid);
		return true;
	}
	if (!District_Street(playerid)) return SendClientMessage(playerid,COLOR_GREY,"Сначала выйди на улицу.");
	new mine = Box_Mine(playerid);
	if (GetPlayerState(playerid) == PLAYER_STATE_DRIVER && mine >= 0 && Marker_InRange(playerid,gBoxMk[mine],6.0))
		return Box_Park(playerid,mine);
	g = Box_Near(playerid,2.4);
	if (g == -1 || IsPlayerInAnyVehicle(playerid))
	{
		if (mine >= 0)
		{
			new own[1];
			own[0] = gBoxMk[mine];
			return District_Gps(playerid,own,1,"Мой гараж");
		}
		new freeBoxes[sizeof gPrivateBoxes], n;
		for (new i; i < sizeof gPrivateBoxes; i++)
			if (!gBoxOwner[i]) freeBoxes[n++] = gBoxMk[i];
		return District_Gps(playerid,freeBoxes,n,"Свободный гараж");
	}
	if (gBoxOwner[g] && mine != g) return SendClientMessage(playerid,COLOR_GREY,"Это чужой гараж.");
	gBoxChoice[playerid] = g;
	if (mine == g)
	{
		gBoxPrompt[playerid] = DIALOG_PG_MENU;
		ShowPlayerDialog(playerid,DIALOG_PG_MENU,DIALOG_STYLE_LIST,"Личный гараж","Войти в пустой бокс\nПродать за $%d\nКак припарковаться","Выбрать","Закрыть",gPrivateBoxes[g][pgCost]/2);
		return true;
	}
	if (mine >= 0) return SendClientMessage(playerid,COLOR_GREY,"У тебя уже есть гараж №%d. Лимит — один на аккаунт.",mine+1);
	gBoxPrompt[playerid] = DIALOG_PG_BUY;
	ShowPlayerDialog(playerid,DIALOG_PG_BUY,DIALOG_STYLE_MSGBOX,"Покупка гаража","Гараж №%d • %s\nПустой бокс с местом перед воротами.\nОдин на аккаунт, без налога. Лимит машин не меняется.\nПродажа штату за половину цены.\n\nКупить за $%d?","Купить","Отмена",g+1,gPrivateBoxes[g][pgArea],gPrivateBoxes[g][pgCost]);
	return true;
}

stock bool:PrivateGarage_TryAlt(playerid)
{
	new g = GetPlayerVirtualWorld(playerid)-PG_WORLD;
	if ((g >= 0 && g < sizeof gPrivateBoxes && GetPlayerInterior(playerid)==1) || Box_Near(playerid,2.4) >= 0)
		return Cmd_Garage(playerid);
	return false;
}

stock bool:PrivateGarage_OnDialog(playerid,dialogid,response,listitem)
{
	if (dialogid < DIALOG_PG_MENU || dialogid > DIALOG_PG_SELL) return false;
	new g = gBoxChoice[playerid], prompt = gBoxPrompt[playerid];
	PrivateGarage_Reset(playerid);
	if (!response || dialogid != prompt || g < 0 || !District_Street(playerid) || IsPlayerInAnyVehicle(playerid) || !Marker_InRange(playerid,gBoxMk[g],2.4)) return true;
	if (dialogid == DIALOG_PG_BUY) return Box_Deal(playerid,g,true);
	if (Box_Mine(playerid) != g) return true;
	if (dialogid == DIALOG_PG_SELL) return Box_Deal(playerid,g,false);
	switch (listitem)
	{
		case 0:
		{
			SetPlayerVirtualWorld(playerid,PG_WORLD+g);
			SetPlayerInterior(playerid,1);
			SetPlayerPos(playerid,PG_X,PG_Y-3.0,PG_Z+1.05);
			SetPlayerFacingAngle(playerid,0.0);
			SetCameraBehindPlayer(playerid);
			SendClientMessage(playerid,COLOR_WHITE,"Личный гараж №%d. Выйти — ALT или /garage.",g+1);
		}
		case 1:
		{
			gBoxChoice[playerid] = g;
			gBoxPrompt[playerid] = DIALOG_PG_SELL;
			ShowPlayerDialog(playerid,DIALOG_PG_SELL,DIALOG_STYLE_MSGBOX,"Продажа гаража","Продать гараж №%d штату за $%d?\nМашины остаются у тебя.","Продать","Отмена",g+1,gPrivateBoxes[g][pgCost]/2);
		}
		case 2: SendClientMessage(playerid,COLOR_WHITE,"Останови свою машину у ворот и введи /garage. Список машин — /cars.");
	}
	return true;
}
