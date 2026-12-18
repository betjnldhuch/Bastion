// Bone County. Панели общие для всех 42 блоков, люди разделены виртуальными мирами.
// Внешний КПП остаётся в мире 0. Ни один штатный объект карты не удаляется.
#define PR_WORLD (620000)
#define PR_INT   (1)
#define PR_X     (2200.0)
#define PR_Y     (-2250.0)
#define PR_Z     (1500.0)
#define PM_BAYS  (12)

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
	{160.0,2326.0}, {151.0,2325.0},
	{-4.0,-15.0}, {-10.0,-12.0}, {-14.6,-16.0}, {-21.6,-16.8},
	{16.0,-13.1}, {16.0,-15.7}, {21.0,-17.2},
	{6.0,2.0}, {6.0,-6.0}, {0.0,0.0},
	{20.0,8.0}, {-20.0,8.0}, {-6.0,-5.0}, {20.0,3.0}, {10.0,9.0}, {20.0,-2.0}, {20.0,-7.0},
	{-12.0,3.0}, {-20.0,3.0}, {-20.0,-2.0}, {-20.0,-7.0}, {-6.0,7.0}, {4.0,10.0}, {12.0,-6.0}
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
	y = PR_Y + 16.6;
	z = PR_Z + 1.05;
	return 1;
}

stock bool:PrMap_Inside(playerid)
{
	new world = GetPlayerVirtualWorld(playerid);
	if (world < PR_WORLD || world >= PR_WORLD + (MAX_PLAYERS + PM_BAYS * 2 - 1) / (PM_BAYS * 2) || GetPlayerInterior(playerid) != PR_INT) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return floatabs(x - PR_X) <= 24.0 && floatabs(y - PR_Y) <= 19.2 && z >= PR_Z && z <= PR_Z + 4.0;
}

stock bool:PrMap_InCell(playerid, index)
{
	if (index < 0 || index >= PM_BAYS || !PrMap_Inside(playerid)) return false;
	new Float:x, Float:y, Float:z;
	GetPlayerPos(playerid, x, y, z);
	return y >= PR_Y + 14.4 && floatabs(x - PR_X - PrMap_Bay(index)) < 1.75;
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

static gPrMapObj[328], gPrMapUsed;
static gPrMapDoor[PM_BAYS];
static bool:gPrMapFailed;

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
	// Плита 19377 имеет размер 10.50 х 9.63 х 0.172 м в горизонтальном положении.
	for (new row = 0; row < 4; row++)
	{
		new Float:y = -14.4 + 9.6 * float(row);
		for (new col = -2; col <= 2; col++)
		{
			new Float:x = float(col) * 10.5;
			new floorObj = PrMap_Item(19377, x, y, -0.086, 0.0, 90.0);
			new ceilObj = PrMap_Item(19377, x, y, 4.086, 0.0, 90.0);
			if (col == -2 && (row == 1 || row == 2))
				PrMap_Finish(floorObj, PM_TILE, 0xFFE0F0EE);
			else if (row == 0 || row == 3)
				PrMap_Finish(floorObj, PM_CONCRETE, 0xFF84949E);
			else
				PrMap_Finish(floorObj, PM_CONCRETE, 0xFFCFC5B0);
			PrMap_Finish(ceilObj, PM_PAINT, 0xFFDCE1DE);
		}
		PrMap_Finish(PrMap_Item(19377, -24.086, y, -1.25), PM_PLASTER, 0xFF9FB8BC);
		PrMap_Finish(PrMap_Item(19377, 24.086, y, -1.25), PM_BRICK, 0xFFE9CEB1);
	}
	for (new col = -2; col <= 2; col++)
	{
		new Float:x = float(col) * 9.6;
		PrMap_Finish(PrMap_Item(19377, x, -19.286, -1.25, 90.0), PM_PLASTER, 0xFF95AAB2);
		PrMap_Finish(PrMap_Item(19377, x, 19.286, -1.25, 90.0), PM_BRICK, 0xFFCEBAA8);
	}
}

static PrMap_Cells()
{
	for (new i = 0; i <= PM_BAYS; i++)
		PrMap_Finish(PrMap_Item(19464, -21.0 + 3.5 * float(i), 17.36, 1.45), PM_PLASTER, 0xFF9EADB0);

	for (new i = 0; i < PM_BAYS; i++)
	{
		new Float:x = PrMap_Bay(i);
		// Решётки по 1.76 м, фрамуга во всю ширину. Открытая створка уходит за потолок.
		PrMap_Item(19303, x - 0.875, 14.4, 1.24);
		gPrMapDoor[i] = PrMap_Item(19302, x + 0.875, 14.4, 5.5);
		PrMap_Item(19304, x, 14.4, 3.105);
		// Два яруса вдоль левой стены. Место перед выходом свободно для обоих игроков.
		PrMap_Item(1771, x - 0.935, 16.75, 0.635);
		PrMap_Item(1771, x - 0.935, 16.75, 1.925);
		PrMap_Item(2602, x + 1.22, 18.44, 0.52, 270.0);
	}
}

stock PrMap_Lock(bool:locked)
{
	if (!gPrMapUsed || gPrMapFailed) return 0;
	for (new i = 0; i < PM_BAYS; i++)
		SetObjectPos(gPrMapDoor[i], PR_X + PrMap_Bay(i) + 0.875, PR_Y + 14.4, PR_Z + (locked ? 1.24 : 5.5));
	return 1;
}

static PrMap_Partitions()
{
	// Крылья с боковыми проходами. Между поперечными стенами и фасадом
	// каждого крыла оставляем 3.6 м для переноски груза и встречного потока.
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		PrMap_Finish(PrMap_Item(19377, s * 19.2, 10.4, -1.25, 90.0), PM_BRICK, 0xFFCFC5B0);
		PrMap_Finish(PrMap_Item(19377, s * 19.2, -9.6, -1.25, 90.0), PM_PLASTER, 0xFFA8BBC2);
		for (new i = -1; i <= 1; i++)
		{
			new Float:y = 0.8 + float(i) * 4.8;
			PrMap_Finish(PrMap_Item(19464, s * 21.05, y, 1.45, 90.0), PM_PLASTER, 0xFFBECBC8);
			PrMap_Finish(PrMap_Item(19353, s * 14.4, 0.8 + float(i) * 5.8, 1.75), PM_PLASTER, 0xFF476879);
		}
	}
	// Вход в дежурную часть со двора, карцер без сквозного прохода.
	PrMap_Finish(PrMap_Item(19464, -11.45, -9.6, 1.45, 90.0), PM_PLASTER, 0xFF6D8892);
	PrMap_Finish(PrMap_Item(19377, -6.4, -14.4, -1.25), PM_PLASTER, 0xFF6D8892);
	PrMap_Finish(PrMap_Item(19464, -22.16, -14.4, 1.45, 90.0), PM_CONCRETE, 0xFF869094);
	PrMap_Finish(PrMap_Item(19464, -19.2, -17.36, 1.45), PM_CONCRETE, 0xFF869094);
	PrMap_Item(2603, -23.2, -16.8, 0.45);
	PrMap_Item(2602, -20.0, -18.64, 0.52, 180.0);

	// Гостевая комната изолирована от блока. Решётки вместо бьющегося стекла.
	PrMap_Finish(PrMap_Item(19464, 9.6, -17.36, 1.45), PM_PLASTER, 0xFF9BB2B5);
	PrMap_Finish(PrMap_Item(19464, 10.4, -14.4, 1.45, 90.0), PM_PLASTER, 0xFF9BB2B5);
	PrMap_Finish(PrMap_Item(19464, 21.6, -14.4, 1.45, 90.0), PM_PLASTER, 0xFF9BB2B5);
	for (new i = -1; i <= 1; i++)
		PrMap_Item(19303, 16.0 + float(i) * 1.76, -14.4, 1.24);
	PrMap_Finish(PrMap_Item(19377, 16.0, -14.4, 7.72, 90.0), PM_PAINT, 0xFF354D5B);
}

static PrMap_Reception()
{
	// Приёмная, шкафчики для вещей и доска распорядка.
	PrMap_Item(1569, -4.75, -19.12, 0.0);
	PrMap_Item(14782, 2.5, -18.74, 1.02, 180.0);
	PrMap_Item(2612, -1.8, -19.11, 1.65, 180.0);
	PrMap_Item(2604, 2.0, -14.3, 0.8);
	PrMap_Item(1714, 2.4, -15.47, 0.0, 180.0);
	PrMap_Item(1280, -5.86, -15.3, 0.4, 180.0);

	// Видеопост, архив и комната караула.
	PrMap_Item(2604, -14.6, -17.95, 0.8, 180.0);
	PrMap_Item(19786, -14.6, -19.11, 2.4, 180.0);
	PrMap_Item(14782, -19.7, -13.83, 1.02, 180.0);
	PrMap_Item(2611, -10.4, -9.8, 1.75);
	PrMap_Item(2605, -12.64, -11.08, 0.39);
	PrMap_Item(2356, -12.64, -10.17, 0.0);

	// Кабинет начальника. Проход шириной 2.5 м со стороны поста.
	PrMap_Finish(PrMap_Item(19464, -12.25, -17.32, 1.45), PM_PLASTER, 0xFF80999E);
	PrMap_Finish(PrMap_Item(19353, -10.61, -14.44, 1.75, 90.0), PM_PAINT, 0xFF354D5B);
	PrMap_Item(2008, -10.65, -16.64, 0.0);
	PrMap_Item(1714, -10.3, -17.75, 0.0, 180.0);
	for (new i = 0; i < 3; i++)
		PrMap_Item(2610, -8.5 + float(i) * 0.53, -18.74, 0.83, 180.0);
	PrMap_Item(1808, -18.74, -18.85, 0.0, 180.0);

	// Скамейки у входа посетителей, стол регистрации и дверь наружу.
	PrMap_Item(1280, 12.2, -18.65, 0.4, 270.0);
	PrMap_Item(1280, 16.0, -18.65, 0.4, 270.0);
	PrMap_Item(2008, 23.2, -16.1, 0.0, 270.0);
	PrMap_Item(1569, 20.25, -19.12, 0.0);
	PrMap_Item(1280, 22.0, -13.81, 0.4, 270.0);
}

static PrMap_West()
{
	// Линия приготовления пищи и зал столовой.
	PrMap_Item(2452, -23.2, 9.76, 0.0);
	PrMap_Item(2132, -21.46, 9.72, 0.0);
	PrMap_Item(2417, -19.37, 9.72, 0.0);
	PrMap_Item(2417, -18.37, 9.72, 0.0);
	PrMap_Item(2418, -17.37, 9.56, 0.0);
	PrMap_Item(1825, -22.48, 3.04, 0.0);
	PrMap_Item(1825, -17.54, 3.04, 0.0);
	PrMap_Item(1808, -23.55, 1.28, 0.0, 90.0);

	// Лавка жетонов со стороны двора.
	PrMap_Item(1973, -13.75, 2.22, 0.65, 90.0);
	PrMap_Item(2452, -13.74, 0.02, 0.0, 90.0);

	// Душевые кабины и лазарет.
	for (new i = 0; i < 3; i++)
		PrMap_Item(2517, -22.4, -3.2 + float(i) * 1.37, 0.0, 90.0);
	PrMap_Item(1280, -19.89, 0.14, 0.4, 90.0);
	PrMap_Item(1997, -22.87, -7.0, 0.0);
	PrMap_Item(1997, -21.68, -7.0, 0.0);
	PrMap_Item(1369, -18.68, -4.78, 0.6);
	PrMap_Item(2008, -17.9, -8.9, 0.0, 180.0);
	PrMap_Item(1808, -23.52, -4.68, 0.0);
}

static PrMap_East()
{
	// Прачечная, тележка для белья и упаковочный участок.
	for (new i = 0; i < 5; i++)
		PrMap_Item(1208, 18.6 + float(i) * 0.78, 9.88, 0.0);
	PrMap_Item(2146, 22.88, 7.9, 0.49);
	PrMap_Item(19922, 21.95, 4.68, 0.0);
	PrMap_Item(19921, 21.18, 4.42, 0.89);
	PrMap_Item(19815, 21.96, 5.45, 1.84);
	PrMap_Item(2912, 22.15, 4.64, 0.79);
	PrMap_Item(2912, 22.95, 4.64, 0.79);

	// Стеллажи разгрузки и склад мешков.
	PrMap_Item(925, 22.94, -1.6, 1.06, 90.0);
	PrMap_Item(944, 17.73, -2.96, 0.88);
	PrMap_Item(1685, 22.83, -8.37, 0.75);
	for (new i = 0; i < 3; i++)
	{
		new Float:x = 19.31 + float(i) * 1.18;
		PrMap_Item(2060, x, -5.11, 0.16);
		PrMap_Item(2060, x, -5.11, 0.47);
	}
}

static PrMap_Yard()
{
	// Спортивный уголок и площадка для прогулок.
	PrMap_Item(2627, -11.35, 8.08, 0.0);
	PrMap_Item(2627, -10.07, 8.08, 0.0);
	PrMap_Item(2628, -8.4, 8.08, 0.0);
	PrMap_Item(2630, -7.13, 8.08, 0.0);
	PrMap_Item(2631, -8.6, 5.25, 0.05);
	PrMap_Item(3496, 0.0, 8.95, -0.15, 180.0);
	PrMap_Item(1280, -12.98, 7.36, 0.4, 180.0);
	PrMap_Item(1280, -12.98, -4.36, 0.4, 180.0);

	// Наряды, выдача инвентаря, приёмка и грузовой двор.
	PrMap_Item(2612, 14.2, 1.04, 1.8, 270.0);
	PrMap_Item(19922, 7.98, 3.25, 0.0);
	PrMap_Item(19900, 9.97, 3.25, 0.0);
	PrMap_Item(2994, -7.46, -5.0, 0.5);
	PrMap_Item(1300, -7.46, -6.29, 0.37);
	PrMap_Item(944, 5.23, -8.07, 0.88);
	PrMap_Item(3577, 9.34, -7.36, 0.78);
	PrMap_Item(2994, 12.44, -8.25, 0.5, 90.0);

	// Дробление камня и крышка теххода заподлицо с полом.
	PrMap_Item(747, 12.8, 8.02, 0.0);
	PrMap_Item(807, 9.4, 7.04, 0.2);
	PrMap_Item(19843, 4.0, 10.0, -0.035);
	PrMap_Item(1282, 5.3, 10.6, 0.67, 25.0);

	// Освещение основных проходов и наблюдение с уровня потолка.
	for (new i = -2; i <= 2; i++)
		PrMap_Item(1893, float(i) * 8.0 - 0.5, 12.9, 3.94);
	PrMap_Item(1616, -7.65, -7.9, 4.0, 150.0);
	PrMap_Item(1616, -18.58, 11.1, 4.0, 195.0);
	PrMap_Item(1616, 18.58, 11.1, 4.0, 20.0);
}

// Периметр 80 на 56 м. Высоты взяты с рельефа пустыни в точках опоры.
// Две наружные точки расположены на площадке перед воротами, вне ограждения.
static PrMap_Outside()
{
	// Внутренний двор, жилой корпус, администрация, ангар снабжения и водонапорная башня.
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

	// Сетка с проволокой. С северной стороны два коротких замыкающих пролёта.
	PrMap_Add(8210, 160.0, 2386.35, 17.57);
	PrMap_Add(987, 120.16, 2386.2, 15.38);
	PrMap_Add(987, 187.85, 2386.2, 15.38);
	for (new side = -1; side <= 1; side += 2)
	{
		new Float:s = float(side);
		PrMap_Add(8210, 160.0 + s * 39.85, 2358.42, 17.8, side < 0 ? 270.0 : 90.0);
		PrMap_Add(3279, 160.0 + s * 34.52, 2381.02, 15.42, side < 0 ? 0.0 : 180.0);
		PrMap_Add(16327, 160.0 + s * 36.0, 2334.2, side < 0 ? 16.35 : 15.35, 180.0);
		for (new i; i < 3; i++)
		{
			new Float:x = 160.0 + s * (35.05 - 9.6 * float(i));
			PrMap_Finish(PrMap_Add(19377, x, 2330.5, 16.58, 90.0), PM_PLASTER, 0xFFAFBBB8);
		}
		PrMap_Finish(PrMap_Add(19464, 160.0 + s * 8.53, 2330.45, 18.42, 90.0), PM_PAINT, 0xFF354D5B);
		PrMap_Add(1290, 160.0 + s * 6.87, 2331.6, 21.87, 90.0);
		PrMap_Add(19121, 160.0 + s * 4.1, 2324.5, 17.81);
	}

	// Подход с юга переходит в грунт без ступени. Верх плиты 17.25 м.
	for (new i = -1; i <= 1; i++)
		PrMap_Finish(PrMap_Add(19377, 160.0 + 10.5 * float(i), 2325.78, 17.164, 0.0, 90.0), PM_CONCRETE, 0xFFA5A5A1);
	PrMap_Add(19912, 165.75, 2330.3, 19.05);
	PrMap_Add(967, 166.52, 2328.91, 17.25, 180.0);
	PrMap_Add(1616, 154.0, 2330.21, 20.86, 230.0);
	new sign = PrMap_Add(19482, 160.0, 2330.07, 20.26, 270.0);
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
		while (gPrMapUsed > 0) DestroyObject(gPrMapObj[--gPrMapUsed]);
		for (new i; i < PM_BAYS; i++) gPrMapDoor[i] = INVALID_OBJECT_ID;
		return false;
	}
	printf("[Prison] Bone County: %d objects, %d double cells per block", gPrMapUsed, PM_BAYS);
	return true;
}
