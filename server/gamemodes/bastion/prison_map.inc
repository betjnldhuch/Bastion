// Bone County. Панели общие для всех 42 блоков, люди разделены виртуальными мирами.
// Внешний КПП остаётся в мире 0. Ни один штатный объект карты не удаляется.
#define PR_WORLD (620000)
#define PR_INT   (1)
#define PR_X     (2200.0)
#define PR_Y     (-2250.0)
#define PR_Z     (1500.0)
#define PM_BAYS  (12)
#define PM_GATE_X (160.0)
#define PM_GATE_Y (2330.3)
#define PM_GATE_Z (19.05)
#define PM_HALF_X (33.6)
#define PM_HALF_Y (28.8)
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
	PM_SHOP, PM_CANTEEN, PM_SHOWER, PM_MED, PM_GYM, PM_TUNNEL, PM_FREIGHT,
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
	{-21.6,3.0}, {-29.6,4.0}, {-29.6,-4.0}, {-29.6,-12.0}, {-10.0,12.0}, {4.0,15.0}, {16.0,-11.0}
};

stock PrMap_Point(spot, &Float:x, &Float:y, &Float:z)
{
	if (spot < 0 || spot >= PM_COUNT) return 0;
	x = gPrMapXY[spot][0];
	y = gPrMapXY[spot][1];
	z = 18.3;
	if (spot != PM_GATE && spot != PM_RELEASE)
	{
		x += PR_X;
		y += PR_Y;
		z = PR_Z + 1.05;
	}
	return 1;
}

// 12 пролётов по 3.5 м. Выход справа от середины пролёта.
static Float:PrMap_Bay(index)
{
	return -19.25 + float(index) * 3.5;
}

stock PrMap_Cell(index, &Float:x, &Float:y, &Float:z)
{
	if (index < 0 || index >= PM_BAYS) return 0;
	x = PR_X + PrMap_Bay(index) + 0.55;
	y = PR_Y + 26.2;
	z = PR_Z + 1.05;
	return 1;
}

stock bool:PrMap_Inside(playerid)
{
	new world = GetPlayerVirtualWorld(playerid);
	if (world < PR_WORLD || world >= PR_WORLD + (MAX_PLAYERS + PM_BAYS * 2 - 1) / (PM_BAYS * 2) || GetPlayerInterior(playerid) != PR_INT) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return floatabs(x - PR_X) <= PM_HALF_X && floatabs(y - PR_Y) <= PM_HALF_Y && z >= PR_Z && z <= PR_Z + 4.0;
}

stock bool:PrMap_InCell(playerid, index)
{
	if (index < 0 || index >= PM_BAYS || !PrMap_Inside(playerid)) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return y >= PR_Y + PM_CELL_FRONT && floatabs(x - PR_X - PrMap_Bay(index)) < 1.75;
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

static gPrMapObj[416], gPrMapUsed;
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
static PrMap_Add(model, Float:x, Float:y, Float:z, Float:rz = 0.0, Float:ry = 0.0, Float:draw = 235.0)
{
	if (gPrMapFailed || gPrMapUsed == sizeof gPrMapObj)
	{
		gPrMapFailed = true;
		return INVALID_OBJECT_ID;
	}
	new obj = CreateObject(model, x, y, z, 0.0, ry, rz, draw);
	if (obj == INVALID_OBJECT_ID || !obj)
	{
		gPrMapFailed = true;
		return INVALID_OBJECT_ID;
	}
	gPrMapObj[gPrMapUsed++] = obj;
	return obj;
}

static PrMap_Item(model, Float:x, Float:y, Float:z, Float:rz = 0.0, Float:ry = 0.0)
{
	return PrMap_Add(model, PR_X + x, PR_Y + y, PR_Z + z, rz, ry, 85.0);
}

enum { PM_CONCRETE, PM_PLASTER, PM_TILE, PM_BRICK, PM_PAINT }

static PrMap_Finish(obj, surface, color)
{
	if (obj == INVALID_OBJECT_ID) return;
	switch (surface)
	{
		case PM_CONCRETE: SetObjectMaterial(obj, 0, 10101, "2notherbuildsfe", "Bow_Abpave_Gen", color);
		case PM_PLASTER:  SetObjectMaterial(obj, 0, 4552, "ammu_lan2", "sl_lavicdtwall1", color);
		case PM_TILE:     SetObjectMaterial(obj, 0, 14789, "ab_sfgymmain", "gym_floor6", color);
		case PM_BRICK:    SetObjectMaterial(obj, 0, 9514, "711_sfw", "brick", color);
		case PM_PAINT:    SetObjectMaterial(obj, 0, 10765, "airportgnd_sfse", "white", color);
	}
}

static PrMap_Shell()
{
	// Блок 67.2 х 57.6 м. Пол и потолок из плит 10.50 х 9.63 х 0.172 м.
	for (new row = 0; row < 6; row++)
	{
		new Float:y = -24.0 + 9.6 * float(row);
		for (new col = -3; col <= 3; col++)
		{
			new Float:x = float(col) * 10.5;
			new floorObj = PrMap_Item(19377, x, y, -0.086, 0.0, 90.0);
			new ceilObj = PrMap_Item(19377, x, y, 4.086, 0.0, 90.0);
			if (col == -3 && row > 0 && row < 5)
				PrMap_Finish(floorObj, PM_TILE, 0xFFE0F0EE);
			else if (row == 0 || row == 5)
				PrMap_Finish(floorObj, PM_CONCRETE, 0xFF84949E);
			else
				PrMap_Finish(floorObj, PM_CONCRETE, 0xFFCFC5B0);
			PrMap_Finish(ceilObj, PM_PAINT, 0xFFDCE1DE);
		}
		PrMap_Finish(PrMap_Item(19377, -33.686, y, -1.25), PM_PLASTER, 0xFF9FB8BC);
		PrMap_Finish(PrMap_Item(19377, 33.686, y, -1.25), PM_BRICK, 0xFFE9CEB1);
	}
	for (new col = -3; col <= 3; col++)
	{
		new Float:x = float(col) * 9.6;
		PrMap_Finish(PrMap_Item(19377, x, -28.886, -1.25, 90.0), PM_PLASTER, 0xFF95AAB2);
		PrMap_Finish(PrMap_Item(19377, x, 28.886, -1.25, 90.0), PM_BRICK, 0xFFCEBAA8);
	}
}

static PrMap_Cells()
{
	for (new i = 0; i <= PM_BAYS; i++)
		PrMap_Finish(PrMap_Item(19464, -21.0 + 3.5 * float(i), 26.96, 1.45), PM_PLASTER, 0xFF9EADB0);

	for (new i = 0; i < PM_BAYS; i++)
	{
		new Float:x = PrMap_Bay(i);
		// Решётки по 1.76 м, фрамуга во всю ширину. Открытая створка уходит за потолок.
		PrMap_Item(19303, x - 0.875, PM_CELL_FRONT, 1.24);
		gPrMapDoor[i] = PrMap_Item(19302, x + 0.875, PM_CELL_FRONT, 5.5);
		PrMap_Item(19304, x, PM_CELL_FRONT, 3.105);
		// Два яруса вдоль левой стены. Место перед выходом свободно для обоих игроков.
		PrMap_Item(1771, x - 0.935, 26.35, 0.635);
		PrMap_Item(1771, x - 0.935, 26.35, 1.925);
		PrMap_Item(2602, x + 1.22, 28.04, 0.52, 270.0);
	}
}

stock PrMap_Lock(bool:locked)
{
	if (!gPrMapUsed || gPrMapFailed) return 0;
	for (new i = 0; i < PM_BAYS; i++)
		SetObjectPos(gPrMapDoor[i], PR_X + PrMap_Bay(i) + 0.875, PR_Y + PM_CELL_FRONT, PR_Z + (locked ? 1.24 : 5.5));
	return 1;
}

static PrMap_Partitions()
{
	// По четыре секции глубиной 8 м на каждом фланге. Между простенками
	// со стороны двора оставляем проходы по 4.8 м, вдоль крыла — ещё 3.6 м.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		PrMap_Finish(PrMap_Item(19377, s * 28.8, 16.0, -1.25, 90.0), PM_BRICK, 0xFFCFC5B0);
		PrMap_Finish(PrMap_Item(19377, s * 28.8, -16.0, -1.25, 90.0), PM_PLASTER, 0xFFA8BBC2);
		for (new i = -1; i <= 1; i++)
		{
			new Float:y = float(i) * 8.0;
			PrMap_Finish(PrMap_Item(19464, s * 30.65, y, 1.45, 90.0), PM_PLASTER, 0xFFBECBC8);
			PrMap_Finish(PrMap_Item(19353, s * 24.0, y, 1.75), PM_PLASTER, 0xFF476879);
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
	// Спортивный уголок и площадка для прогулок.
	PrMap_Item(2627, -15.35, 13.08, 0.0);
	PrMap_Item(2627, -14.07, 13.08, 0.0);
	PrMap_Item(2628, -12.4, 13.08, 0.0);
	PrMap_Item(2630, -11.13, 13.08, 0.0);
	PrMap_Item(2631, -12.6, 10.25, 0.05);
	PrMap_Item(3496, 0.0, 14.95, -0.15, 180.0);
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
	PrMap_Item(1616, -7.65, -7.9, 4.0, 150.0);
	PrMap_Item(1616, -18.58, 20.7, 4.0, 195.0);
	PrMap_Item(1616, 18.58, 20.7, 4.0, 20.0);
}

// Вход для посетителей с юга. Плита заподлицо с грунтом на подходе,
// её восточный край за стеной приёмной и вне автомобильной полосы.
static PrMap_Lobby()
{
	PrMap_Finish(PrMap_Add(19377, 149.0, 2325.78, 17.164, 0.0, 90.0), PM_CONCRETE, 0xFFA5A5A1);
	PrMap_Finish(PrMap_Add(19377, 149.0, 2325.78, 21.63, 0.0, 90.0), PM_PAINT, 0xFF354D5B);
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:x = 149.0 + float(side) * 4.8;
		PrMap_Finish(PrMap_Add(19377, x, 2325.78, 16.38), PM_PLASTER, 0xFFAFBBB8);
		PrMap_Add(19121, x, 2320.35, 17.81);
	}
	PrMap_Add(1280, 144.85, 2325.6, 17.65, 180.0);
	PrMap_Add(2604, 149.0, 2329.0, 18.05);
	PrMap_Add(1714, 149.0, 2329.95, 17.25);
	PrMap_Add(1569, 151.05, 2330.35, 17.25);
	PrMap_Add(1893, 149.0, 2325.8, 21.45);
	PrMap_Add(1616, 153.55, 2329.65, 21.43, 230.0);
	new sign = PrMap_Add(19482, 149.0, 2320.9, 21.5, 270.0);
	if (sign != INVALID_OBJECT_ID)
		SetObjectMaterialText(sign, "BASTION\nBONE COUNTY\nVISITORS", 0, OBJECT_MATERIAL_SIZE_512x256, "Arial", 59, true, 0xFFFFCF85, 0xFF223644, OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
}

// Периметр 112 на 56 м, расширение к востоку. Маршруты побега проходят
// севернее и западнее ограды. Полоса проезда оставлена на склоне грунта.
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
	PrMap_Add(11461, 129.5, 2359.4, 15.03);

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
		if (!i) continue;
		new Float:x = PM_GATE_X + (i < 0 ? -6.25 : 6.25) + 9.6 * float(i);
		PrMap_Finish(PrMap_Add(19377, x, 2330.62, 16.58, 90.0), PM_PLASTER, 0xFFAFBBB8);
	}
	PrMap_Finish(PrMap_Add(19353, 230.25, 2330.62, 19.68, 90.0), PM_PLASTER, 0xFFAFBBB8);
	gPrGate = PrMap_Add(19912, PM_GATE_X + 5.75, PM_GATE_Y, PM_GATE_Z);
	PrMap_Add(967, 166.65, 2328.91, 16.15, 180.0);
	PrMap_Lobby();
	new sign = PrMap_Add(19482, 171.0, 2330.07, 20.26, 270.0);
	if (sign != INVALID_OBJECT_ID)
		SetObjectMaterialText(sign, "BASTION\nBONE COUNTY\nPENITENTIARY", 0, OBJECT_MATERIAL_SIZE_512x256, "Arial", 59, true, 0xFFFFCF85, 0xFF223644, OBJECT_MATERIAL_TEXT_ALIGN_CENTER);
}

stock bool:PrMap_Build()
{
	if (gPrMapUsed) return true;
	gPrMapFailed = false;
	PrMap_Shell();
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
		while (gPrMapUsed > 0) DestroyObject(gPrMapObj[--gPrMapUsed]);
		for (new i; i < PM_BAYS; i++) gPrMapDoor[i] = INVALID_OBJECT_ID;
		return false;
	}
	printf("[Prison] Bone County: %d objects, %d double cells per block", gPrMapUsed, PM_BAYS);
	return true;
}
