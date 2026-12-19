// Bone County. Один зал в одном мире, два ряда камер и северная галерея.
// Внешний КПП остаётся в мире 0. Ни один штатный объект карты не удаляется.
#define PR_WORLD (620000)
#define PR_INT   (1)
#define PR_X     (2200.0)
#define PR_Y     (-2250.0)
#define PR_Z     (1500.0)
#define PM_BAYS  (24)
#define PM_GATE_X (160.0)
#define PM_GATE_Y (2330.3)
#define PM_GATE_Z (19.05)
#define PM_HALF_X (33.6)
#define PM_HALF_Y (28.8)
#define PM_NORTH (57.70)
#define PM_CELL_FRONT (24.0)
#define PM_VISIT_WALL (-24.0)
#define PM_GUEST_WEST (19.2)
#define PM_STAFF_EAST (-16.0)
#define PM_STAFF_NORTH (-19.2)
#define PM_ISO_EAST (-28.8)
#define PM_ISO_NORTH (-24.0)

enum
{
	PM_GATE, PM_RELEASE,
	PM_ENTRY, PM_GUARD, PM_CAMERA, PM_ISOLATION,
	PM_VISIT, PM_GUEST, PM_SEARCH,
	PM_WORK, PM_DELIVERY, PM_YARD,
	PM_LAUNDRY, PM_KITCHEN, PM_CLEAN, PM_CRATE, PM_QUARRY, PM_CARGO, PM_SACK,
	PM_SHOP, PM_CANTEEN, PM_SHOWER, PM_MED, PM_GYM, PM_TUNNEL, PM_FREIGHT, PM_COURT, PM_MARKET,
	PM_COUNT
}

// Первые две точки в мировых координатах, остальные относительно центра двора.
static const Float:gPrMapXY[PM_COUNT][2] =
{
	{149.0,2326.0}, {151.0,2325.0},
	{-4.0,-24.6}, {-19.6,-21.6}, {-24.2,-25.6}, {-31.2,-26.4},
	{25.6,-22.7}, {25.6,-25.3}, {30.6,-26.8},
	{6.0,2.0}, {6.0,-9.0}, {0.0,0.0},
	{29.6,12.0}, {-29.6,12.0}, {-9.0,-8.0}, {29.6,4.0}, {15.0,12.0}, {29.6,-4.0}, {29.6,-12.0},
	{-21.6,3.0}, {-29.6,4.0}, {-29.6,-4.0}, {-29.6,-12.0}, {-24.5,37.0}, {4.0,15.0}, {16.0,-11.0}, {0.0,40.0}, {27.5,36.0}
};

stock PrMap_Point(spot, &Float:x, &Float:y, &Float:z)
{
	if (spot < 0 || spot >= PM_COUNT) return 0;
	x = gPrMapXY[spot][0];
	y = gPrMapXY[spot][1];
	z = 18.5;
	if (spot != PM_GATE && spot != PM_RELEASE)
	{
		x += PR_X;
		y += PR_Y;
		z = PR_Z + 1.05;
	}
	return 1;
}

// По шесть камер с каждой стороны центрального прохода шириной 7 м.
static Float:PrMap_Front(index)
{
	return index < 12 ? PM_CELL_FRONT : 52.90;
}

static Float:PrMap_Bay(index)
{
	new col = index % 12;
	return -22.75 + float(col) * 3.5 + (col >= 6 ? 7.0 : 0.0);
}

stock PrMap_Cell(index, &Float:x, &Float:y, &Float:z)
{
	if (index < 0 || index >= PM_BAYS) return 0;
	x = PR_X + PrMap_Bay(index) + 0.55;
	y = PR_Y + PrMap_Front(index) + 2.2;
	z = PR_Z + 1.05;
	return 1;
}

stock bool:PrMap_Inside(playerid)
{
	new world = GetPlayerVirtualWorld(playerid);
	if (world != PR_WORLD || GetPlayerInterior(playerid) != PR_INT) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return floatabs(x - PR_X) <= PM_HALF_X && y >= PR_Y - PM_HALF_Y && y <= PR_Y + PM_NORTH && z >= PR_Z && z <= PR_Z + 4.0;
}

stock bool:PrMap_InCell(playerid, index)
{
	if (index < 0 || index >= PM_BAYS || !PrMap_Inside(playerid)) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return y >= PR_Y + PrMap_Front(index) && y < PR_Y + PrMap_Front(index) + 4.9 && floatabs(x - PR_X - PrMap_Bay(index)) < 1.75;
}

stock bool:PrMap_Near(playerid, spot, Float:range = 2.0)
{
	new Float:x, Float:y, Float:z;
	if (!PrMap_Point(spot, x, y, z)) return false;
	if (spot == PM_GATE || spot == PM_RELEASE)
	{
		if (GetPlayerInterior(playerid) != 0 || GetPlayerVirtualWorld(playerid) != 0) return false;
	}
	else if (!PrMap_Inside(playerid)) return false;
	return IsPlayerInRangeOfPoint(playerid, range, x, y, z);
}

// В приёмной и со стороны ворот один и тот же доступ к блоку и свиданиям.
// Зона перед проездом охватывает и прежнюю точку КПП (160, 2326).
stock bool:PrMap_AtEntrance(p)
{
	if (PrMap_Near(p, PM_GATE, 3.0)) return true;
	return !GetPlayerInterior(p) && !GetPlayerVirtualWorld(p)
		&& IsPlayerInRangeOfPoint(p, 3.5, PM_GATE_X, PM_GATE_Y - 2.0, 17.5);
}

static gPrMapObj[960], gPrMapUsed;
static gPrMapDoor[PM_BAYS];
static bool:gPrMapFailed;
static gPrGate = INVALID_OBJECT_ID, gPrGateHold;
static bool:gPrGateOpen;

static PrMap_MoveGate(bool:open)
{
	if (gPrGateOpen == open) return;
	if (IsObjectMoving(gPrGate)) StopObject(gPrGate);
	// У 19912 начало координат на правом краю створки длиной 11.54 м.
	MoveObject(gPrGate, PM_GATE_X + (open ? 17.6 : 5.75), PM_GATE_Y, PM_GATE_Z, 6.5);
	gPrGateOpen = open;
}

// Вызывается в общем секундном обходе. Охрана подъезжает с любой стороны.
// Прохожий может задержать закрытие, но не открывает закрытые ворота.
stock PrMap_GateSensor(p, bool:access)
{
	if (!IsPlayerInRangeOfPoint(p, 16.0, PM_GATE_X, PM_GATE_Y, 17.5)
		|| GetPlayerVirtualWorld(p) || GetPlayerInterior(p)
		|| (!access && !gPrGateOpen && !IsObjectMoving(gPrGate))) return;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(p, x, y, z);
	if (floatabs(z - 17.5) > 4.5 || floatabs(x - PM_GATE_X) > 7.0) return;
	if (!access && floatabs(y - PM_GATE_Y) > 4.0) return;
	gPrGateHold = 3;
	PrMap_MoveGate(true);
}

stock PrMap_GateTick()
{
	if (!gPrGateOpen) return;
	if (gPrGateHold > 0) gPrGateHold--;
	if (gPrGateHold > 0) return;
	// Водитель мог выйти или отключиться в проёме.
	for (new v = 1; v < MAX_VEHICLES; v++)
	{
		if (!IsValidVehicle(v) || GetVehicleVirtualWorld(v) || GetVehicleDistanceFromPoint(v, PM_GATE_X, PM_GATE_Y, 17.0) > 9.0) continue;
		new Float:x, Float:y, Float:z;
		GetVehiclePos(v, x, y, z);
		if (floatabs(x - PM_GATE_X) < 7.5 && floatabs(y - PM_GATE_Y) < 4.5 && floatabs(z - 17.0) < 4.0)
		{
			gPrGateHold = 3;
			return;
		}
	}
	PrMap_MoveGate(false);
}

// Учитываем и наружные, и внутренние объекты. Если пул закончился,
// PrMap_Build уберёт именно их, не затронув объекты других систем.
static PrMap_Add(model, Float:x, Float:y, Float:z, Float:rz = 0.0, Float:ry = 0.0, Float:draw = 235.0, Float:rx = 0.0)
{
	if (gPrMapFailed || gPrMapUsed == sizeof gPrMapObj)
	{
		gPrMapFailed = true;
		return INVALID_OBJECT_ID;
	}
	new obj = CreateObject(model, x, y, z, rx, ry, rz, draw);
	if (obj == INVALID_OBJECT_ID || !obj)
	{
		gPrMapFailed = true;
		return INVALID_OBJECT_ID;
	}
	gPrMapObj[gPrMapUsed++] = obj;
	return obj;
}

// SA-MP делит 1000 идентификаторов между картой и объектами игрока.
// Несущие конструкции и двери общие. Убранство подгружается по расстоянию.
#define PM_DETAIL_BASE 10000
enum E_PM_DETAIL
{
	pdModel, Float:pdX, Float:pdY, Float:pdZ, Float:pdRX, Float:pdRY, Float:pdRZ,
	pdSurface, pdColor, pdCaption[48]
}
static gDetail[640][E_PM_DETAIL], gDetailCount, gRoadStart;
static gVisible[MAX_PLAYERS][sizeof gDetail], bool:gInHall[MAX_PLAYERS];
static bool:gMonitor[MAX_PLAYERS];
static Float:gMonitorX[MAX_PLAYERS], Float:gMonitorY[MAX_PLAYERS];
static Float:gLastHallX[MAX_PLAYERS], Float:gLastHallY[MAX_PLAYERS];

static PrMap_Item(model, Float:x, Float:y, Float:z, Float:rz = 0.0, Float:ry = 0.0)
{
	if ((model==19353 && z<4.0) || model==19302 || model==19303 || model==19464 || (model==19377 && z<3.0))
		return PrMap_Add(model, PR_X+x, PR_Y+y, PR_Z+z, rz, ry, 85.0);
	if (gDetailCount >= sizeof gDetail)
	{
		gPrMapFailed = true;
		return INVALID_OBJECT_ID;
	}
	new i=gDetailCount++;
	gDetail[i][pdModel]=model;
	gDetail[i][pdX]=PR_X+x;
	gDetail[i][pdY]=PR_Y+y;
	gDetail[i][pdZ]=PR_Z+z;
	gDetail[i][pdRX]=0.0;
	gDetail[i][pdRY]=ry;
	gDetail[i][pdRZ]=rz;
	gDetail[i][pdSurface]=-1;
	gDetail[i][pdCaption][0]=0;
	return PM_DETAIL_BASE+i;
}

stock PrMap_Monitor(p,bool:active,Float:x=0.0,Float:y=0.0)
{
	gMonitor[p]=active;
	gMonitorX[p]=x;
	gMonitorY[p]=y;
	PrMap_Stream(p);
}

stock PrMap_ClearDetails(p)
{
	gMonitor[p]=false;
	if (!gInHall[p]) return;
	for (new i; i<gDetailCount; i++)
	{
		if (!gVisible[p][i]) continue;
		DestroyPlayerObject(p,gVisible[p][i]-1);
		gVisible[p][i]=0;
	}
	gInHall[p]=false;
}

stock PrMap_Stream(p)
{
	new bool:inside=PrMap_Inside(p);
	if (!inside && (GetPlayerInterior(p) || GetPlayerVirtualWorld(p) || !IsPlayerInRangeOfPoint(p,145.0,145.0,2340.0,18.0)))
	{
		PrMap_ClearDetails(p);
		return;
	}
	if (!inside) gMonitor[p]=false;
	new Float:nearSq=inside ? 361.0 : 8100.0, Float:farSq=inside ? 441.0 : 10000.0;
	new Float:x,Float:y,Float:z;
	if (gMonitor[p]) { x=gMonitorX[p]; y=gMonitorY[p]; }
	else GetPlayerPos(p,x,y,z);
	if (gInHall[p] && floatabs(x-gLastHallX[p])<2.0 && floatabs(y-gLastHallY[p])<2.0) return;
	gInHall[p]=true;
	gLastHallX[p]=x;
	gLastHallY[p]=y;
	new Float:dist[sizeof gDetail];
	for (new i; i<gDetailCount; i++)
	{
		new Float:dx=x-gDetail[i][pdX], Float:dy=y-gDetail[i][pdY];
		dist[i]=(inside == (i<gRoadStart)) ? dx*dx+dy*dy : 999999.0;
		if (gVisible[p][i] && dist[i]>farSq)
		{
			DestroyPlayerObject(p,gVisible[p][i]-1);
			gVisible[p][i]=0;
		}
	}
	for (new i; i<gDetailCount; i++)
	{
		if (gVisible[p][i] || dist[i]>nearSq) continue;
		new o=CreatePlayerObject(p,gDetail[i][pdModel],gDetail[i][pdX],gDetail[i][pdY],gDetail[i][pdZ],
			gDetail[i][pdRX],gDetail[i][pdRY],gDetail[i][pdRZ],inside ? 32.0 : 115.0);
		if (o==INVALID_OBJECT_ID) continue;
		gVisible[p][i]=o+1;
		if (gDetail[i][pdCaption][0])
		{
			new bool:small=gDetail[i][pdModel]==19476;
			SetPlayerObjectMaterialText(p,o,gDetail[i][pdCaption],0,small ? OBJECT_MATERIAL_SIZE_256x64 : OBJECT_MATERIAL_SIZE_256x128,
				"Arial",small ? 46 : 35,true,0xFFF9F6EB,gDetail[i][pdColor],OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
		}
		else if (gDetail[i][pdSurface]>=0) PrMap_Finish(o,gDetail[i][pdSurface],gDetail[i][pdColor],p);
	}
}

static PrMap_Surface(p,obj,model,const lib[],const texture[],color)
{
	if (p==INVALID_PLAYER_ID) SetObjectMaterial(obj,0,model,lib,texture,color);
	else SetPlayerObjectMaterial(p,obj,0,model,lib,texture,color);
}

enum { PM_CONCRETE, PM_PLASTER, PM_TILE, PM_BRICK, PM_PAINT, PM_SLAB, PM_PAVER, PM_TARMAC, PM_GLAZING, PM_STEEL, PM_STRIPE }

static PrMap_Finish(obj, surface, color, p=INVALID_PLAYER_ID)
{
	if (obj == INVALID_OBJECT_ID) return;
	if (obj>=PM_DETAIL_BASE)
	{
		gDetail[obj-PM_DETAIL_BASE][pdSurface]=surface;
		gDetail[obj-PM_DETAIL_BASE][pdColor]=color;
		return;
	}
	switch (surface)
	{
		case PM_CONCRETE: PrMap_Surface(p,obj,10101, "2notherbuildsfe", "Bow_Abpave_Gen", color);
		case PM_PLASTER:  PrMap_Surface(p,obj,4552, "ammu_lan2", "sl_lavicdtwall1", color);
		case PM_TILE:     PrMap_Surface(p,obj,16213, "des_s", "Bow_sub_walltiles", color);
		case PM_SLAB:     PrMap_Surface(p,obj,10765, "airportgnd_sfse", "ws_airpt_concrete", color);
		case PM_PAVER:    PrMap_Surface(p,obj,10765, "airportgnd_sfse", "sf_pave2", color);
		case PM_TARMAC:   PrMap_Surface(p,obj,10765, "airportgnd_sfse", "ws_carpark2", color);
		case PM_GLAZING:  PrMap_Surface(p,obj,6973, "vgnhelipad1", "skylight_meshed", color);
		case PM_STEEL:    PrMap_Surface(p,obj,16271, "des_factory", "corr_2_plaintiledblue", color);
		case PM_STRIPE:   PrMap_Surface(p,obj,7981, "vgssairport02", "chevronYB_64", color);
		case PM_BRICK:    PrMap_Surface(p,obj,9514, "711_sfw", "brick", color);
		case PM_PAINT:    PrMap_Surface(p,obj,10765, "airportgnd_sfse", "white", color);
	}
}

static PrMap_Shell()
{
	// Дальнее перекрытие над детальными потолочными панелями.
	for (new k; k<5; k++)
		for (new j=-1; j<=1; j+=2)
			PrMap_Finish(PrMap_Add(8661,PR_X+19.95*float(j),PR_Y-19.0+19.94*float(k),PR_Z+6.84+0.01*float(k),0.0,180.0,100.0),PM_STEEL,0xFF738991);
	// Фактические размеры wall025: 10.50146 х 9.63461, толщина 0.17878.
	// Зазоров нет. Соседние края перекрыты на 1-2 мм и разнесены по Z на 2 мм.
	for (new row = 0; row < 9; row++)
	{
		new Float:y = (float(row) - 2.5) * 9.633;
		for (new col = -3; col <= 3; col++)
		{
			new Float:x = float(col) * 10.5;
			new Float:offset = ((row + col) & 1) ? 0.002 : 0.0;
			new floorObj = PrMap_Item(19377, x, y, -0.0894 - offset, 0.0, 90.0);
			new bool:hall = ((row >= 1 && row <= 4) || row == 6 || row == 7) && col >= -1 && col <= 1;
			if (row == 6 || row == 7)
				PrMap_Finish(floorObj, PM_SLAB, col == 0 ? 0xFFB1CACA : 0xFF8EA3AD);
			else if (row == 0 || row == 5)
				PrMap_Finish(floorObj, PM_PAVER, 0xFFA8B5C0);
			else if (col == -3)
				PrMap_Finish(floorObj, PM_TILE, 0xFFC9DFDF);
			else if (col == 3)
				PrMap_Finish(floorObj, PM_TARMAC, 0xFFEBEBE5);
			else if (hall)
				PrMap_Finish(floorObj, PM_SLAB, 0xFFE0DFD6);
			else
				PrMap_Finish(floorObj, PM_PAVER, 0xFF8599A2);

			// Над двором высокий фонарь с сетчатым остеклением, над камерами
			// и закрытыми секциями остаётся сплошное перекрытие на отметке 4 м.
			new roof = PrMap_Item(19377, x, y, (hall ? 6.4894 : 4.0894) + offset, 0.0, 90.0);
			if (hall && !col) PrMap_Finish(roof, PM_GLAZING, 0xFFFFFFFF);
			else if (hall) PrMap_Finish(roof, PM_STEEL, 0xFFCDD4D9);
			else PrMap_Finish(roof, PM_PLASTER, 0xFFE2E5E3);
		}
		PrMap_Finish(PrMap_Item(19377, -33.686, y, -1.25), PM_PLASTER, 0xFF9FB8BC);
		PrMap_Finish(PrMap_Item(19377, 33.686, y, -1.25), PM_BRICK, 0xFFE9CEB1);
	}
	for (new col = -3; col <= 3; col++)
	{
		new Float:x = float(col) * 9.6;
		PrMap_Finish(PrMap_Item(19377, x, -28.886, -1.25, 90.0), PM_PLASTER, 0xFF95AAB2);
		PrMap_Finish(PrMap_Item(19377, x, 57.785, -1.25, 90.0), PM_BRICK, 0xFFCEBAA8);
	}
}

// Фрамуги высокого двора находятся над проходами, нижняя кромка на 3.78 м.
static PrMap_Atrium()
{
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		for (new i = 0; i < 4; i++)
		{
			new Float:y = (float(i) - 1.5) * 9.633;
			PrMap_Finish(PrMap_Item(19377, s * 15.75, y, 9.03), PM_STEEL, 0xFF596670);
			PrMap_Item(1893, s * 19.2 - 0.52, y, 3.94);
			PrMap_Item(1893, s * 29.6 - 0.52, 4.0 + 8.0 * float(i - 2), 3.94);
		}
		for (new end = -1; end <= 1; end += 2)
			PrMap_Finish(PrMap_Item(19353, 16.054 * float(end), s * 19.266, 5.53, 90.0), PM_STEEL, 0xFF596670);
		for (new i = -1; i <= 1; i++)
		{
			PrMap_Finish(PrMap_Item(19377, 9.633 * float(i), s * 19.266, 9.03, 90.0), PM_STEEL, 0xFF596670);
			PrMap_Item(1893, 10.5 * float(i) - 0.52, s * 9.63, 6.33);
		}
	}
}

// Тонкие указатели и разметка без коллизии. Плоскость обращена вдоль +X.
static PrMap_Sign(Float:x, Float:y, Float:z, Float:rz, const caption[], color, bool:small = false)
{
	new sign = PrMap_Item(small ? 19476 : 19477, x, y, z, rz);
	if (sign == INVALID_OBJECT_ID) return;
	new i=sign-PM_DETAIL_BASE;
	format(gDetail[i][pdCaption],48,"%s",caption);
	gDetail[i][pdColor]=color;
}

static PrMap_Wayfinding()
{
	// Цветные линии разделяют чистое и рабочее крыло. На полу нет барьеров:
	// 19476 — плоскость без коллизии, приподнятая над покрытием на 18 мм.
	for (new i = 0; i < 12; i++)
	{
		new Float:y = -17.6 + 3.2 * float(i);
		PrMap_Finish(PrMap_Item(19476, -15.75, y, 0.018, 0.0, -90.0), PM_PAINT, 0xFF45BEB7);
		PrMap_Finish(PrMap_Item(19476,  15.75, y, 0.018, 0.0, -90.0), PM_PAINT, 0xFFF9B34B);
	}
	PrMap_Sign(-23.87,  8.0, 2.30,   0.0, "КУХНЯ\nСТОЛОВАЯ", 0xFF155E62);
	PrMap_Sign(-23.87, -8.0, 2.30,   0.0, "ДУШЕВАЯ\nМЕДПУНКТ", 0xFF155E62);
	PrMap_Sign( 23.87,  8.0, 2.30, 180.0, "ПРАЧЕЧНАЯ\nУПАКОВКА", 0xFF93491F);
	PrMap_Sign( 23.87, -8.0, 2.30, 180.0, "РАЗГРУЗКА\nСКЛАД", 0xFF93491F);
	PrMap_Sign(  0.0,  19.13, 5.05, 270.0, "КАМЕРЫ\n01 - 24", 0xFF233F50);
	PrMap_Sign( -4.0, -19.13, 5.05,  90.0, "КПП\nОХРАНА", 0xFF233F50);
	PrMap_Sign( 25.6, -23.87, 3.22,  90.0, "ЗАЛ\nСВИДАНИЙ", 0xFF233F50);
	PrMap_Sign(-21.0, -19.02, 2.38,  90.0, "ПОСТ\nОХРАНЫ", 0xFF233F50);
}

static PrMap_Cells()
{
	for (new row; row < 2; row++)
	{
		new Float:y = PrMap_Front(row * 12);
		for (new side = -1; side <= 1; side += 2)
		{
			for (new col; col <= 6; col++)
				PrMap_Finish(PrMap_Item(19464, float(side) * (3.5 + 3.5 * float(col)), y + 2.96, 1.45), PM_PLASTER, 0xFF9EADB0);
			if (!row)
			{
				for (new col; col < 2; col++)
					PrMap_Finish(PrMap_Item(19377, float(side) * (8.31 + 9.63 * float(col)), 28.89, -1.25, 90.0), PM_BRICK, 0xFFB0A498);
				PrMap_Finish(PrMap_Item(19353, float(side) * 23.5, 28.89, 1.75, 90.0), PM_PAINT, 0xFF334E60);
			}
		}
	}
	for (new i = 0; i < PM_BAYS; i++)
	{
		new Float:x = PrMap_Bay(i);
		// Решётки по 1.76 м, фрамуга во всю ширину. Открытая створка уходит за потолок.
		PrMap_Item(19303, x - 0.875, PrMap_Front(i), 1.24);
		gPrMapDoor[i] = PrMap_Item(19302, x + 0.875, PrMap_Front(i), 5.5);
		PrMap_Item(19304, x, PrMap_Front(i), 3.105);
		new number[12];
		format(number, sizeof number, "%02d", i + 1);
		PrMap_Sign(x + 0.875, PrMap_Front(i) - 0.06, 3.06, 270.0, number, 0xFF233F50, true);
		PrMap_Finish(PrMap_Item(19476, x + 0.875, PrMap_Front(i) - 0.37, 0.019, 270.0, -90.0), PM_STRIPE, 0xFFFFCB74);
		// Два яруса вдоль левой стены. Место перед выходом свободно для обоих игроков.
		PrMap_Item(1771, x - 0.935, PrMap_Front(i) + 2.35, 0.635);
		PrMap_Item(1771, x - 0.935, PrMap_Front(i) + 2.35, 1.925);
		PrMap_Item(2602, x + 1.22, PrMap_Front(i) + 4.04, 0.52, 270.0);
	}
}

stock PrMap_Lock(bool:locked)
{
	if (!gPrMapUsed || gPrMapFailed) return 0;
	for (new i = 0; i < PM_BAYS; i++)
		SetObjectPos(gPrMapDoor[i], PR_X + PrMap_Bay(i) + 0.875, PR_Y + PrMap_Front(i), PR_Z + (locked ? 1.24 : 5.5));
	return 1;
}

static PrMap_Partitions()
{
	// По четыре секции глубиной 8 м на каждом фланге. Между простенками
	// со стороны двора оставляем отдельные проходы.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		PrMap_Finish(PrMap_Item(19377, s * 28.8, 16.0, -1.25, 90.0), PM_BRICK, 0xFFCFC5B0);
		PrMap_Finish(PrMap_Item(19377, s * 28.8, -16.0, -1.25, 90.0), PM_PLASTER, 0xFFA8BBC2);
		for (new i = -1; i <= 1; i++)
		{
			new Float:y = float(i) * 8.0;
			PrMap_Finish(PrMap_Item(19377, s * 28.8, y, -1.25, 90.0), PM_PLASTER, 0xFFBECBC8);
			PrMap_Finish(PrMap_Item(19464, s * 24.0, y, 1.45), PM_PLASTER, 0xFF476879);
		}
	}
	// Вход в дежурную часть со двора, карцер без сквозного прохода.
	PrMap_Finish(PrMap_Item(19377, -28.8, -19.2, -1.25, 90.0), PM_PLASTER, 0xFF6D8892);
	PrMap_Finish(PrMap_Item(19464, -21.05, -19.2, 1.45, 90.0), PM_PLASTER, 0xFF6D8892);
	PrMap_Finish(PrMap_Item(19377, -16.0, -24.0, -1.25), PM_PLASTER, 0xFF6D8892);
	PrMap_Finish(PrMap_Item(19464, -31.76, -24.0, 1.45, 90.0), PM_CONCRETE, 0xFF869094);
	PrMap_Finish(PrMap_Item(19464, -28.8, -26.96, 1.45), PM_CONCRETE, 0xFF869094);
	PrMap_Item(2603, -32.8, -26.4, 0.45);
	PrMap_Item(2602, -29.6, -28.24, 0.52, 180.0);

	// Гостевая комната изолирована от блока. Решётки вместо бьющегося стекла.
	PrMap_Finish(PrMap_Item(19464, 19.2, -26.96, 1.45), PM_PLASTER, 0xFF9BB2B5);
	PrMap_Finish(PrMap_Item(19464, 20.0, -24.0, 1.45, 90.0), PM_PLASTER, 0xFF9BB2B5);
	PrMap_Finish(PrMap_Item(19464, 31.2, -24.0, 1.45, 90.0), PM_PLASTER, 0xFF9BB2B5);
	for (new i = -1; i <= 1; i++)
		PrMap_Item(19303, 25.6 + float(i) * 1.76, -24.0, 1.24);
	PrMap_Finish(PrMap_Item(19377, 25.6, -24.0, 7.72, 90.0), PM_PAINT, 0xFF354D5B);
}

static PrMap_Reception()
{
	// Приёмная, шкафчики для вещей и доска распорядка.
	PrMap_Item(1569, -4.75, -28.72, 0.0);
	PrMap_Item(14782, 2.5, -28.34, 1.02, 180.0);
	PrMap_Item(2612, -1.8, -28.71, 1.65, 180.0);
	PrMap_Item(2604, 2.0, -23.9, 0.8);
	PrMap_Item(1714, 2.4, -25.07, 0.0, 180.0);
	PrMap_Item(1280, -5.86, -24.9, 0.4, 180.0);

	// Видеопост, архив и комната караула.
	PrMap_Item(2604, -24.2, -27.55, 0.8, 180.0);
	PrMap_Item(19786, -24.2, -28.71, 2.4, 180.0);
	PrMap_Item(14782, -29.3, -23.43, 1.02, 180.0);
	PrMap_Item(2611, -20.0, -19.4, 1.75);
	PrMap_Item(2605, -22.24, -20.68, 0.39);
	PrMap_Item(2356, -22.24, -19.77, 0.0);

	// Кабинет начальника. Проход шириной 2.5 м со стороны поста.
	PrMap_Finish(PrMap_Item(19464, -21.85, -26.92, 1.45), PM_PLASTER, 0xFF80999E);
	PrMap_Finish(PrMap_Item(19353, -20.21, -24.04, 1.75, 90.0), PM_PAINT, 0xFF354D5B);
	PrMap_Item(2008, -20.25, -26.24, 0.0);
	PrMap_Item(1714, -19.9, -27.35, 0.0, 180.0);
	for (new i = 0; i < 3; i++)
		PrMap_Item(2610, -18.1 + float(i) * 0.53, -28.34, 0.83, 180.0);
	PrMap_Item(1808, -28.34, -28.45, 0.0, 180.0);

	// Скамейки у входа посетителей, стол регистрации и дверь наружу.
	PrMap_Item(1280, 21.8, -28.25, 0.4, 270.0);
	PrMap_Item(1280, 25.6, -28.25, 0.4, 270.0);
	PrMap_Item(2008, 32.8, -25.7, 0.0, 270.0);
	PrMap_Item(1569, 29.85, -28.72, 0.0);
	PrMap_Item(1280, 31.6, -23.41, 0.4, 270.0);
}

static PrMap_West()
{
	// Линия приготовления пищи и зал столовой.
	PrMap_Item(2452, -32.8, 15.36, 0.0);
	PrMap_Item(2132, -31.06, 15.32, 0.0);
	PrMap_Item(2417, -28.97, 15.32, 0.0);
	PrMap_Item(2417, -27.97, 15.32, 0.0);
	PrMap_Item(2418, -26.97, 15.16, 0.0);
	PrMap_Item(1825, -32.08, 4.04, 0.0);
	PrMap_Item(1825, -27.14, 4.04, 0.0);
	PrMap_Item(1808, -33.15, 2.28, 0.0, 90.0);

	// Лавка жетонов со стороны двора.
	PrMap_Item(1973, -23.35, 1.42, 0.65, 90.0);
	PrMap_Item(2452, -23.34, -0.78, 0.0, 90.0);

	// Душевые кабины и лазарет.
	for (new i = 0; i < 3; i++)
		PrMap_Item(2517, -32.0, -5.7 + float(i) * 1.37, 0.0, 90.0);
	PrMap_Item(1280, -29.49, -2.36, 0.4, 90.0);
	PrMap_Item(1997, -32.47, -12.0, 0.0);
	PrMap_Item(1997, -31.28, -12.0, 0.0);
	PrMap_Item(1369, -28.28, -9.78, 0.6);
	PrMap_Item(2008, -27.5, -13.9, 0.0, 180.0);
	PrMap_Item(1808, -33.12, -9.68, 0.0);
}

static PrMap_East()
{
	// Прачечная, тележка для белья и упаковочный участок.
	for (new i = 0; i < 5; i++)
		PrMap_Item(1208, 28.2 + float(i) * 0.78, 15.48, 0.0);
	PrMap_Item(2146, 32.48, 13.5, 0.49);
	PrMap_Item(19922, 31.55, 7.08, 0.0);
	PrMap_Item(19921, 30.78, 6.82, 0.89);
	PrMap_Item(19815, 31.56, 7.85, 1.84);
	PrMap_Item(2912, 31.75, 7.04, 0.79);
	PrMap_Item(2912, 32.55, 7.04, 0.79);

	// Стеллажи разгрузки и склад мешков.
	PrMap_Item(925, 32.54, -3.6, 1.06, 90.0);
	PrMap_Item(944, 27.33, -4.96, 0.88);
	PrMap_Item(1685, 32.43, -13.37, 0.75);
	for (new i = 0; i < 3; i++)
	{
		new Float:x = 28.91 + float(i) * 1.18;
		PrMap_Item(2060, x, -9.81, 0.16);
		PrMap_Item(2060, x, -9.81, 0.47);
	}
}

static PrMap_Yard()
{
	// Северная галерея. Боковые комнаты выходят на площадку через широкие двери.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		for (new i; i < 2; i++)
		{
			new Float:y = 33.72 + float(i) * 9.63;
			PrMap_Finish(PrMap_Item(19377, s * 15.75, y, 9.03), PM_STEEL, 0xFF354D5B);
			PrMap_Finish(PrMap_Item(19464, s * 17.5, y, 1.45), PM_PLASTER, 0xFF416674);
			PrMap_Item(1893, s * 25.0, y, 3.94);
			PrMap_Item(1893, s * 7.0, y, 6.3);
			PrMap_Finish(PrMap_Item(19377, 9.63 * s, 28.899 + float(i) * 19.266, 9.03, 90.0), PM_STEEL, 0xFF354D5B);
		}
		for (new end=-1; end<=1; end+=2)
			PrMap_Finish(PrMap_Item(19353, 16.054*float(end), 38.532+9.633*s, 5.53, 90.0), PM_STEEL, 0xFF354D5B);
		for (new j; j < 2; j++)
			PrMap_Finish(PrMap_Item(19377, s * (22.3 + 9.63 * float(j)), 46.25, -1.25, 90.0), PM_PLASTER, 0xFF95AAB2);
		PrMap_Item(3496, 12.0*s, 40.0, -0.15, s > 0.0 ? 90.0 : 270.0);
		PrMap_Item(1280, 8.0*s, 31.0, 0.4, 90.0);
		for (new j = -2; j <= 2; j++)
		{
			PrMap_Finish(PrMap_Item(19476, 4.4*float(j), 40.0+6.4*s, 0.02, 90.0, -90.0), PM_PAINT, 0xFFEAF0E9);
			PrMap_Finish(PrMap_Item(19476, 10.5*s, 40.0+2.6*float(j), 0.02, 0.0, -90.0), PM_PAINT, 0xFFEAF0E9);
		}
		PrMap_Finish(PrMap_Item(19377, 0.0, 38.532+9.633*s, 9.03, 90.0), PM_STEEL, 0xFF354D5B);
	}
	for (new i; i < 4; i++)
	{
		PrMap_Item(2627, -32.0 + float(i)*1.65, 31.85, 0.0);
		PrMap_Item(2628, -32.0 + float(i)*2.6, 43.9, 0.0);
		PrMap_Item(2631, -31.0 + float(i)*2.6, 40.8, 0.05);
		PrMap_Item(2630, -32.0, 35.0 + float(i)*1.35, 0.0);
		PrMap_Item(944, 31.2, 32.6 + float(i)*3.7, 0.88);
		PrMap_Item(1893, -18.0+12.0*float(i), 50.67, 3.94);
	}
	PrMap_Item(2604, 27.6, 38.1, 0.8);
	PrMap_Item(3577, 22.0, 43.2, 0.78);
	PrMap_Sign(-17.37, 33.72, 2.3, 0.0, "GYM\nСПОРТЗАЛ", 0xFF155E62);
	PrMap_Sign(17.37, 33.72, 2.3, 180.0, "DEPOT\nКЛАДОВАЯ", 0xFF93491F);
	PrMap_Sign(0.0, 48.04, 5.16, 270.0, "NORTH\n13 - 24", 0xFF233F50);
	PrMap_Item(1280, -16.98, 12.36, 0.4, 180.0);
	PrMap_Item(1280, -16.98, -8.36, 0.4, 180.0);

	// Наряды, выдача инвентаря, приёмка и грузовой двор.
	PrMap_Item(2612, 23.8, 1.04, 1.8, 270.0);
	PrMap_Item(19922, 7.98, 3.25, 0.0);
	PrMap_Item(19900, 9.97, 3.25, 0.0);
	PrMap_Item(2994, -10.46, -8.0, 0.5);
	PrMap_Item(1300, -10.46, -9.29, 0.37);
	PrMap_Item(944, 5.23, -11.07, 0.88);
	PrMap_Item(3577, 13.34, -12.36, 0.78);
	PrMap_Item(2994, 16.44, -13.25, 0.5, 90.0);

	// Дробление камня и крышка теххода заподлицо с полом.
	PrMap_Item(747, 17.8, 11.02, 0.0);
	PrMap_Item(807, 14.4, 10.04, 0.2);
	PrMap_Item(19843, 4.0, 15.0, -0.035);
	PrMap_Item(1282, 5.3, 15.6, 0.67, 25.0);

	// Освещение основных проходов и наблюдение с уровня потолка.
	for (new i = -2; i <= 2; i++)
		PrMap_Item(1893, float(i) * 8.0 - 0.5, 22.5, 3.94);
	PrMap_Item(1616, -7.65, -7.9, 6.4, 150.0);
	PrMap_Item(1616, -18.58, 20.7, 4.0, 195.0);
	PrMap_Item(1616, 18.58, 20.7, 4.0, 20.0);
}

// Вход с юга. Высота склона у фасада 17.22–17.41. Верх площадки 17.45,
// под ней цоколь: у задней стены грунт опускается до 16.51.
static PrMap_Lobby()
{
	PrMap_Finish(PrMap_Add(19377, 149.0, 2325.78, 17.361, 0.0, 90.0), PM_PAVER, 0xFFCDD4D6);
	PrMap_Finish(PrMap_Add(19377, 149.0, 2325.78, 17.183, 0.0, 90.0), PM_CONCRETE, 0xFF82949B);
	PrMap_Finish(PrMap_Add(19377, 149.0, 2325.78, 21.63, 0.0, 90.0), PM_PAINT, 0xFF354D5B);
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:x = 149.0 + float(side) * 4.8;
		PrMap_Finish(PrMap_Add(19377, x, 2325.78, 16.38), PM_PLASTER, 0xFFAFBBB8);
		PrMap_Finish(PrMap_Add(19377, 149.0 + float(side) * 5.15, 2325.78, 11.84), PM_CONCRETE, 0xFF82949B);
		PrMap_Add(19121, x, 2320.35, 17.81);
	}
	PrMap_Add(1280, 144.85, 2325.6, 17.85, 180.0);
	PrMap_Add(2604, 149.0, 2329.0, 18.25);
	PrMap_Add(1714, 149.0, 2329.95, 17.45);
	// Собственная задняя стена закрывает стык низкой стойки ворот с потолком КПП.
	PrMap_Finish(PrMap_Add(19377, 149.0, 2330.39, 16.38, 90.0), PM_PAINT, 0xFF354D5B);
	PrMap_Add(1569, 151.05, 2330.19, 17.45);
	PrMap_Add(1893, 149.0, 2325.8, 21.45);
	PrMap_Add(1616, 153.55, 2329.65, 21.43, 230.0);

}

// Периметр 112 на 56 м, расширение к востоку. Маршруты побега проходят
// севернее и западнее ограды. Полоса проезда оставлена на склоне грунта.
static PrMap_Board(Float:x, Float:y, Float:z, Float:angle, const caption[], color)
{
	new o = PrMap_Add(19482, x, y, z, angle);
	if (o != INVALID_OBJECT_ID)
		SetObjectMaterialText(o, caption, 0, OBJECT_MATERIAL_SIZE_512x256, "Arial", 51, true, 0xFFFDF2D2, color, OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
}

// Съезд с грунтовой дороги аэродрома. Отметки верха на стыках через 9.60 м.
static PrMap_RoadPart(model,Float:x,Float:y,Float:z,Float:rz,Float:ry,Float:rx,surface=-1,color=0)
{
	if (gDetailCount>=sizeof gDetail) { gPrMapFailed=true; return; }
	new i=gDetailCount++;
	gDetail[i][pdModel]=model;
	gDetail[i][pdX]=x;
	gDetail[i][pdY]=y;
	gDetail[i][pdZ]=z;
	gDetail[i][pdRX]=rx;
	gDetail[i][pdRY]=ry;
	gDetail[i][pdRZ]=rz;
	gDetail[i][pdSurface]=surface;
	gDetail[i][pdColor]=color;
	gDetail[i][pdCaption][0]=0;
}

static PrMap_Road()
{
	gRoadStart=gDetailCount;
	static const Float:grade[] = {19.24,18.12,17.91,17.35,16.78,16.20,15.65,15.56,15.49};
	for (new i; i < sizeof grade - 1; i++)
	{
		new Float:y = 2315.8 + float(i)*9.6;
		new Float:z = (grade[i]+grade[i+1])*0.5;
		new Float:pitch = atan((grade[i+1]-grade[i])/9.6);
		PrMap_Finish(PrMap_Add(19377,111.0,y,z-0.09,0.0,90.0,230.0,pitch),PM_TARMAC,0xFFA8ACB1);
		if (i<6)
			PrMap_Finish(PrMap_Add(18765,111.0,y,z-2.66,0.0,0.0,180.0,pitch),PM_CONCRETE,0xFF8A9297);
		if (i)
			PrMap_Finish(PrMap_Add(19476,111.0,y,z+0.02,0.0,-90.0,120.0,pitch),PM_PAINT,0xFFFFCA69);
		// Светлая кромка, спаренные штрихи и отражатели. Проезд у поворота открыт.
		for (new side=-1;side<=1;side+=2)
		{
			new Float:k=float(side);
			if (i)
			{
				new Float:dy=k*1.04;
				PrMap_RoadPart(19476,111.0,y+dy,z+0.02+dy*floattan(pitch,degrees),0.0,-90.0,pitch,PM_PAINT,0xFFFFCA69);
			}
			if (i==0 && side==1) continue;
			PrMap_RoadPart(19377,111.0+4.75*k,y,z-5.22,0.0,0.0,pitch,PM_PAINT,0xFFE7E6D8);
			if (i>0 && i<6)
				PrMap_RoadPart(973,111.0+5.04*k,y,z+0.67,90.0*k,-pitch*k,0.0);
			if (i<7) PrMap_RoadPart(1215,111.0+4.94*k,y+4.52,z+0.50+4.52*floattan(pitch,degrees),0.0,0.0,0.0);
		}
		if (i % 2 == 0) PrMap_Add(1294,104.6,y,z+3.99,180.0);
		if (i==1 || i==3 || i==5)
		{
			PrMap_RoadPart(676,102.2,y,z-0.42,25.0*float(i),0.0,0.0);
			PrMap_RoadPart(759,100.3,y-2.0,z-0.65,46.0*float(i),0.0,0.0);
		}
	}
	// Горизонтальная ветка повторяет поперечный уклон въезда.
	for (new i; i < 4; i++)
	{
		new Float:x = 121.45+10.45*float(i);
		new Float:z = 18.55-0.24*float(i);
		PrMap_Finish(PrMap_Add(19377,x,2315.8,z-0.09,0.0,91.31,220.0,-6.65),PM_TARMAC,0xFFA8ACB1);
		if (i<3)
			PrMap_Finish(PrMap_Add(18765,x,2315.8,z-2.66,0.0,1.31,180.0,-6.65),PM_CONCRETE,0xFF8A9297);
		for (new side=-1;side<=1;side+=2)
		{
			new Float:k=float(side);
			PrMap_RoadPart(19476,x+k*0.52,2315.8,z+0.024-0.012*k,90.0,-83.35,1.31,PM_PAINT,0xFFFFCA69);
			if (i==3) continue;
			PrMap_RoadPart(19377,x,2315.8+4.52*k,z-5.21-0.527*k,90.0,0.0,1.31,PM_PAINT,0xFFE7E6D8);
			PrMap_RoadPart(1215,x+4.7,2315.8+4.75*k,z+0.42-0.554*k,0.0,0.0,0.0);
			if (side<0) PrMap_RoadPart(973,x,2310.96,z+1.23,0.0,1.31,0.0);
		}
		if (i<3)
		{
			PrMap_RoadPart(681,x,2308.7,z+0.39,52.0*float(i),0.0,0.0);
			PrMap_RoadPart(759,x+2.0,2308.4,z+0.48,15.0,0.0,0.0);
		}
	}
	PrMap_Add(1294,104.6,2379.5,19.96,180.0);
	PrMap_Finish(PrMap_Add(19464,111.0,2309.4,19.87,90.0),PM_STEEL,0xFF1F3941);
	PrMap_Board(111.0,2309.56,21.02,90.0,"<<   КПП   45 м\nBONE COUNTY",0xFF174C55);
	PrMap_Add(19464,103.8,2385.6,15.35);
	PrMap_Board(103.96,2385.6,16.91,0.0,"BONE COUNTY\nТЮРЬМА   >>",0xFF174C55);
}

// Открытая пешеходная площадь у восточного входа, без проверки фракции.
static PrMap_Plaza()
{
	for (new i; i < 3; i++)
	{
		new Float:x = 171.48 + 10.48 * float(i);
		for (new j; j < 2; j++)
		{
			new Float:y = 2315.75 + 9.60*float(j);
			new Float:z = 17.51 + 0.024*(x-166.24) - 0.090*(y-2315.75);
			PrMap_Finish(PrMap_Add(19377,x,y,z-0.09,0.0,88.63,210.0,-5.14),j ? PM_PAVER : PM_TARMAC,j ? 0xFFCDD5D6 : 0xFFB2B8BC);
			PrMap_Finish(PrMap_Add(19377,x,y,z-0.26,0.0,88.63,210.0,-5.14),PM_CONCRETE,0xFF87969F);
		}
		for (new j; j < 3; j++)
			PrMap_Finish(PrMap_Add(19476,x-3.5+3.5*float(j),2316.0,17.51+0.024*(x-169.74+3.5*float(j)),0.0,-91.37,100.0,-5.14),PM_PAINT,0xFFFFFFFF);
	}
	// Пешеходная галерея отделена от манёвров на стоянке.
	for (new i; i<3; i++)
	{
		new Float:x=175.0+9.92*float(i), Float:rise=0.024*(x-170.3);
		PrMap_Finish(PrMap_Add(18766,x,2327.70,20.72,0.0,0.0,200.0,90.0),PM_CONCRETE,0xFFEEE1C9);
		PrMap_RoadPart(1893,x,2326.8,20.12,0.0,0.0,0.0);
		PrMap_Finish(PrMap_Add(18766,x,2325.27,20.75,0.0,0.0,190.0,90.0),PM_STEEL,0xFF444B47);
		PrMap_Add(1280,x,2327.4,17.04+rise,90.0);
		PrMap_Add(638,x,2321.95,17.75+rise,90.0);
	}
	for (new i; i<4; i++)
	{
		new Float:x=170.28+9.76*float(i);
		PrMap_Finish(PrMap_Add(18762,x,2325.69,17.74),PM_BRICK,0xFFD8B597);
		PrMap_RoadPart(1215,x,2322.0,17.89+0.024*(x-171.0),0.0,0.0,0.0);
	}
	PrMap_Add(1294,198.8,2310.2,22.98,180.0);
	// Разрыв стены на X 204.65 ведёт в открытый сквер перед складом.
	PrMap_Board(204.65,2330.49,21.40,270.0,"03    СКВЕР\nСВОБОДНЫЙ ВХОД",0xFF17615D);
	for (new j=-1; j<=1; j++)
		PrMap_Finish(PrMap_Add(19353,204.65+3.208*float(j),2330.64,21.40,90.0),PM_STEEL,0xFF354D5B);
	PrMap_Finish(PrMap_Add(19377,202.62,2315.80,18.63,0.0,84.8,170.0,-5.24),PM_TARMAC,0xFFB2B8BC);
	PrMap_Finish(PrMap_Add(19377,202.62,2325.38,17.75,0.0,84.8,170.0,-5.24),PM_PAVER,0xFFBBC7CB);
	PrMap_Finish(PrMap_Add(19377,202.62,2334.96,16.86,0.0,84.8,170.0,-5.36),PM_PAVER,0xFFBBC7CB);
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:x = 204.65 + 2.92*float(side);
		PrMap_Finish(PrMap_Add(18762,204.65+4.55*float(side),2330.7,17.20),PM_BRICK,0xFFF4D9BD);
		PrMap_Add(1215,x,2330.1,18.16+0.3*float(side));
		PrMap_Add(1215,204.65+4.05*float(side),2329.8,18.17+0.4*float(side));
		PrMap_Add(1280,x,2335.3,17.55+0.3*float(side),side == 1 ? 0.0 : 180.0);
		PrMap_Add(638,x,2337.4,17.64+0.3*float(side),90.0);
		PrMap_Add(1290,x,2339.1,21.55);
	}
	PrMap_Add(955,181.6,2328.7,17.34);
	PrMap_Add(956,182.95,2328.7,17.37);
	new lobby=PrMap_Add(19477,184.95,2322.72,20.87,270.0);
	if (lobby!=INVALID_OBJECT_ID)
		SetObjectMaterialText(lobby,"ОЖИДАНИЕ",0,OBJECT_MATERIAL_SIZE_256x128,"Arial",35,true,0xFFFFEAC7,0xFF315249,OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
}

static PrMap_Gatehouse()
{
	// Два поста на кирпичных пилонах. Между внутренними гранями 21,4 м.
	for (new side=-1; side<=1; side+=2)
	{
		new Float:k=float(side), Float:x=154.15+13.20*k;
		PrMap_Finish(PrMap_Add(18764,x,2323.00,19.04),PM_CONCRETE,0xFFD0C3AC);
		PrMap_Finish(PrMap_Add(18764,x,2323.00,24.03),PM_BRICK,0xFFE2BAA5);
		PrMap_Finish(PrMap_Add(18764,x,2323.00,29.02),PM_BRICK,0xFFE2BAA5);
		PrMap_Finish(PrMap_Add(19741,x,2323.00,31.54),PM_CONCRETE,0xFFDBCBB0);
		PrMap_Add(3881,x+0.26,2323.48,33.44,180.0);
		PrMap_RoadPart(19741,x,2323.0,21.53,0.0,0.0,0.0,PM_CONCRETE,0xFFCCBBA4);
		PrMap_RoadPart(19741,x,2323.0,30.73,0.0,0.0,0.0,PM_STEEL,0xFF293C42);
		PrMap_RoadPart(1616,x-2.0*k,2320.32,30.4,side>0 ? 240.0 : 295.0,0.0,0.0);
		for (new j; j<2; j++)
		{
			new Float:z=23.55+5.23*float(j);
			PrMap_RoadPart(19353,x,2320.46,z,90.0,0.0,0.0,PM_PAINT,0xFF243136);
			for (new q=-1;q<=1;q++)
				PrMap_RoadPart(19304,x,2320.32,z+1.18*float(q),0.0,0.0,0.0);
		}
		PrMap_RoadPart(638,x,2319.65,18.19-0.19*k,90.0,0.0,0.0);
		PrMap_RoadPart(1215,x+1.97,2319.6,18.04-0.19*k,0.0,0.0,0.0);
		PrMap_RoadPart(1215,x-1.97,2319.6,18.04-0.19*k,0.0,0.0,0.0);
	}
	// Единый козырёк над приёмной и проездом.
	for (new i; i<2; i++)
	{
		new Float:x=148.92+10.46*float(i);
		PrMap_Finish(PrMap_Add(19377,x,2324.75,22.77,0.0,90.0),PM_CONCRETE,0xFFDFD3BD);
		PrMap_Finish(PrMap_Add(19377,x,2324.75,29.06,0.0,90.0),PM_STEEL,0xFF384440);
		PrMap_Finish(PrMap_Add(18766,x,2321.10,25.31),PM_BRICK,0xFFD0AC8D);
		PrMap_Finish(PrMap_Add(18766,x,2329.01,25.31),PM_BRICK,0xFFC6AA92);
		PrMap_Finish(PrMap_Add(18766,x,2321.86,28.46,0.0,0.0,190.0,90.0),PM_SLAB,0xFFD7C9AE);
		PrMap_Finish(PrMap_Add(18766,x,2321.86,22.72,0.0,0.0,190.0,90.0),PM_SLAB,0xFFD7C9AE);
		PrMap_Add(1893,x,2321.9,22.10);
		PrMap_RoadPart(1893,x,2327.2,22.52,0.0,0.0,0.0);
		if (!i) PrMap_RoadPart(984,154.15,2320.31,29.80,90.0,0.0,0.0);
		PrMap_RoadPart(983,144.55+19.2*float(i),2320.31,29.80,90.0,0.0,0.0);
		new lane=PrMap_Add(19477,x,2319.30,22.18,270.0);
		if (lane!=INVALID_OBJECT_ID)
			SetObjectMaterialText(lane,i ? ("02  ОХРАНА") : ("01  ВХОД"),0,OBJECT_MATERIAL_SIZE_256x128,"Arial",35,true,0xFFFFEAC7,i ? 0xFF934528 : 0xFF315249,OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
	}
	PrMap_Finish(PrMap_Add(18762,154.15,2321.12,25.31),PM_BRICK,0xFFD3A891);
	PrMap_Finish(PrMap_Add(18762,154.15,2329.04,25.31),PM_BRICK,0xFFD3A891);
	for (new side=-1; side<=1; side+=2)
	{
		new Float:x = 154.15+9.02*float(side);
		PrMap_RoadPart(19353,x,2320.45,25.34,90.0,0.0,0.0,PM_PAINT,0xFF243136);
		for (new j=-1;j<=1;j++)
			PrMap_RoadPart(19304,x,2320.34,25.34+1.18*float(j),0.0,0.0,0.0);
		PrMap_RoadPart(18762,154.15+7.50*float(side),2320.16,25.31,0.0,0.0,0.0,PM_CONCRETE,0xFFECDABD);
	}
	new board=PrMap_Add(19479,154.15,2320.22,25.36,270.0);
	if (board!=INVALID_OBJECT_ID)
		SetObjectMaterialText(board,"BONE COUNTY\nSTATE PRISON",0,OBJECT_MATERIAL_SIZE_512x256,"Arial",64,true,0xFFF9E5BB,0xFF303C3D,OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
	PrMap_Finish(PrMap_Add(18762,154.32,2320.73,20.23),PM_CONCRETE,0xFFD9C9AF);
	for (new i; i<2; i++)
		PrMap_RoadPart(987,171.35+11.98*float(i),2331.11,16.81,0.0,0.0,0.0);
	PrMap_Add(1294,137.4,2319.9,22.1,0.0);
	PrMap_Add(638,145.5,2319.55,18.22,90.0);
	PrMap_Add(638,152.7,2319.55,18.19,90.0);
}

static PrMap_Outside()
{
	new block = PrMap_Add(3584, 159.8, 2372.0, 19.87, 90.0);
	if (block != INVALID_OBJECT_ID)
	{
		SetObjectMaterial(block, 0, 9514, "711_sfw", "brick", 0xFFA8A49E);
		SetObjectMaterial(block, 1, 4552, "ammu_lan2", "sl_lavicdtwall1", 0xFF7C8D92);
	}
	new office = PrMap_Add(4021, 141.5, 2346.8, 21.87);
	if (office != INVALID_OBJECT_ID)
		SetObjectMaterial(office, 2, 10765, "airportgnd_sfse", "white", 0xFF354D5B);
	PrMap_Add(3268, 179.85, 2346.9, 14.94);
	new tower = PrMap_Add(11461, 129.5, 2359.4, 15.03);
	if (tower != INVALID_OBJECT_ID)
		SetObjectMaterial(tower, 1, 10765, "airportgnd_sfse", "ws_oldpainted2rusty", 0xFF8C9EA2);

	// Восточная зона снабжения. Поперечный проезд между складом и контейнерами.
	PrMap_Add(16326, 215.0, 2345.8, 16.24);
	PrMap_Add(3574, 205.0, 2376.0, 18.15);
	PrMap_Add(3576, 218.5, 2372.5, 16.95);
	PrMap_Add(3577, 217.1, 2368.7, 16.24);
	PrMap_Add(16095, 196.0, 2344.0, 15.14, 90.0);
	PrMap_Add(1290, 224.5, 2359.0, 21.44, 90.0);

	// Сетка с проволокой на севере и по бокам, четыре вышки по углам.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		PrMap_Add(8210, 176.0 + s * 27.92, 2386.35, 17.57);
		PrMap_Add(8210, 176.0 + s * 55.85, 2358.42, 17.8, side < 0 ? 270.0 : 90.0);
		PrMap_Add(3279, 176.0 + s * 50.52, 2381.02, 15.42, side < 0 ? 0.0 : 180.0);
		PrMap_Add(16327, 176.0 + s * 52.0, 2334.2, side < 0 ? 16.35 : 17.25, 180.0);
		PrMap_Finish(PrMap_Add(19464, PM_GATE_X + s * 8.53, 2330.63, 18.42, 90.0), PM_PAINT, 0xFF354D5B);
		PrMap_Add(1290, PM_GATE_X + s * 6.87, 2331.6, 21.87, 90.0);
	}
	for (new i = -3; i <= 6; i++)
	{
		if (!i || i == 4) continue;
		new Float:x = PM_GATE_X + (i < 0 ? -6.25 : 6.25) + 9.6 * float(i);
		PrMap_Finish(PrMap_Add(19377, x, 2330.62, 16.58, 90.0), PM_PLASTER, 0xFFAFBBB8);
	}
	PrMap_Finish(PrMap_Add(19353, 230.25, 2330.62, 19.68, 90.0), PM_PLASTER, 0xFFAFBBB8);
	gPrGate = PrMap_Add(19912, PM_GATE_X + 5.75, PM_GATE_Y, PM_GATE_Z);
	new booth = PrMap_Add(967, 166.65, 2328.91, 16.15, 180.0);
	if (booth != INVALID_OBJECT_ID)
	{
		SetObjectMaterial(booth, 0, 16271, "des_factory", "corr_2_plaintiledblue", 0xFFD4DDE8);
		SetObjectMaterial(booth, 1, 10765, "airportgnd_sfse", "white", 0xFF354D5B);
	}
	// Дорога на южном склоне. Поперечный уклон 1.8%, продольный 7.7%.
	// Плиты 6.25 х 6.25 заканчиваются до направляющей подвижных ворот.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:dx = 3.121 * float(side);
		for (new row = -1; row <= 1; row++)
		{
			new Float:dy = 6.225 * float(row);
			new Float:z = 17.114 - 0.0178 * dx - 0.0769 * dy;
			PrMap_Finish(PrMap_Add(19741, 160.0 + dx, 2320.73 + dy, z, 0.0, 1.02, 150.0, -4.40), PM_TARMAC, 0xFFEEEEEF);
		}
	}
	PrMap_Finish(PrMap_Add(19741, 150.63, 2317.89, 17.558, 0.0, 0.58, 150.0, -3.2), PM_PAVER, 0xFFCDD4D6);
	// Осевая разметка прилегает к полотну и не мешает машине.
	for (new i = -4; i <= 4; i++)
	{
		new Float:dy = 2.0 * float(i);
		PrMap_Finish(PrMap_Add(19476, 160.0, 2320.73 + dy, 17.196 - 0.0769 * dy, 0.0, -88.98, 115.0, -4.4), PM_PAINT, 0xFFEAC476);
	}
	PrMap_Lobby();
	PrMap_Road();
	PrMap_Plaza();
	// Контрастные отбойники на стационарных стойках, вне хода створки.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:x = PM_GATE_X + 6.22 * float(side);
		for (new j = 0; j < 3; j++)
			PrMap_Finish(PrMap_Add(19476, x, 2330.478, 17.98 + 0.27 * float(j), 270.0), PM_STRIPE, 0xFFFFFFFF);
	}
	PrMap_Gatehouse();
}

stock bool:PrMap_Build()
{
	if (gPrMapUsed) return true;
	gPrMapFailed = false;
	gDetailCount=0;
	PrMap_Shell();
	PrMap_Atrium();
	PrMap_Wayfinding();
	PrMap_Cells();
	PrMap_Partitions();
	PrMap_Reception();
	PrMap_West();
	PrMap_East();
	PrMap_Yard();
	PrMap_Outside();
	if (gPrMapFailed)
	{
		printf("[Prison] Object pool exhausted, removing %d prison objects", gPrMapUsed);
		gPrGate = INVALID_OBJECT_ID;
		gDetailCount=0;
		while (gPrMapUsed > 0) DestroyObject(gPrMapObj[--gPrMapUsed]);
		for (new i; i < PM_BAYS; i++) gPrMapDoor[i] = INVALID_OBJECT_ID;
		return false;
	}
	printf("[Prison] Bone County: %d objects + %d details, %d cells", gPrMapUsed, gDetailCount, PM_BAYS);
	return true;
}
