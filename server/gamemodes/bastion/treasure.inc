// Один комплект напрокат и одна находка на аккаунт. Состояние переживает перезапуск.
// Номера пунктов и мест копки сохраняются в БД, новые пункты добавлять в конец.
forward bool:Cmd_Treasure(playerid);
forward bool:Treasure_Search(playerid,bool:dig);
#define DIG_PER_SITE 8
#define DIG_WAIT 300
static const gDigNames[][32] = {
	"Клады • Flint", "Клады • Angel Pine", "Клады • Bone County", "Клады • Tierra Robada", "Клады • Hampton Barns", "Клады • Santa Maria"
};
static const Float:gDigSites[][3] = {
	{-124.00,-1195.00,2.70}, {-2255.00,-2365.00,30.12}, {315.00,1390.00,8.53}, {-1432.00,2240.00,53.19}, {721.00,364.00,20.70}, {268.00,-1808.00,4.42}
};
static const Float:gDigGround[][3] = {
	{-163.00,-1217.00,6.09}, {-150.00,-1247.00,3.04}, {-103.00,-1239.00,2.31}, {-56.00,-1215.00,3.91}, {-179.00,-1187.00,6.39}, {-194.00,-1170.00,7.30}, {-64.00,-1228.00,3.57}, {-73.00,-1157.00,1.75},
	{-2203.00,-2365.00,30.65}, {-2239.00,-2317.00,30.30}, {-2243.00,-2293.00,30.13}, {-2303.00,-2401.00,29.14}, {-2213.00,-2320.00,30.62}, {-2286.00,-2373.00,33.60}, {-2288.00,-2420.00,28.00}, {-2298.00,-2381.00,33.42},
	{318.00,1421.00,8.29}, {359.00,1444.00,6.89}, {313.00,1344.00,9.67}, {302.00,1326.00,10.77}, {286.00,1375.00,10.59}, {272.00,1422.00,10.59}, {321.00,1449.00,8.58}, {328.00,1344.00,8.91},
	{-1460.00,2309.00,48.45}, {-1407.00,2183.00,49.54}, {-1424.00,2270.00,53.09}, {-1409.00,2266.00,54.86}, {-1432.00,2304.00,52.79}, {-1375.00,2213.00,52.59}, {-1443.00,2285.00,50.98}, {-1428.00,2198.00,50.98},
	{689.00,315.00,19.88}, {657.00,356.00,19.78}, {749.00,336.00,20.42}, {684.00,300.00,20.20}, {660.00,371.00,19.23}, {792.00,343.00,20.01}, {694.00,332.00,20.23}, {736.00,398.00,20.66},
	{310.00,-1798.00,4.50}, {297.00,-1769.00,4.54}, {311.00,-1863.00,2.98}, {248.00,-1832.00,3.72}, {314.00,-1849.00,3.37}, {328.00,-1796.00,4.76}, {273.00,-1874.00,2.40}, {257.00,-1875.00,1.99}
};
static const gDigItems[][32] = {
	"Медная пряжка", "Старинная монета", "Серебряное кольцо", "Карманные часы", "Золотой медальон"
};
static const gDigValue[] = {300,450,600,850,1200};
static gDigMk[sizeof gDigSites] = { -1, ... };
static gDigSite[MAX_PLAYERS] = { -1, ... };
static gDigExpected[MAX_PLAYERS];
static gDigScan[MAX_PLAYERS], gDigScanUntil[MAX_PLAYERS];

stock Treasure_Init()
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS treasure(account INTEGER PRIMARY KEY, spot INTEGER NOT NULL DEFAULT 0, item INTEGER NOT NULL DEFAULT 0, ready INTEGER NOT NULL DEFAULT 0)")) return;
	for (new i; i < sizeof gDigSites; i++)
	{
		new Float:x = gDigSites[i][0], Float:y = gDigSites[i][1], Float:z = gDigSites[i][2];
		gDigMk[i] = Marker_Create(MK_TREASURE,i+1,gDigNames[i],1239,x,y,z,0,0,GPS_FUN);
		Marker_SetLabel(gDigMk[i],"Поиск кладов\n{FFFFFF}Прокат и скупка • ALT или /treasure",COLOR_YELLOW,20.0);
	}
}

stock Treasure_Reset(playerid)
{
	gDigSite[playerid] = -1;
	gDigScanUntil[playerid] = 0;
}

static bool:Dig_Read(playerid,&spot,&item,&ready)
{
	new DBResult:r = DB_ExecuteQuery(gDB,"SELECT spot,item,ready FROM treasure WHERE account=%d",Player[playerid][pDbId]);
	if (r == DBResult:0) return false;
	spot = item = ready = 0;
	if (DB_GetRowCount(r))
	{
		spot = DB_GetFieldInt(r,0);
		item = DB_GetFieldInt(r,1);
		ready = DB_GetFieldInt(r,2);
	}
	DB_FreeResultSet(r);
	return spot >= 0 && spot <= sizeof gDigGround && item >= 0 && item <= sizeof gDigItems;
}

static Dig_Near(playerid)
{
	for (new i; i < sizeof gDigMk; i++)
		if (Marker_InRange(playerid,gDigMk[i],2.5)) return i;
	return -1;
}

stock bool:Treasure_TryAlt(playerid)
{
	if (Dig_Near(playerid) < 0) return false;
	return Cmd_Treasure(playerid);
}

stock bool:Cmd_Treasure(playerid)
{
	gDigSite[playerid] = -1;
	if (!District_Street(playerid)) return SendClientMessage(playerid,COLOR_GREY,"Выйди на улицу.");
	new spot,item,ready;
	if (!Dig_Read(playerid,spot,item,ready)) return SendClientMessage(playerid,COLOR_GREY,"Пункт временно недоступен.");
	new site = Dig_Near(playerid);
	if (site < 0 || IsPlayerInAnyVehicle(playerid))
	{
		if (spot > 0)
		{
			new i = (spot-1)/DIG_PER_SITE;
			Gps_SetPoint(playerid,gDigSites[i][0],gDigSites[i][1],gDigSites[i][2],gDigNames[i]);
			return SendClientMessage(playerid,COLOR_WHITE,"В радиусе 75 м от пункта проверяй сигнал через /scan. Сильный сигнал — /dig.");
		}
		return District_Gps(playerid,gDigMk,sizeof gDigMk,"Прокат и скупка находок");
	}
	gDigSite[playerid] = site;
	gDigExpected[playerid] = item;
	if (item)
	{
		ShowPlayerDialog(playerid,DIALOG_TREASURE,DIALOG_STYLE_MSGBOX,"Скупка находок","Находка — %s.\nПродать за $%d?","Продать","Оставить",gDigItems[item-1],gDigValue[item-1]);
		return true;
	}
	if (ready > gettime())
	{
		gDigSite[playerid] = -1;
		return SendClientMessage(playerid,COLOR_GREY,"Следующий поиск через %d сек.",ready-gettime());
	}
	ShowPlayerDialog(playerid,DIALOG_TREASURE,DIALOG_STYLE_MSGBOX,gDigNames[site],"Взять металлоискатель и лопату бесплатно?\n\nИщи рядом с этим пунктом. Проверяй направление и силу сигнала через /scan.\nКогда сигнал станет непрерывным, используй /dig.\nСдать находку можно в любом пункте.\n\nСмена района отменяет прошлый маршрут.","Начать","Отмена");
	return true;
}

stock bool:Treasure_OnDialog(playerid,dialogid,response)
{
	if (dialogid != DIALOG_TREASURE) return false;
	new site = gDigSite[playerid];
	gDigSite[playerid] = -1;
	if (!response || site < 0 || !District_Street(playerid) || IsPlayerInAnyVehicle(playerid) || Dig_Near(playerid) != site) return true;
	new spot,item,ready,account = Player[playerid][pDbId],query[224];
	if (!Dig_Read(playerid,spot,item,ready) || item != gDigExpected[playerid]) return true;
	if (item)
	{
		new value = gDigValue[item-1];
		format(query,sizeof query,"UPDATE treasure SET item=0 WHERE account=%d AND item=%d",account,item);
		if (!CityProperty_Exec("BEGIN IMMEDIATE") || !District_Finish(District_Change(query) && District_Balance(playerid,value)))
			return SendClientMessage(playerid,COLOR_RED,"Сделка не прошла. Находка осталась у тебя.");
		GiveMoney(playerid,value,"Продажа находки");
		return SendClientMessage(playerid,COLOR_GREEN,"%s — получено $%d. Снаряжение возвращено.",gDigItems[item-1],value);
	}
	if (ready > gettime()) return true;
	if (!spot || (spot-1)/DIG_PER_SITE != site)
	{
		spot = site*DIG_PER_SITE + random(DIG_PER_SITE)+1;
		format(query,sizeof query,"INSERT OR IGNORE INTO treasure(account) VALUES(%d)",account);
		if (!CityProperty_Exec(query)) return true;
		format(query,sizeof query,"UPDATE treasure SET spot=%d WHERE account=%d AND item=0 AND ready<=%d",spot,account,gettime());
		if (!District_Change(query)) return true;
	}
	gDigScanUntil[playerid] = 0;
	SendClientMessage(playerid,COLOR_GREEN,"У тебя металлоискатель и лопата. Зона поиска — %s.",gDigNames[site]);
	return Treasure_Search(playerid,false);
}

stock bool:Treasure_Search(playerid,bool:dig)
{
	if (!District_Street(playerid) || IsPlayerInAnyVehicle(playerid)) return SendClientMessage(playerid,COLOR_GREY,"Искать клад можно только пешком на улице.");
	new spot,item,ready;
	if (!Dig_Read(playerid,spot,item,ready) || !spot || item)
		return SendClientMessage(playerid,COLOR_GREY,"Сдай находку или возьми снаряжение в пункте /treasure.");
	new k = spot-1, Float:x, Float:y, Float:z;
	GetPlayerPos(playerid,x,y,z);
	new Float:d = GetPlayerDistanceFromPoint(playerid,gDigGround[k][0],gDigGround[k][1],gDigGround[k][2]);
	if (d > 120.0) return SendClientMessage(playerid,COLOR_GREY,"Сигнала нет. Вернись в район поиска через /treasure.");
	if (d > 2.5)
	{
		new dir[24], Float:dx = gDigGround[k][0]-x, Float:dy = gDigGround[k][1]-y;
		if (dy > 0.4*d) strcat(dir,"север");
		else if (dy < -0.4*d) strcat(dir,"юг");
		if (floatabs(dx) > 0.4*d)
		{
			if (dir[0]) strcat(dir,dy > 0.0 ? "о-" : "-");
			if (dx > 0.0) strcat(dir,"восток");
			else strcat(dir,"запад");
		}
		return SendClientMessage(playerid,COLOR_YELLOW,"Сигнал — %s, примерно %d м. Повтори /scan ближе к цели.",dir,floatround(d));
	}
	if (!dig)
	{
		gDigScan[playerid] = spot;
		gDigScanUntil[playerid] = gettime()+30;
		PlayerPlaySound(playerid,1058,x,y,z);
		return SendClientMessage(playerid,COLOR_GREEN,"Непрерывный сигнал! Копай здесь — /dig.");
	}
	if (gDigScan[playerid] != spot || gDigScanUntil[playerid] <= gettime())
		return SendClientMessage(playerid,COLOR_GREY,"Сначала проверь почву здесь через /scan.");
	new roll = random(100), query[208];
	item = roll < 40 ? 1 : (roll < 65 ? 2 : (roll < 85 ? 3 : (roll < 97 ? 4 : 5)));
	format(query,sizeof query,"UPDATE treasure SET spot=0,item=%d,ready=%d WHERE account=%d AND spot=%d AND item=0 AND ready<=%d",item,gettime()+DIG_WAIT,Player[playerid][pDbId],spot,gettime());
	if (!District_Change(query)) return true;
	gDigScanUntil[playerid] = 0;
	return SendClientMessage(playerid,COLOR_GREEN,"Выкопано — %s ($%d). Отнеси находку скупщику через /treasure.",gDigItems[item-1],gDigValue[item-1]);
}
