// Тюремные наряды. В БД попадает только сданная работа (Pen_Reward).
// Одна смена состоит из отдельных заданий и продолжается до /pwork.
#define PW_RADIUS       (1.65)
#define PW_CARRY_SLOT   (7)
#define PW_PROMPT_MS    (60000)

enum E_PW_JOB
{
	pwSpot, pwTarget, pwSeconds, pwName[26], pwParcel[28], pwModel,
	pwLib[16], pwAnim[24]
}
static const gPWJobs[][E_PW_JOB] =
{
	{ PM_CLEAN,    PM_DELIVERY, 5, "Уборка двора",     "пакет с мусором",   1264, "POOR",      "WINWASH_Start" },
	{ PM_LAUNDRY,  PM_SHOWER,   3, "Прачечная",        "чистое бельё",      1220, "INT_HOUSE", "wash_up" },
	{ PM_KITCHEN,  PM_CANTEEN,  6, "Кухня",            "готовые порции",    1355, "BD_FIRE",   "wash_up" },
	{ PM_CRATE,    PM_DELIVERY, 5, "Сборка ящиков",    "готовый ящик",      2912, "BOMBER",    "BOM_Plant_Loop" },
	{ PM_QUARRY,   PM_DELIVERY, 5, "Добыча камня",     "ящик с камнем",     1221, "BASEBALL",  "Bat_4" },
	{ PM_CARGO,    PM_DELIVERY, 5, "Разгрузка",        "груз с накладной",  1220, "CARRY",     "putdwn" },
	{ PM_SACK,     PM_DELIVERY, 5, "Фасовка в мешки",  "мешок с крупой",    1264, "MISC",      "pickup_box" }
};

// По два задания на участок. Сервер каждый раз меняет порядок вариантов.
enum E_PW_TEST
{
	pwTitle[62], pwCorrect[32], pwOther[32], pwLast[32]
}
static const gPWTests[][E_PW_TEST] =
{
	{ "Во дворе осколки. Чем их собрать?",         "Совком и щёткой",      "Голыми руками",    "Шваброй" },
	{ "На полу масло. Что нанести первым?",        "Песок",                "Воду",             "Воск" },
	{ "Белые простыни. Что стирать вместе?",       "Белые наволочки",      "Красные носки",    "Синие брюки" },
	{ "После полоскания бельё мокрое. Что дальше?", "Отжим",                "Глажка",           "Замачивание" },
	{ "На 8 порций по 2 яйца. Сколько взять?",     "16 яиц",               "12 яиц",           "18 яиц" },
	{ "На 4 стола по 6 порций. Сколько подать?",   "24 порции",            "20 порций",        "28 порций" },
	{ "У ящика разошёлся угол. Чем укрепить?",     "Металлической скобой", "Бумажной лентой",  "Мелом" },
	{ "3 ящика по 4 планки. Сколько отпилить?",    "12 планок",            "9 планок",         "16 планок" },
	{ "Чем отделить камень по линии раскола?",     "Клином",               "Совком",           "Рубанком" },
	{ "Какую породу отложить для щебня?",          "Гранит",               "Глину",            "Торф" },
	{ "Накладная Б-17. Какой груз снять?",         "Б-17",                 "В-17",             "Б-71" },
	{ "Накладная А-42. Какой груз снять?",         "А-42",                 "А-24",             "Д-42" },
	{ "45 кг поровну в 3 мешка. Сколько в одном?", "15 кг",                "12 кг",            "18 кг" },
	{ "В мешке 16 кг из 25. Сколько досыпать?",    "9 кг",                 "11 кг",            "7 кг" }
};

enum { PW_IDLE, PW_MENU, PW_SHOP, PW_SEEK, PW_TASK, PW_WORK, PW_DROP }
enum E_PW_DATA
{
	pwPhase, pwOwner, pwWorld, pwJob, pwAnswer, pwSince, bool:pwCarrying
}
static gPW[MAX_PLAYERS][E_PW_DATA];

stock bool:PrWork_Active(playerid)
{
	return gPW[playerid][pwPhase] >= PW_SEEK;
}

static bool:PW_Allowed(playerid)
{
	return Pen_CanWork(playerid) && GetPlayerState(playerid) == PLAYER_STATE_ONFOOT
		&& GetPlayerSpecialAction(playerid) != SPECIAL_ACTION_CUFFED;
}

static bool:PW_Valid(playerid)
{
	return gPW[playerid][pwOwner] == Player[playerid][pDbId]
		&& gPW[playerid][pwWorld] == GetPlayerVirtualWorld(playerid) && PW_Allowed(playerid);
}

static PW_Begin(playerid, phase)
{
	gPW[playerid][pwOwner] = Player[playerid][pDbId];
	gPW[playerid][pwWorld] = GetPlayerVirtualWorld(playerid);
	gPW[playerid][pwPhase] = phase;
	gPW[playerid][pwSince] = GetTickCount();
}

static PW_Spot(playerid)
{
	new job = gPW[playerid][pwJob];
	return (gPW[playerid][pwPhase] == PW_DROP) ? gPWJobs[job][pwTarget] : gPWJobs[job][pwSpot];
}

static bool:PW_OwnMarker(playerid)
{
	new phase = gPW[playerid][pwPhase];
	if (phase != PW_SEEK && phase != PW_DROP) return false;
	new Float:x, Float:y, Float:z, Float:r, Float:tx, Float:ty, Float:tz;
	if (!IsPlayerCheckpointActive(playerid) || !GetPlayerCheckpoint(playerid, x, y, z, r)) return false;
	PrMap_Point(PW_Spot(playerid), tx, ty, tz);
	return floatabs(x-tx) < 0.02 && floatabs(y-ty) < 0.02 && floatabs(z-tz) < 0.02 && floatabs(r-PW_RADIUS) < 0.02;
}

stock PrWork_Stop(playerid)
{
	if (gPW[playerid][pwPhase] == PW_IDLE) return;
	if (IsPlayerConnected(playerid))
	{
		if (PW_OwnMarker(playerid)) DisablePlayerCheckpoint(playerid);
		new dialogid = GetPlayerDialogID(playerid);
		if (dialogid == DIALOG_PW_MENU || dialogid == DIALOG_PW_TASK || dialogid == DIALOG_PW_SHOP)
			HidePlayerDialog(playerid);

		new model;
		if (gPW[playerid][pwCarrying] && GetPlayerAttachedObject(playerid, PW_CARRY_SLOT, model)
			&& model == gPWJobs[gPW[playerid][pwJob]][pwModel])
		{
			RemovePlayerAttachedObject(playerid, PW_CARRY_SLOT);
			if (GetPlayerSpecialAction(playerid) == SPECIAL_ACTION_CARRY)
				SetPlayerSpecialAction(playerid, SPECIAL_ACTION_NONE);
		}
	}
	gPW[playerid][pwCarrying] = false;
	gPW[playerid][pwPhase] = PW_IDLE;
}

static bool:PW_Mark(playerid, phase)
{
	new Float:x, Float:y, Float:z;
	PW_Begin(playerid, phase);
	PrMap_Point(PW_Spot(playerid), x, y, z);
	DisablePlayerCheckpoint(playerid);
	if (SetPlayerCheckpoint(playerid, x, y, z, PW_RADIUS)) return true;
	PrWork_Stop(playerid);
	SendClientMessage(playerid, COLOR_GREY, "Не удалось поставить метку. Выбери работу заново через /pwork.");
	return false;
}

stock bool:PrWork_Menu(playerid)
{
	if (PrWork_Active(playerid))
	{
		PrWork_Stop(playerid);
		SendClientMessage(playerid, COLOR_GREY, "Смена завершена. Все сданные задания сохранены.");
		return true;
	}
	if (!PW_Allowed(playerid))
	{
		SendClientMessage(playerid, COLOR_GREY, "Сейчас выйти на работу нельзя.");
		return true;
	}
	new lines[384], row[64];
	for (new i = 0; i < sizeof gPWJobs; i++)
	{
		format(row, sizeof row, "%s\t%s\n", gPWJobs[i][pwName], gPWJobs[i][pwParcel]);
		strcat(lines, row);
	}
	PW_Begin(playerid, PW_MENU);
	ShowPlayerDialog(playerid, DIALOG_PW_MENU, DIALOG_STYLE_TABLIST, "Выбор работы | /pwork завершает смену", "%s", "Начать", "Закрыть", lines);
	return true;
}

stock bool:PrShop_Menu(playerid)
{
	if (!PW_Allowed(playerid) || !PrMap_Near(playerid, PM_SHOP)) return false;
	if (PrWork_Active(playerid))
	{
		SendClientMessage(playerid, COLOR_GREY, "Перед покупкой заверши смену через /pwork.");
		return true;
	}
	new title[64];
	format(title, sizeof title, "Тюремная лавка | Жетоны %d | Сытость %d%%", Pen_Tokens(playerid), Needs_GetHunger(playerid));
	PW_Begin(playerid, PW_SHOP);
	ShowPlayerDialog(playerid, DIALOG_PW_SHOP, DIALOG_STYLE_TABLIST, title,
		"Хлеб (+20 сытости)\t1 жетон\nГорячий обед (+50 сытости)\t2 жетона\nРабочий пропуск для побега\t3 жетона", "Купить", "Закрыть");
	return true;
}

static PW_Buy(playerid, item)
{
	if (item < 0 || item > 2 || !PrMap_Near(playerid, PM_SHOP)) return;
	if (item == 2 && (Pen_Items(playerid) & 1))
	{
		SendClientMessage(playerid, COLOR_GREY, "Рабочий пропуск уже есть.");
		return;
	}
	if (item != 2 && Needs_GetHunger(playerid) >= 100)
	{
		SendClientMessage(playerid, COLOR_GREY, "Ты уже сыт. Жетоны остались у тебя.");
		return;
	}
	if (!Pen_Spend(playerid, item + 1, item == 2))
	{
		SendClientMessage(playerid, COLOR_GREY, "Покупка не прошла. Проверь баланс жетонов.");
		return;
	}
	if (item == 2)
	{
		SendClientMessage(playerid, COLOR_GREEN, "Ты получил рабочий пропуск. Он подходит для обоих маршрутов побега.");
		return;
	}
	Needs_Feed(playerid, (item == 0) ? 20 : 50);
	ApplyAnimation(playerid, "FOOD", "EAT_Burger", 4.1, false, false, false, false, 0);
	SendClientMessage(playerid, COLOR_GREEN, "Сытость %d%%. Осталось жетонов %d.", Needs_GetHunger(playerid), Pen_Tokens(playerid));
}

static PW_Start(playerid, job)
{
	gPW[playerid][pwJob] = job;
	if (!PW_Mark(playerid, PW_SEEK)) return;
	SendClientMessage(playerid, COLOR_YELLOW, "[%s] Иди на красную метку. Чтобы закончить смену, введи /pwork.", gPWJobs[job][pwName]);
}

static PW_Options(test, answer, lines[], size)
{
	switch (answer)
	{
		case 0: format(lines, size, "%s\n%s\n%s", gPWTests[test][pwCorrect], gPWTests[test][pwOther], gPWTests[test][pwLast]);
		case 1: format(lines, size, "%s\n%s\n%s", gPWTests[test][pwLast], gPWTests[test][pwCorrect], gPWTests[test][pwOther]);
		case 2: format(lines, size, "%s\n%s\n%s", gPWTests[test][pwOther], gPWTests[test][pwLast], gPWTests[test][pwCorrect]);
	}
}

static PW_Ask(playerid)
{
	new test = gPW[playerid][pwJob] * 2 + random(2);
	new answer = random(3), lines[104];
	PW_Options(test, answer, lines, sizeof lines);
	gPW[playerid][pwAnswer] = answer;
	PW_Begin(playerid, PW_TASK);
	ShowPlayerDialog(playerid, DIALOG_PW_TASK, DIALOG_STYLE_LIST, gPWTests[test][pwTitle], "%s", "Выбрать", "Уйти", lines);
}

stock bool:PrWork_Dialog(playerid, dialogid, response, listitem, const inputtext[])
{
	#pragma unused inputtext
	new phase;
	switch (dialogid)
	{
		case DIALOG_PW_MENU: phase = PW_MENU;
		case DIALOG_PW_TASK: phase = PW_TASK;
		case DIALOG_PW_SHOP: phase = PW_SHOP;
		default: return false;
	}
	if (phase != gPW[playerid][pwPhase]) return true;
	if (!response || !PW_Valid(playerid) || GetTickCount() - gPW[playerid][pwSince] >= PW_PROMPT_MS)
	{
		PrWork_Stop(playerid);
		return true;
	}

	if (phase == PW_MENU)
	{
		gPW[playerid][pwPhase] = PW_IDLE;
		if (listitem >= 0 && listitem < sizeof gPWJobs)
		{
			ApplyAnimation(playerid, gPWJobs[listitem][pwLib], "null", 4.1, false, false, false, false, 0);
			PW_Start(playerid, listitem);
		}
		return true;
	}
	if (phase == PW_SHOP)
	{
		gPW[playerid][pwPhase] = PW_IDLE;
		PW_Buy(playerid, listitem);
		return true;
	}
	new job = gPW[playerid][pwJob];
	if (!PrMap_Near(playerid, gPWJobs[job][pwSpot]) || IsPlayerCheckpointActive(playerid)
		|| listitem < 0 || listitem > 2)
	{
		PrWork_Stop(playerid);
		return true;
	}
	if (listitem != gPW[playerid][pwAnswer])
	{
		SendClientMessage(playerid, COLOR_GREY, "Ошибка. Проверь задание ещё раз.");
		PW_Ask(playerid);
		return true;
	}

	PW_Begin(playerid, PW_WORK);
	new seconds = gPWJobs[job][pwSeconds];
	ApplyAnimation(playerid, gPWJobs[job][pwLib], gPWJobs[job][pwAnim], 4.1, true, false, false, false, seconds * 1000, SYNC_ALL);
	SendClientMessage(playerid, COLOR_YELLOW, "[%s] Оставайся на рабочем месте %d сек.", gPWJobs[job][pwName], seconds);
	return true;
}

static PW_Pack(playerid)
{
	new job = gPW[playerid][pwJob];
	if (!PW_Mark(playerid, PW_DROP)) return;
	if (GetPlayerSpecialAction(playerid) == SPECIAL_ACTION_NONE && !IsPlayerAttachedObjectSlotUsed(playerid, PW_CARRY_SLOT)
		&& SetPlayerAttachedObject(playerid, PW_CARRY_SLOT, gPWJobs[job][pwModel], 1, 0.11, 0.36, 0.0, 0.0, 90.0, 0.0, 0.6, 0.6, 0.6))
	{
		if (SetPlayerSpecialAction(playerid, SPECIAL_ACTION_CARRY))
			gPW[playerid][pwCarrying] = true;
		else
			RemovePlayerAttachedObject(playerid, PW_CARRY_SLOT);
	}
	switch (gPWJobs[job][pwTarget])
	{
		case PM_SHOWER: SendClientMessage(playerid, COLOR_YELLOW, "Отнеси чистое бельё в душевую на западе. Ищи красную метку.");
		case PM_CANTEEN: SendClientMessage(playerid, COLOR_YELLOW, "Отнеси готовые порции в соседнюю столовую на красную метку.");
		default: SendClientMessage(playerid, COLOR_YELLOW, "Отнеси %s на приёмку на юго-востоке двора. Ищи красную метку.", gPWJobs[job][pwParcel]);
	}
}

static bool:PW_DropDue(playerid, now)
{
	return gPW[playerid][pwPhase] == PW_DROP && now - gPW[playerid][pwSince] >= 1200;
}

stock bool:PrWork_Checkpoint(playerid)
{
	if (!PW_OwnMarker(playerid)) return false;
	if (!PW_Valid(playerid))
	{
		PrWork_Stop(playerid);
		return true;
	}
	if (!PrMap_Near(playerid, PW_Spot(playerid), PW_RADIUS)) return true;

	if (gPW[playerid][pwPhase] == PW_SEEK)
	{
		new window = GetPlayerDialogID(playerid);
		if (window != -1 && !Hud_IsDialog(window)) return true;
		DisablePlayerCheckpoint(playerid);
		PW_Ask(playerid);
		return true;
	}
	// Снимаем признак сдачи до начисления. Повторный вход не оплатит тот же груз.
	if (!PW_DropDue(playerid, GetTickCount())) return true;
	new job = gPW[playerid][pwJob];
	PrWork_Stop(playerid);
	if (!Pen_Reward(playerid)) return true;
	if (Pen_Remaining(playerid)==0 && Pen_Done(playerid)>=Pen_Quota(playerid)) return true;
	if (PW_Valid(playerid) && !IsPlayerCheckpointActive(playerid))
		PW_Start(playerid, job);
	return true;
}

stock PrWork_Tick(playerid)
{
	new phase = gPW[playerid][pwPhase];
	if (phase == PW_IDLE) return;
	if (!PW_Valid(playerid))
	{
		PrWork_Stop(playerid);
		return;
	}

	new elapsed = GetTickCount() - gPW[playerid][pwSince];
	if (phase == PW_MENU || phase == PW_SHOP || phase == PW_TASK)
	{
		if (elapsed >= PW_PROMPT_MS || (phase == PW_SHOP && !PrMap_Near(playerid, PM_SHOP)))
		{
			PrWork_Stop(playerid);
			return;
		}
		if (phase != PW_TASK) return;
	}

	if (phase == PW_TASK || phase == PW_WORK)
	{
		new job = gPW[playerid][pwJob];
		if (IsPlayerCheckpointActive(playerid) || !PrMap_Near(playerid, gPWJobs[job][pwSpot]))
		{
			PrWork_Stop(playerid);
			SendClientMessage(playerid, COLOR_GREY, "Работа прервана. Чтобы начать снова, введи /pwork.");
			return;
		}
		if (phase == PW_WORK && elapsed >= 1000 * gPWJobs[job][pwSeconds]) PW_Pack(playerid);
		return;
	}

	// Резервный вход, когда игрок уже внутри нового чекпоинта или закрыл другое окно.
	if (!PrWork_Checkpoint(playerid))
	{
		PrWork_Stop(playerid);
		SendClientMessage(playerid, COLOR_GREY, "Метка работы сменилась. Выбери работу заново через /pwork.");
	}
}
