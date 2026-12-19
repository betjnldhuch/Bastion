// =====================================================================
//  help.inc — /help: разделы со всеми командами сервера.
//
//  Окно со списком разделов (листается колесиком), в разделе — список
//  «команда — что делает». Пока видны все разделы, в том числе админские.
//  Новая команда — строчка в gHelp ниже: { раздел, "команда", "что делает" }.
//  Первая строка списка — поиск по всем командам (/help [слово]).
// =====================================================================

#define HELP_PAGE_LINES     10

static gHelpTopic[MAX_PLAYERS], gHelpPage[MAX_PLAYERS], gHelpPages[MAX_PLAYERS];

enum
{
	HT_KEYS,
	HT_GENERAL,
	HT_CHAT,
	HT_BAG,
	HT_GPS,
	HT_JOBS,
	HT_CARS,
	HT_FUEL,
	HT_GARAGE,
	HT_HOUSE,
	HT_MONEY,
	HT_BIZ,
	HT_PHONE,
	HT_FACTION,
	HT_LEADER,
	HT_POLICE,
	HT_EMS,
	HT_GANGS,
	HT_FAMILY,
	HT_DRUGS,
	HT_LIFE,
	HT_PRISON,
	HT_ADMIN1,
	HT_ADMIN2,
	HT_ADMIN3,
	HT_ADMIN4,
	HT_ADMIN5,
	HT_ADMIN6,
	HT_ADMIN7,
	HT_DEV,
	HT_COUNT
}

static const gHelpTopics[HT_COUNT][] =
{
	"Кнопки",
	"Общее",
	"Чат и RP",
	"Сумка, еда, одежда",
	"GPS",
	"Работа",
	"Транспорт и права",
	"Топливо",
	"СТО и штрафстоянка",
	"Дом и аренда",
	"Деньги, банк, налоги",
	"Бизнес и магазины",
	"Телефон",
	"Фракции: все",
	"Фракции: лидерам",
	"Полиция LSPD",
	"Больница EMS",
	"Банды и районы",
	"Семьи",
	"Наркотики",
	"Казино, лотерея, больница, свадьба",
	"Тюрьма",
	"Админ 1 — хелпер",
	"Админ 2 — модератор",
	"Админ 3 — администратор",
	"Админ 4 — ст. администратор",
	"Админ 5 — куратор",
	"Админ 6 — зам. гл. администратора",
	"Админ 7 — гл. администратор",
	"Разработка: точки, маппинг, маркеры"
};

enum E_HELP
{
	hpTopic,
	hpCmd[36],
	hpDesc[96]
}

static const gHelp[][E_HELP] =
{
	// --- Кнопки
	{ HT_KEYS, "ALT", "действие рядом: дом, банкомат, магазин, работа, вход, вещь на земле; иначе меню игрока" },
	{ HT_KEYS, "Y", "принять предложение, ответить на звонок; иначе открыть сумку" },
	{ HT_KEYS, "N", "отказаться, сбросить звонок" },
	{ HT_KEYS, "2 (в машине)", "завести / заглушить двигатель" },
	{ HT_KEYS, "H (в машине)", "на АЗС — заправка, на СТО — меню СТО, иначе шлагбаум / ворота" },
	{ HT_KEYS, "ESC", "закрыть окно сумки на экране" },

	// --- Общее
	{ HT_GENERAL, "/help", "эта справка" },
	{ HT_GENERAL, "/quest", "задания новичка «Первые шаги» с наградами" },
	{ HT_GENERAL, "/daily", "ежедневные задания: награды, бонус за серию дней" },
	{ HT_GENERAL, "/season", "сезонный пропуск: уровни и награды сезона, премиум за монеты" },
	{ HT_GENERAL, "/lawyer", "лицензия адвоката и статистика дел" },
	{ HT_GENERAL, "/free [id] [гонорар]", "гонорар за защиту при любом исходе, залог при освобождении" },
	{ HT_GENERAL, "/appeal [текст]", "заключённому: подать апелляцию в суд" },
	{ HT_GENERAL, "/cases", "судье: открытые дела и решения" },
	{ HT_GENERAL, "/auction", "аукцион домов: список торгов, /auction [цена] — выставить свой дом" },
	{ HT_GENERAL, "/bid [№ дома] [сумма]", "ставка на аукционе домов" },
	{ HT_GENERAL, "/stats", "твоя статистика: уровень, деньги, VIP, работа, дом, машина" },
	{ HT_GENERAL, "/q", "отключиться от сервера (также .й)" },
	{ HT_GENERAL, "/time", "время на сервере" },
	{ HT_GENERAL, "/bot", "привязать аккаунт к ботам ВКонтакте и Telegram" },
	{ HT_GENERAL, "/aid [id]", "поднять раненого аптечкой из сумки" },
	{ HT_GENERAL, "/dead", "раненым: сдаться и уехать в больницу" },
	{ HT_GENERAL, "/carry [id]", "понести раненого (он соглашается на Y)" },
	{ HT_GENERAL, "/fps", "твой FPS" },
	{ HT_GENERAL, "/skills", "выписка из тира (берут в тире): навыки в %, /skills [id] — показать" },
	{ HT_GENERAL, "/hud", "спрятать / показать панель статуса на экране" },
	{ HT_GENERAL, "/report [текст]", "вопрос или жалоба администрации" },
	{ HT_GENERAL, "/rules", "правила сервера и сроки наказаний" },
	{ HT_GENERAL, "/history", "твоя история наказаний" },
	{ HT_GENERAL, "/mp", "попасть на мероприятие администрации / выйти с него" },
	{ HT_GENERAL, "/admins", "администрация онлайн" },
	{ HT_GENERAL, "/accept", "принять предложение (то же, что Y)" },
	{ HT_GENERAL, "/deny", "отказаться от предложения (то же, что N)" },
	{ HT_GENERAL, "/enter, /exit", "войти в здание / выйти (то же, что ALT у двери)" },

	// --- Чат
	{ HT_CHAT, "текст в чат", "тебя слышат игроки рядом" },
	{ HT_CHAT, "/me [действие]", "действие от третьего лица" },
	{ HT_CHAT, "/do [описание]", "описание обстановки" },
	{ HT_CHAT, "/try [действие]", "попытка: удачно или нет" },
	{ HT_CHAT, "/s [текст]", "крик, слышно дальше" },
	{ HT_CHAT, "/b [текст]", "OOC-чат рядом (не по роли)" },
	{ HT_CHAT, "/pm [id] [текст]", "личное сообщение" },

	// --- Сумка
	{ HT_BAG, "/inv, /i, Y", "сумка на экране: клик по вещи — использовать, передать, выбросить" },
	{ HT_BAG, "/invlist", "сумка списком" },
	{ HT_BAG, "Документы", "паспорт, медкарта, лицензии в сумке: открыть или показать игроку" },
	{ HT_BAG, "/passport, /showpass [id]", "свой паспорт / показать паспорт игроку рядом" },
	{ HT_BAG, "/showmedcard, /showlic [id]", "показать медкарту / лицензии игроку рядом" },
	{ HT_BAG, "Домкрат", "из сумки рядом с машиной: поставить на колёса, сменить пробитые шины (24/7)" },
	{ HT_BAG, "/pickup, ALT", "поднять вещь с земли" },
	{ HT_BAG, "/hunger", "сытость; поесть — в баре или едой из 24/7" },
	{ HT_BAG, "/buy", "купить товар в магазине (то же, что ALT у кассы)" },

	// --- GPS
	{ HT_GPS, "/gps", "навигатор: места по разделам, моя машина, мой дом; метка на карте и радаре" },

	// --- Работа
	{ HT_JOBS, "/getjob", "устроиться (у значка работы)" },
	{ HT_JOBS, "/port", "Показать склад порта на GPS" },
	{ HT_JOBS, "/jobinvite [ID]", "Пригласить грузчика в парный рейс у склада" },
	{ HT_JOBS, "/jobinvite yes", "Принять приглашение на погрузку" },
	{ HT_JOBS, "/jobinvite no", "Отклонить или отозвать приглашение" },
	{ HT_JOBS, "/work", "начать / закончить смену" },
	{ HT_JOBS, "/quitjob", "уволиться" },
	{ HT_JOBS, "/jobstat", "уровни всех профессий: стаж, надбавка" },
	{ HT_JOBS, "/taxi", "вызвать такси" },
	{ HT_JOBS, "/gotaxi [id]", "таксисту: принять вызов" },
	{ HT_JOBS, "/mechanic", "водителю: вызвать механика на 3 минуты" },
	{ HT_JOBS, "/gomech [id]", "механику: принять вызов за рулём эвакуатора" },
	{ HT_JOBS, "/cancelmech", "снять вызов техпомощи" },
	{ HT_JOBS, "/repair [id]", "механику: предложить ремонт" },
	{ HT_JOBS, "/refill [id]", "механику: предложить бензин" },

	// --- Транспорт
	{ HT_CARS, "/engine", "двигатель (то же, что 2)" },
	{ HT_CARS, "/buycar", "купить машину в автосалоне" },
	{ HT_CARS, "/sellcar", "продать свою машину в автосалоне" },
	{ HT_CARS, "/automarket [off]", "Авторынок, продажа за рулём, покупка пешком, off снимает объявление" },
	{ HT_CARS, "/park", "поставить машину на парковку здесь" },
	{ HT_CARS, "/lock", "закрыть / открыть машину или дом" },
	{ HT_CARS, "/exam", "автошкола: сдать на права и лицензии" },
	{ HT_CARS, "/licenses", "мои лицензии" },
	{ HT_CARS, "/showlic [id]", "показать лицензии игроку" },

	// --- Топливо
	{ HT_FUEL, "/fill", "заправиться на АЗС (то же, что H)" },
	{ HT_FUEL, "/fuel", "сколько бензина в баке" },
	{ HT_FUEL, "/canister", "залить канистру в машину рядом" },
	{ HT_FUEL, "/speedo", "показать / спрятать спидометр" },

	// --- СТО
	{ HT_GARAGE, "/garage", "Личный гараж, GPS, вход, выход и парковка у ворот" },
	{ HT_GARAGE, "/sto", "GPS до ближайшей автомастерской" },
	{ HT_GARAGE, "/impoundgps", "GPS до ближайшей штрафстоянки" },
	{ HT_GARAGE, "/tune", "меню СТО: ремонт, покраска, нитро, гидравлика, диски (то же, что H)" },
	{ HT_GARAGE, "/unimpound", "забрать машину со штрафстоянки (заплатить штраф)" },

	// --- Дом
	{ HT_HOUSE, "/setspawn", "выбрать, где появляться: вокзал, дом или база фракции" },
	{ HT_HOUSE, "/rec", "перезайти на сервер, не закрывая игру" },
	{ HT_HOUSE, "/buyhouse", "купить дом" },
	{ HT_HOUSE, "/sellhouse", "продать дом" },
	{ HT_HOUSE, "/house", "меню дома: счёт, аренда; шкаф и сейф — ALT у шкафа" },
	{ HT_HOUSE, "/makestorage", "поставить шкаф с сейфом там, где стоишь" },
	{ HT_HOUSE, "/housepay", "оплатить налог на дом" },
	{ HT_HOUSE, "/rent", "снять комнату в доме" },
	{ HT_HOUSE, "/unrent", "съехать" },
	{ HT_HOUSE, "/setrent [сумма]", "владельцу: сдавать комнаты (0 — не сдавать)" },
	{ HT_HOUSE, "/tenants", "владельцу: список жильцов" },
	{ HT_HOUSE, "/evict [id]", "владельцу: выселить жильца" },
	{ HT_HOUSE, "/evictall", "владельцу: выселить всех" },
	{ HT_HOUSE, "/unrentmoped", "сдать арендованный мопед (взять: ALT у точки проката)" },

	// --- Деньги
	{ HT_MONEY, "/bank, /atm", "банкомат: счёт, снять, положить, перевод, история" },
	{ HT_MONEY, "/pay [id] [сумма]", "передать деньги игроку рядом" },
	{ HT_MONEY, "/taxes", "налоги и казна штата" },
	{ HT_MONEY, "/market", "рынок: где дефицит товаров и какие цены" },
	{ HT_MONEY, "/contracts", "поставки: кому нужен товар с заводов, GPS" },
	{ HT_MONEY, "/debts", "мои долги штату: налоги и штрафы (оплата в банкомате)" },

	// --- Бизнес
	{ HT_BIZ, "/buybiz", "купить бизнес" },
	{ HT_BIZ, "/sellbiz", "продать бизнес" },
	{ HT_BIZ, "/bizinfo", "информация о бизнесе" },
	{ HT_BIZ, "/rob", "ограбить 24/7 или бар (оружие в руках, 2+ уровень)" },
	{ HT_BIZ, "/showbiz [id]", "показать финансовую выписку бизнеса игроку рядом" },
	{ HT_BIZ, "/sell [id]", "продавец: продать товар покупателю рядом" },
	{ HT_BIZ, "/bizquit", "уволиться из бизнеса" },
	{ HT_BIZ, "/topbiz", "топ бизнесов за неделю" },
	{ HT_BIZ, "/checkbiz [код]", "проверить, что выписка настоящая" },
	{ HT_BIZ, "/bizcash", "забрать деньги из кассы" },
	{ HT_BIZ, "/bizlock", "закрыть / открыть вход в свой бизнес" },

	// --- Телефон
	{ HT_PHONE, "/number", "мой номер" },
	{ HT_PHONE, "/phone или N", "телефон с приложениями" },
	{ HT_PHONE, "/call [номер]", "позвонить" },
	{ HT_PHONE, "/p", "ответить на звонок (то же, что Y)" },
	{ HT_PHONE, "/h", "положить трубку (то же, что N)" },
	{ HT_PHONE, "/sms [номер] [текст]", "SMS" },
	{ HT_PHONE, "/911 [что и где]", "вызвать полицию и скорую" },
	{ HT_PHONE, "/ad [текст]", "объявление всем" },

	// --- Фракции
	{ HT_FACTION, "/fhelp", "краткая справка по фракциям" },
	{ HT_FACTION, "/f [текст]", "рация фракции" },
	{ HT_FACTION, "/fr, /faction", "окно фракции: информация, состав, ранги, общак, склад" },
	{ HT_FACTION, "/members", "участники онлайн (фракции, а без неё — семьи)" },
	{ HT_FACTION, "/black /unblack /blacklist", "чёрный список организации: на срок или навсегда" },
	{ HT_FACTION, "/duty", "начать / закончить смену (в раздевалке)" },
	{ HT_FACTION, "/fleave", "уйти из фракции" },
	{ HT_FACTION, "/fbank", "общак (на базе)" },
	{ HT_FACTION, "/fstorage, /fsklad", "склад: оружие, бронежилет, аптечка (на базе)" },
	{ HT_FACTION, "/unload (или H за рулём)", "разгрузить ящики на складе организации или товар у бизнеса" },
	{ HT_FACTION, "/sabotage", "поджечь склад чужого завода (лидер и заместитель)" },
	{ HT_FACTION, "/fires", "пожары: где горит, GPS (пожарные тушат огнетушителем и машиной)" },
	{ HT_FACTION, "/firecheck", "пожарная проверка бизнеса: нет сигнализации — штраф" },
	{ HT_FACTION, "/d [текст]", "общий чат госструктур (департамент)" },
	{ HT_FACTION, "/gd [текст]", "общий чат банд" },
	{ HT_FACTION, "ALT на заводе", "сырьё, станок, склад ящиков; ящик кладут в грузовик сзади" },
	{ HT_FACTION, "ALT на складе организации", "положить материалы из сумки" },
	{ HT_FACTION, "ALT на складе армии", "банды: красть материалы, пока стоишь на маркере" },
	{ HT_FACTION, "ALT на маркере завода", "захват (ранг 7+); свой завод: передать или закрыть (ранг 9+)" },
	{ HT_FACTION, "/mats", "сколько материалов в сумке; оружие из них: сумка, использовать" },
	{ HT_FACTION, "/dropcrate", "бросить ящик, который несёшь" },
	{ HT_FACTION, "/bm", "чёрный рынок: оружие, наркотики, продать материалы (у торговца)" },
	{ HT_FACTION, "/gov [текст]", "правительство: объявление всем (ранг 5+); лидер меняет налоги /settax" },
	{ HT_FACTION, "/duty civ", "ФБР: смена в штатском — своя одежда, все команды работают" },
	{ HT_FACTION, "/offices [№]", "закрытые и тайные входы своей фракции, метка GPS" },
	{ HT_FACTION, "/disguise [скин]", "ФБР: маскировка в гражданское (на смене)" },
	{ HT_FACTION, "/tap [номер], /untap", "ФБР: прослушка телефона (ранг 3+)" },
	{ HT_FACTION, "/tapf [фракция]", "ФБР: прослушка рации организации, у банд и /gd (ранг 3+)" },
	{ HT_FACTION, "/fdisguise [фракция] [ранг]", "ФБР: маскировка в форму организации (на смене)" },
	{ HT_FACTION, "/track [id]", "ФБР: метка человека на карте (ранг 2+)" },
	{ HT_FACTION, "/dossier [id]", "ФБР: досье на человека" },

	// --- Лидерам
	{ HT_LEADER, "/lmenu", "панель лидера: состав, выговоры, ранги, зарплаты, склад, журнал" },
	{ HT_LEADER, "/squads, /squadname [№] [имя]", "взводы фракции: список, название" },
	{ HT_LEADER, "/setsquad [id] [№ взвода]", "перевести во взвод (0 — без взвода)" },
	{ HT_LEADER, "/fspawnaccess [id] [№,№]", "какие доп. спавны открыты игроку (0 — только главный), номера: /fspawnlist" },
	{ HT_LEADER, "/fspawnsquad [№] [взвод]", "доп. спавн сам открыт взводу (0 — никому)" },
	{ HT_LEADER, "/invite [id]", "пригласить во фракцию" },
	{ HT_LEADER, "/uninvite [id]", "выгнать из фракции" },
	{ HT_LEADER, "/giverank [id] [ранг]", "сменить ранг" },

	// --- Полиция
	{ HT_POLICE, "/su [id] [звёзды] [причина]", "объявить в розыск" },
	{ HT_POLICE, "/clear [id]", "снять розыск" },
	{ HT_POLICE, "/wanted", "список разыскиваемых" },
	{ HT_POLICE, "/cuff [id], /uncuff [id]", "наручники" },
	{ HT_POLICE, "/frisk [id]", "обыскать" },
	{ HT_POLICE, "/putcar [id]", "посадить в машину (сидя за рулём)" },
	{ HT_POLICE, "/arrest [id]", "посадить в тюрьму (у участка)" },
	{ HT_POLICE, "/drag [id]", "вести задержанного или раненого (/drag — отпустить)" },
	{ HT_POLICE, "/m [текст]", "мегафон" },
	{ HT_POLICE, "H в эвакуаторе", "служебный Towtruck: зацепить личную машину сзади / отцепить" },
	{ HT_POLICE, "/impound [штраф] [причина]", "на штрафстоянке: сдать машину с крюка эвакуатора" },
	{ HT_POLICE, "/mark [id]", "метка на 10 мин. При выходе запись в журнал и сообщение полиции" },
	{ HT_POLICE, "/fine [id] [сумма] [причина]", "выписать штраф (игрок платит в банкомате)" },
	{ HT_POLICE, "/celldoor", "открыть дверь участка заключённым на 30 сек" },
	{ HT_POLICE, "/bribe [id] [сумма]", "заключённому: предложить взятку полицейскому рядом" },
	{ HT_POLICE, "/checklic [id]", "проверить лицензии" },
	{ HT_POLICE, "/takelic [id] [вид]", "забрать лицензию (1 авто, 2 мото, 3 лодки, 4 оружие)" },

	// --- EMS
	{ HT_EMS, "/heal [id]", "предложить лечение" },
	{ HT_EMS, "/revive [id]", "поднять раненого (премия $250)" },
	{ HT_EMS, "/wounds", "список раненых, метка GPS" },

	// --- Банды
	{ HT_GANGS, "/turfs", "районы банд на карте" },
	{ HT_GANGS, "/capture", "начать захват района" },
	{ HT_GANGS, "/tie [id], /untie [id]", "связать (ранен, руки вверх или на прицеле) / развязать" },
	{ HT_GANGS, "/lead [id], /gcar [id]", "вести связанного / посадить в машину" },
	{ HT_GANGS, "/hold [id]", "у входа в подвал: запереть заложника" },
	{ HT_GANGS, "/hideout", "войти/выйти из подвала банды (или ALT)" },
	{ HT_GANGS, "/ransom [id] [сумма]", "назначить выкуп, деньги в общак" },
	{ HT_GANGS, "/release [id], /hostages", "отпустить заложника, список" },
	{ HT_GANGS, "/sethideout", "ранг 5+: перенести вход в подвал" },
	{ HT_GENERAL, "/handsup, /payransom [id]", "поднять руки; заплатить выкуп за заложника" },

	// --- Админ 1
	{ HT_FAMILY, "/famhelp", "краткая справка по семьям" },
	{ HT_FAMILY, "/famcreate [тип] [название]", "создать свою семью ($50000, уровень 3+)" },
	{ HT_FAMILY, "/family, /fam", "окно семьи: информация, состав, общак, ранги" },
	{ HT_FAMILY, "/fc [текст]", "чат семьи" },
	{ HT_FAMILY, "/famwar [семья] [ставка]", "вызвать семью на войну (глава/зам.), ответ: /famwar accept | decline" },
	{ HT_FAMILY, "/famwars", "назначенные и идущие войны семей, счёт" },
	{ HT_FAMILY, "/famtop", "рейтинг семей по победам в войнах" },
	{ HT_FAMILY, "/famaccept", "принять приглашение в семью" },
	{ HT_FAMILY, "/famleave", "выйти из семьи" },
	{ HT_FAMILY, "/fambank put [сумма]", "положить деньги в общак семьи" },
	{ HT_FAMILY, "/fambank take [сумма]", "главе: снять деньги из общака" },
	{ HT_FAMILY, "/faminvite [id]", "главе и заместителю: пригласить" },
	{ HT_FAMILY, "/famkick [id]", "главе и заместителю: выгнать" },
	{ HT_FAMILY, "/famoffkick [Имя_Фамилия]", "главе и заместителю: выгнать того, кого нет в игре" },
	{ HT_FAMILY, "/famrank [id] [ранг]", "главе и заместителю: сменить ранг (1-6)" },
	{ HT_FAMILY, "/famrankname [ранг] [название]", "главе: переименовать ранг" },
	{ HT_FAMILY, "/famcolor [RRGGBB]", "главе: цвет чата семьи" },
	{ HT_FAMILY, "/famleader [id]", "главе: передать семью" },
	{ HT_FAMILY, "/famdisband", "главе: распустить семью" },

	{ HT_ADMIN1, "/ahelp", "команды администрации по уровням" },
	{ HT_ADMIN1, "/amenu", "панель администратора (удобно с телефона)" },
	{ HT_ADMIN1, "/a [текст]", "админ-чат" },
	{ HT_ADMIN1, "/reports", "список репортов" },
	{ HT_ADMIN1, "/ans [№] [ответ]", "ответить на репорт" },
	{ HT_ADMIN1, "/check [id]", "информация об игроке" },
	{ HT_ADMIN1, "/spec [id], /specoff", "следить за игроком (листать: /specnext /specprev, ЛКМ / ПКМ)" },
	{ HT_ADMIN1, "/goto [id]", "телепорт к игроку" },
	{ HT_ADMIN1, "/kick [id] [причина]", "кикнуть" },
	{ HT_ADMIN1, "/mute [id] [мин] [причина]", "запретить чат" },
	{ HT_ADMIN1, "/unmute [id]", "снять мут" },
	{ HT_ADMIN1, "/aduty", "админ-дежурство" },
	{ HT_ADMIN1, "/tp", "телепорт к сохранённой точке (список)" },
	{ HT_ADMIN1, "/jetpack (/jp)", "выдать или снять джетпак" },
	{ HT_ADMIN1, "/maptp", "телепорт по метке на карте: вкл / выкл" },
	{ HT_ADMIN1, "/back", "вернуться туда, где был до телепорта" },
	{ HT_ADMIN1, "/punish [id или ник]", "наказать по пункту правил: срок сам, за повтор больше" },
	{ HT_ADMIN1, "/dm /db /sk /mg /osk... [id]", "быстрое наказание по пункту (список: /rules)" },
	{ HT_ADMIN1, "/history [id или ник]", "история наказаний игрока" },
	{ HT_ADMIN1, "/offmute [ник] [мин] [причина]", "мут игроку не в сети (начнётся при входе)" },
	{ HT_ADMIN1, "/acheck", "лента античита: следить, кик, наказать" },
	{ HT_ADMIN1, "/atop", "рейтинг администрации и недельная норма" },

	// --- Админ 2
	{ HT_ADMIN2, "/warn [id] [причина]", "предупреждение" },
	{ HT_ADMIN2, "/ajail [id] [мин] [причина]", "админ-тюрьма" },
	{ HT_ADMIN2, "/unajail [id]", "выпустить из админ-тюрьмы" },
	{ HT_ADMIN2, "/freeze [id], /unfreeze [id]", "заморозить / разморозить" },
	{ HT_ADMIN2, "/slap [id]", "подкинуть" },
	{ HT_ADMIN2, "/gethere [id]", "телепортировать игрока к себе" },
	{ HT_ADMIN2, "/spawn [id]", "заспавнить игрока на его месте появления" },
	{ HT_ADMIN2, "/sethp [id] [0-100]", "здоровье" },
	{ HT_ADMIN2, "/setskin [id] [скин]", "скин" },
	{ HT_ADMIN2, "/jail [id] [мин] [причина]", "тюрьма LSPD" },
	{ HT_ADMIN2, "/unjail [id]", "выпустить из тюрьмы" },
	{ HT_ADMIN2, "/sendto [id] [точка]", "отправить игрока к точке" },
	{ HT_ADMIN2, "/gotocar [id машины]", "телепорт к машине" },
	{ HT_ADMIN2, "/fixveh [id]", "починить машину" },
	{ HT_ADMIN2, "/flip [id]", "перевернуть машину" },
	{ HT_ADMIN2, "/offwarn, /offjail [ник] ...", "варн и деморган игроку не в сети" },
	{ HT_ADMIN2, "/event", "мероприятие: набор (/mp), заморозка, отсчёт, приз" },
	{ HT_ADMIN2, "/cc", "очистить чат" },

	// --- Админ 3
	{ HT_ADMIN3, "/ban [id] [дни] [причина]", "бан (0 дней — навсегда, с 4 уровня)" },
	{ HT_ADMIN3, "/offban [ник] [дни] [причина]", "бан игрока не в сети" },
	{ HT_ADMIN3, "/unwarn [id]", "снять предупреждение" },
	{ HT_ADMIN3, "/alog", "журнал действий администрации" },
	{ HT_ADMIN3, "/logs [ник|id|*] [тип|*] [текст]", "общий журнал: чат, команды, деньги, вещи, входы, убийства" },
	{ HT_ADMIN3, "/moneylog [id] [N]", "журнал денег игрока" },
	{ HT_ADMIN3, "/veh [название или модель]", "создать машину; без параметров — меню по категориям" },
	{ HT_ADMIN3, "/dveh", "удалить машину из /veh" },
	{ HT_ADMIN3, "/ao [текст]", "объявление от администрации" },
	{ HT_ADMIN3, "/gotocoord [x] [y] [z] [инт]", "телепорт по координатам" },
	{ HT_ADMIN3, "/gotoint [номер] [мир]", "телепорт в стандартный интерьер GTA (без номера — список)" },
	{ HT_ADMIN3, "/gotohouse [№]", "телепорт ко входу дома" },
	{ HT_ADMIN3, "/gotobiz [№], /gotobizint [№]", "ко входу бизнеса / внутрь; список: /bizlist" },
	{ HT_ADMIN3, "/spawns, /gotospawn [№]", "список точек спавна / телепорт к точке" },
	{ HT_ADMIN3, "/respawncars", "вернуть пустые машины на места" },
	{ HT_ADMIN3, "/setweather [0-45]", "погода" },
	{ HT_ADMIN3, "/givelic [id] [вид]", "выдать лицензию" },
	{ HT_ADMIN3, "/setfuel", "заправить машину" },
	{ HT_ADMIN3, "/ann [текст]", "объявление окном всем игрокам" },
	{ HT_ADMIN3, "/aip [id или ник]", "другие аккаунты с тех же IP" },

	// --- Админ 4
	{ HT_ADMIN4, "/unban [ник]", "разбанить" },
	{ HT_ADMIN4, "/addtp [название], /deltp", "добавить / удалить точку телепорта" },
	{ HT_ADMIN4, "/tplist", "список точек телепорта" },
	{ HT_ADMIN4, "/createhouse [цена] [тип]", "создать дом здесь (можно в коридоре интерьера: общежитие)" },
	{ HT_ADMIN4, "/addspawn [название], /delspawn [№]", "точка появления игроков (вокзал) здесь / убрать" },
	{ HT_ADMIN4, "/delhouse [№]", "снести дом (без номера — тот, что рядом)" },
	{ HT_ADMIN4, "/sethouseint [№] [тип]", "тип 1-5 или без типа — текущая точка в интерьере" },
	{ HT_ADMIN4, "/addmoped, /delmoped", "точка проката мопедов здесь / убрать ближайшую" },
	{ HT_ADMIN4, "/mopedprice [цена] [мин]", "цена и срок аренды мопеда; список точек: /mopeds" },
	{ HT_ADMIN4, "/createbiz [тип] [цена] [имя]", "создать бизнес здесь" },
	{ HT_ADMIN4, "/delbiz", "удалить бизнес рядом" },
	{ HT_ADMIN4, "/setbizint [№] [def/off]", "интерьер бизнеса: здесь, стандартный или без него; out — вход снаружи" },
	{ HT_ADMIN4, "/addatm, /delatm", "поставить / удалить банкомат" },
	{ HT_ADMIN4, "/addfuel [цена], /delfuel", "поставить / удалить АЗС" },
	{ HT_ADMIN4, "/addgarage [1-2], /delgarage", "СТО (1) или штрафстоянка (2)" },
	{ HT_ADMIN4, "/addgate [фр] [тип], /delgate", "шлагбаум / ворота" },
	{ HT_ADMIN4, "/addturf [размер] [имя]", "создать район банд" },
	{ HT_ADMIN4, "/setturf [банда], /delturf", "владелец района / удалить район" },
	{ HT_ADMIN4, "/addexampoint, /clearexam", "маршрут экзамена в автошколе" },
	{ HT_ADMIN4, "/givefood [id]", "накормить" },
	{ HT_ADMIN4, "/giveitem [id] [вещь] [кол-во]", "выдать вещь (без номера — список всех вещей)" },
	{ HT_ADMIN4, "/setskill [id] [1-7|all] [0-999]", "поставить навык оружия" },
	{ HT_ADMIN4, "/makeleader [id] [фракция]", "назначить лидера" },
	{ HT_ADMIN4, "/setfaction [id] [фр] [ранг]", "поставить во фракцию (0 — выгнать)" },
	{ HT_ADMIN4, "/setfspawn [фракция]", "спавн фракции здесь (можно внутри здания)" },
	{ HT_ADMIN4, "/addfspawn [фр.] [назв.]", "доп. спавн фракции здесь (секретный офис и т.п.), /delfspawn — список/удалить, /fspawns" },
	{ HT_ADMIN4, "/setfduty [фракция]", "раздевалка фракции здесь (можно внутри здания)" },
	{ HT_ADMIN4, "/setfint [фракция]", "вход в здание фракции: на улице у двери, потом внутри" },
	{ HT_ADMIN4, "/adddoor [название]", "общий вход в здание здесь; потом внутри: /setdoor [№]" },
	{ HT_ADMIN4, "/doorfaction [№] [фракция] [secret]", "вход только для фракции; secret — тайный, без надписи" },
	{ HT_ADMIN4, "/setdoor [№] [out]", "точка внутри общего входа; с out — переставить сам вход" },
	{ HT_ADMIN4, "/deldoor [№], /doors", "убрать общий вход / список входов" },
	{ HT_ADMIN4, "/delfint, /fintlock [фракция]", "убрать вход / пускать только своих" },
	{ HT_ADMIN4, "/addfcar [фракция], /delfcar", "машина фракции (сидя в машине из /veh)" },
	{ HT_ADMIN4, "/fedit [фр] name|color|bank|mats", "название, цвет, общак, материалы фракции" },
	{ HT_ADMIN4, "/createfaction [тип] [название]", "новая фракция здесь: 1 силовая, 2 медики, 3 банда, 4 гос." },
	{ HT_ADMIN4, "/delfaction [№] confirm", "удалить фракцию, созданную в игре" },
	{ HT_ADMIN4, "/flist", "список фракций: номер, тип, материалы" },
	{ HT_ADMIN4, "/fcolor [фракция]", "выбрать цвет фракции из палитры" },
	{ HT_ADMIN4, "/addfactory [вид] [название]", "завод здесь: 1 — военный (не захватить), 2 — обычный" },
	{ HT_ADMIN4, "/setfpoint [№] [точка]", "точка завода здесь: raw сырьё, bench станок, store склад, owner" },
	{ HT_ADMIN4, "/setfowner [№] [фракция]", "владелец завода (0 — ничей)" },
	{ HT_ADMIN4, "/delfactory [№], /factories", "удалить завод / список заводов" },
	{ HT_ADMIN4, "/srvset", "все настройки сервера (гл. админ)" },
	{ HT_ADMIN4, "/startfire, /stopfire", "начать пожар рядом / потушить все пожары" },
	{ HT_ADMIN4, "/setfstore [фракция]", "склад организации здесь: разгрузка машин и приём материалов" },
	{ HT_ADMIN4, "/setarmystore", "склад армии здесь: сюда возят и отсюда развозят материалы" },
	{ HT_ADMIN4, "/addbm, /delbm", "поставить торговца здесь / убрать ближайшего" },
	{ HT_ADMIN4, "/setrankname [фр] [ранг] [имя]", "переименовать ранг любой фракции" },
	{ HT_ADMIN4, "/bmprice [№] [цена]", "цены чёрного рынка; без чисел — список; 0 — снять с продажи" },
	{ HT_ADMIN4, "/fpslist", "FPS всех игроков" },

	// --- Админ 5
	{ HT_ADMIN5, "все команды 4 уровня", "куратор — старший над администраторами" },

	// --- Админ 6
	{ HT_ADMIN6, "/banip [id или IP] [дни] [причина]", "бан по IP (0 дней — навсегда)" },
	{ HT_ADMIN6, "/unbanip [IP]", "снять бан с IP" },

	// --- Админ 7
	{ HT_ADMIN7, "/setftype [№] [тип]", "сменить тип фракции: 7 спецслужба (как ФБР), 8 правительство и др." },
	{ HT_ADMIN7, "/fhide [№]", "скрыть фракцию из всех списков (точки видят только свои) или вернуть" },
	{ HT_ADMIN7, "/makeadmin [id] [0-7]", "выдать админку" },
	{ HT_ADMIN7, "/givemoney [id] [сумма]", "выдать деньги" },
	{ HT_ADMIN7, "/settax income|car [знач.]", "налог с зарплаты (%) или на машину (‰)" },
	{ HT_ADMIN7, "/backup", "сохранить копию базы прямо сейчас" },

	// --- Новые работы
	{ HT_JOBS, "Рыбак: /work, /fish", "смена у значка на пирсе, /fish у места рыбалки; улов сдать — ALT у значка" },
	{ HT_JOBS, "Фермер: /work", "собрать урожай на грядке и отнести ящик в амбар" },
	{ HT_JOBS, "Инкассатор: /work", "в Securicar: объехать банкоматы (кассету забирать пешком), сдать в хранилище" },
	{ HT_JOBS, "Мусорщик: /work", "в мусоровозе: объехать баки и разгрузиться на свалке" },
	{ HT_JOBS, "/robvan", "вскрыть инкассаторскую машину, пока инкассатор снаружи (с оружием, розыск)" },

	// --- Наркотики
	{ HT_DRUGS, "ALT у торговца", "семена, кокаин (только банды), продать марихуану" },
	{ HT_DRUGS, "Сумка > Семена", "посадить куст; созреет за 40 мин, собрать — ALT" },
	{ HT_DRUGS, "Сумка > Марихуана / Кокаин", "употребить: +HP или бронь, эффект на экране, растёт зависимость" },
	{ HT_DRUGS, "/selldrugs [id] [weed|coke] [г] [$]", "продать с рук" },
	{ HT_DRUGS, "Ломка", "при сильной зависимости без дозы; лечат в регистратуре больницы" },
	{ HT_DRUGS, "/seize [id]", "полиция на смене: изъять наркотики (видны в /frisk); ALT у куста — уничтожить" },

	// --- Казино, лотерея, больница, свадьба
	{ HT_LIFE, "ALT в казино", "рулетка на цвет (x2), на число (x36), кости (x2)" },
	{ HT_LIFE, "ALT у ларька лотереи", "билет с числом 1-50, розыгрыш каждый день в 20:00" },
	{ HT_LIFE, "/treasure", "Найти пункт проката, взять снаряжение или продать находку" },
	{ HT_LIFE, "/scan, /dig", "Проверить сигнал металлоискателя или выкопать клад" },
	{ HT_LIFE, "/lotto", "джекпот и твои билеты" },
	{ HT_LIFE, "ALT в регистратуре", "лечение, страховка, медкарта, лечение зависимости" },
	{ HT_LIFE, "/medcard, /showmedcard [id]", "твоя медкарта и страховка / показать" },
	{ HT_LIFE, "/givemedcard [id]", "медик на смене (ранг 3+): выписать медкарту" },
	{ HT_LIFE, "/marry [id]", "в церкви: предложение руки и сердца" },
	{ HT_LIFE, "/divorce", "в церкви: развод" },
	{ HT_LIFE, "/spouse", "супруг, общий дом, семейный счёт" },
	{ HT_LIFE, "/sbank [put|take] [сумма]", "семейный счёт (у банкомата или дома)" },
	{ HT_LIFE, "/donate", "донат-магазин: деньги, VIP, кейс, скин, уровень, ник, номер, лицензии" },
	{ HT_LIFE, "/vip", "статус VIP, привилегии уровней Bronze-Diamond, покупка" },
	{ HT_LIFE, "/promo [код]", "ввести промокод" },
	{ HT_LIFE, "/vc [текст], /vipbonus", "VIP: чат VIP и ежедневный бонус" },
	{ HT_LIFE, "/vipfeed, /vipfix, /viptag", "VIP Silver+: поесть, починить машину, надпись над головой" },
	{ HT_LIFE, "/vipfuel, /vipad [текст]", "VIP Gold+: полный бак, объявление на весь сервер" },
	{ HT_FAMILY, "/famhouse [off]", "глава: свой дом сделать семейным (вход и спавн для всей семьи)" },
	{ HT_ADMIN6, "/givedonate [id] [монеты] [коммент]", "зачислить донат-монеты (минус — списать)" },
	{ HT_ADMIN6, "/setvip [id] [уровень 0-4] [дней]", "выдать или снять VIP" },
	{ HT_ADMIN6, "/addpromo, /delpromo, /promos", "промокоды: создать (код, монеты, активаций, VIP, дней), удалить, список" },

	// --- Тюрьма
	{ HT_PRISON, "/prison", "срок, блок, норма, жетоны и запрос УДО. На свободе — GPS до КПП" },
	{ HT_PRISON, "/pwork", "выбор наряда или завершение смены. Сдай груз для зачёта" },
	{ HT_PRISON, "/guard", "охране — дела заключённых, тревога, карцер и журнал" },
	{ HT_PRISON, "/parole [id] [причина]", "охрана 9+ может дать УДО в любой момент в тюрьме" },
	{ HT_PRISON, "/psearch /pseize [id]", "досмотр и изъятие пропуска рядом с заключённым" },
	{ HT_PRISON, "/cctv", "камеры текущего блока у пульта охраны" },
	{ HT_PRISON, "/visit [id]", "на КПП запросить свидание" },
	{ HT_PRISON, "/parcel /endvisit", "передать вещи через окно или закончить свидание" },
	{ HT_PRISON, "/pband [1-3] /ball", "группировки, авторитет и броски в северном зале" },
	{ HT_PRISON, "/pmarket /psell /pbuy", "рация в кладовой, предложение и покупка по ID" },
	{ HT_PRISON, "/riot /hostage [id]", "сбор во дворе и захват охранника во время бунта" },
	{ HT_PRISON, "/pvol [id] /freeguard", "согласие на роль заложника и освобождение" },
	{ HT_PRISON, "/assistpen [id]", "помочь с побегом из общедоступного сквера 03" },
	{ HT_PRISON, "/escape", "подготовка побега. Два пути, тревога и погоня" },
	{ HT_PRISON, "/prisoners", "охрана и полиция: список заключённых" },
	{ HT_PRISON, "/pextend [id] [мин] [причина]", "охрана (ранг 2+): добавить срок" },
	{ HT_PRISON, "/preduce [id] [мин]", "охрана (ранг 7+): скостить срок" },
	{ HT_PRISON, "/cuff /uncuff /frisk /seize", "охрана на смене — как у полиции" },

	// --- Разработка
	{ HT_DEV, "/place [вид]", "dealer fish field barn bin dump vault cell pwork escape release pguard clinic church lottery" },
	{ HT_DEV, "/place kpz", "своя камера КПЗ в LSPD (можно несколько)" },
	{ HT_DEV, "/place weed", "поле конопли: сажать можно только в 40 м от такой точки" },
	{ HT_DEV, "/place car [работа]", "в машине: рабочая машина fisher|farmer|collector|garbage" },
	{ HT_DEV, "/places, /unplace, /gotoplace [№]", "список точек, удалить ближайшую, телепорт" },
	{ HT_DEV, "/pos [название]", "координаты; с названием — сохранить точку (scriptfiles/bastion_points.txt)" },
	{ HT_DEV, "/points", "список точек, телепорт" },
	{ HT_DEV, "/delpoint [название]", "удалить точку" },
	{ HT_DEV, "/dev", "координаты на экране" },
	{ HT_DEV, "/markers, /mk", "маркеры: перенести, вид, значок на карте, раздел GPS; свои места" },
	{ HT_DEV, "/mo", "маппинг: справка по объектам" },
	{ HT_DEV, "/mo new [модель]", "поставить объект" },
	{ HT_DEV, "/mo sel, /mo edit [№]", "выбрать / двигать мышью" },
	{ HT_DEV, "/mo move x y z, /mo rot x y z", "сдвинуть / повернуть" },
	{ HT_DEV, "/mo here, /mo copy, /mo del", "к себе, копия, удалить" },
	{ HT_DEV, "/mo near", "объекты рядом" },
	{ HT_DEV, "/mo remove [радиус], /mo unremove", "убрать здания GTA / вернуть" },
	{ HT_DEV, "/mo export", "выгрузить карту в map_export.txt" },
	{ HT_DEV, "/mt", "перекраска объекта: текстуры, цвет, надписи (/mt help)" }
};

stock bool:Help_Show(playerid)
{
	new text[1800] = "{66CCFF}Поиск по командам", line[96];
	for (new t = 0; t < HT_COUNT; t++)
	{
		new count = 0;
		for (new i = 0; i < sizeof gHelp; i++)
		{
			if (gHelp[i][hpTopic] == t) count++;
		}
		strcat(text, "\n");
		if (t >= HT_ADMIN1 && t <= HT_DEV) format(line, sizeof line, "{FF66FF}%s{AAAAAA}  (%d)", gHelpTopics[t], count);
		else format(line, sizeof line, "%s{AAAAAA}  (%d)", gHelpTopics[t], count);
		strcat(text, line);
	}
	ShowPlayerDialog(playerid, DIALOG_HELP_TOPICS, DIALOG_STYLE_LIST, "Помощь — выбери раздел", "%s", "Открыть", "Закрыть", text);
	return true;
}

// Раздел по страницам: длинные окна старый клиент иногда не показывает
static Help_ShowTopic(playerid, t, page = 0)
{
	new total = 0;
	for (new i = 0; i < sizeof gHelp; i++)
	{
		if (gHelp[i][hpTopic] == t) total++;
	}
	new pages = (total + HELP_PAGE_LINES - 1) / HELP_PAGE_LINES;
	if (pages < 1) pages = 1;
	if (page >= pages) page = pages - 1;
	if (page < 0) page = 0;

	new text[1800], line[160], title[80], n = 0;
	for (new i = 0; i < sizeof gHelp; i++)
	{
		if (gHelp[i][hpTopic] != t) continue;
		if (n >= page * HELP_PAGE_LINES && n < (page + 1) * HELP_PAGE_LINES)
		{
			format(line, sizeof line, "{FFFF00}%s{FFFFFF} - %s\n", gHelp[i][hpCmd], gHelp[i][hpDesc]);
			strcat(text, line);
		}
		n++;
	}
	if (pages > 1) format(title, sizeof title, "%s (%d/%d)", gHelpTopics[t], page + 1, pages);
	else format(title, sizeof title, "%s", gHelpTopics[t]);

	gHelpTopic[playerid] = t;
	gHelpPage[playerid] = page;
	gHelpPages[playerid] = pages;
	if (page + 1 < pages) ShowPlayerDialog(playerid, DIALOG_HELP_TOPIC, DIALOG_STYLE_MSGBOX, title, "%s", "Дальше", "К списку", text);
	else ShowPlayerDialog(playerid, DIALOG_HELP_TOPIC, DIALOG_STYLE_MSGBOX, title, "%s", "К списку", "Закрыть", text);
}

// ---------------------------------------------------------------------
//  Поиск по справке: /help [слово] или «Поиск» в списке разделов.
//  Ищет в командах, описаниях и названиях разделов, без регистра.
//  Понимает транслит и неверную раскладку: «bank», «банк», «,fyr»,
//  «ифтл» найдут /bank. Несколько слов — должны найтись все.
// ---------------------------------------------------------------------
#define HELP_HITS_MAX   30

static gHelpHits[MAX_PLAYERS][HELP_HITS_MAX], gHelpHitCount[MAX_PLAYERS];

static stock Help_Lower(str[])
{
	for (new i = 0; str[i] != '\0'; i++) str[i] = Dlg_Lower(str[i]);
}

// Русские буквы на английской раскладке: ф -> a ... я -> z
static stock Help_RuToEnKeys(const src[], dst[], size)
{
	static const keys[] = "f,dult;pbqrkvyjghcnea[wxio]sm'.z";
	new n = 0;
	for (new i = 0; src[i] != '\0' && n < size - 1; i++)
	{
		new c = src[i] & 0xFF;
		if (c >= 0xE0) dst[n++] = keys[c - 0xE0];
		else dst[n++] = c;
	}
	dst[n] = '\0';
}

// Английские буквы, набранные вместо русских: f -> а, , -> б ...
static stock Help_EnToRuKeys(const src[], dst[], size)
{
	static const keys[] = "f,dult;pbqrkvyjghcnea[wxio]sm'.z";
	new n = 0;
	for (new i = 0; src[i] != '\0' && n < size - 1; i++)
	{
		new c = src[i], r = c;
		if (c == '`') r = 0xE5;
		else
		{
			for (new k = 0; k < 32; k++) if (keys[k] == c) { r = 0xE0 + k; break; }
		}
		dst[n++] = r;
	}
	dst[n] = '\0';
}

// Транслит: латиница -> кириллица («bank» -> «банк»)
static stock Help_LatToCyr(const src[], dst[], size)
{
	static const one[] = "абкдефгхийклмнопкрстуввкыз";   // a..z
	new n = 0, i = 0;
	while (src[i] != '\0' && n < size - 1)
	{
		new c = src[i], d = src[i + 1], r = 0;
		if (d == 'h' && (c == 's' || c == 'c' || c == 'z' || c == 'k'))
		{
			r = (c == 's') ? 0xF8 : (c == 'c') ? 0xF7 : (c == 'z') ? 0xE6 : 0xF5;   // ш ч ж х
			i += 2;
		}
		else if (c == 't' && d == 's') { r = 0xF6; i += 2; }      // ц
		else if (c == 'y' && d == 'a') { r = 0xFF; i += 2; }      // я
		else if (c == 'y' && d == 'u') { r = 0xFE; i += 2; }      // ю
		else if (c == 'y' && d == 'o') { r = 0xE5; i += 2; }      // ё -> е
		else
		{
			if (c >= 'a' && c <= 'z') r = one[c - 'a'] & 0xFF;
			else r = c;
			i++;
		}
		dst[n++] = r;
	}
	dst[n] = '\0';
}

// Транслит: кириллица -> латиница («банк» -> «bank»)
static stock Help_CyrToLat(const src[], dst[], size)
{
	static const lat[32][] =
	{
		"a", "b", "v", "g", "d", "e", "zh", "z", "i", "y", "k", "l", "m", "n", "o", "p",
		"r", "s", "t", "u", "f", "h", "ts", "ch", "sh", "sch", "", "y", "", "e", "yu", "ya"
	};
	new n = 0;
	dst[0] = '\0';
	for (new i = 0; src[i] != '\0' && n < size - 4; i++)
	{
		new c = src[i] & 0xFF;
		if (c >= 0xE0)
		{
			for (new k = 0; lat[c - 0xE0][k] != '\0'; k++) dst[n++] = lat[c - 0xE0][k];
		}
		else dst[n++] = c;
	}
	dst[n] = '\0';
}

static stock bool:Help_HasWord(const hay[], const word[])
{
	if (word[0] == '\0') return true;
	if (strfind(hay, word) != -1) return true;
	new v[64];
	Help_RuToEnKeys(word, v, sizeof v);
	if (strcmp(v, word) && strfind(hay, v) != -1) return true;
	Help_EnToRuKeys(word, v, sizeof v);
	if (strcmp(v, word) && strfind(hay, v) != -1) return true;
	Help_LatToCyr(word, v, sizeof v);
	if (strcmp(v, word) && strfind(hay, v) != -1) return true;
	Help_CyrToLat(word, v, sizeof v);
	if (strcmp(v, word) && v[0] != '\0' && strfind(hay, v) != -1) return true;
	return false;
}

static stock Help_AskSearch(playerid, const note[] = "")
{
	new text[300];
	format(text, sizeof text, "%s{FFFFFF}Напиши слово: команду или что нужно сделать.\nНапример: {FFFF00}банк{FFFFFF}, {FFFF00}машина{FFFFFF}, {FFFF00}/gps{FFFFFF}, {FFFF00}bank\n\n{AAAAAA}Можно транслитом и в другой раскладке. Быстро: /help [слово]", note);
	ShowPlayerDialog(playerid, DIALOG_HELP_SEARCH, DIALOG_STYLE_INPUT, "Помощь — поиск", "%s", "Найти", "Назад", text);
}

stock bool:Help_Search(playerid, const query[])
{
	new q[64];
	new i0 = 0;
	while (query[i0] == ' ') i0++;
	strcat(q, query[i0]);
	StripColorCodes(q);
	Help_Lower(q);
	if (q[0] == '/' && q[1] != '\0') strdel(q, 0, 1);   // «/bank» ищем как «bank»
	if (q[0] == '\0')
	{
		Help_AskSearch(playerid);
		return true;
	}

	// Слова запроса
	new words[4][32], wc = 0, pos = 0, len = strlen(q);
	while (pos < len && wc < sizeof words)
	{
		while (pos < len && q[pos] == ' ') pos++;
		new n = 0;
		while (pos < len && q[pos] != ' ' && n < 31) words[wc][n++] = q[pos++];
		words[wc][n] = '\0';
		if (n > 0) wc++;
		while (pos < len && q[pos] != ' ') pos++;
	}

	new hits = 0, more = 0, text[4000], line[180], hay[200];
	for (new i = 0; i < sizeof gHelp; i++)
	{
		format(hay, sizeof hay, "%s %s %s", gHelp[i][hpCmd], gHelp[i][hpDesc], gHelpTopics[gHelp[i][hpTopic]]);
		Help_Lower(hay);
		new bool:ok = true;
		for (new w = 0; w < wc && ok; w++) ok = Help_HasWord(hay, words[w]);
		if (!ok) continue;
		if (hits >= HELP_HITS_MAX) { more++; continue; }
		format(line, sizeof line, "{FFFF00}%s{FFFFFF} - %s", gHelp[i][hpCmd], gHelp[i][hpDesc]);
		if (strlen(text) + strlen(line) + 2 >= sizeof text) { more++; continue; }
		if (hits > 0) strcat(text, "\n");
		strcat(text, line);
		gHelpHits[playerid][hits++] = i;
	}
	gHelpHitCount[playerid] = hits;

	if (hits == 0)
	{
		new note[120];
		format(note, sizeof note, "{FF6347}По «%s» ничего не нашлось.\n\n", q);
		Help_AskSearch(playerid, note);
		return true;
	}
	new title[96];
	if (more > 0) format(title, sizeof title, "Поиск: %s {AAAAAA}(%d, ещё %d — уточни)", q, hits, more);
	else format(title, sizeof title, "Поиск: %s {AAAAAA}(%d)", q, hits);
	ShowPlayerDialog(playerid, DIALOG_HELP_RESULTS, DIALOG_STYLE_LIST, title, "%s", "Раздел", "Назад", text);
	return true;
}

// Открыть раздел на странице, где стоит строчка gHelp[idx]
static stock Help_ShowEntry(playerid, idx)
{
	new t = gHelp[idx][hpTopic], n = 0;
	for (new i = 0; i < idx; i++)
	{
		if (gHelp[i][hpTopic] == t) n++;
	}
	Help_ShowTopic(playerid, t, n / HELP_PAGE_LINES);
}

stock Help_OnDialog(playerid, dialogid, response, listitem, const inputtext[])
{
	if (dialogid == DIALOG_HELP_TOPICS)
	{
		if (!response) return 1;
		if (listitem == 0) Help_AskSearch(playerid);
		else if (listitem >= 1 && listitem <= HT_COUNT) Help_ShowTopic(playerid, listitem - 1);
		return 1;
	}
	if (dialogid == DIALOG_HELP_SEARCH)
	{
		if (response) Help_Search(playerid, inputtext);
		else Help_Show(playerid);
		return 1;
	}
	if (dialogid == DIALOG_HELP_RESULTS)
	{
		if (!response) Help_AskSearch(playerid);
		else if (listitem >= 0 && listitem < gHelpHitCount[playerid]) Help_ShowEntry(playerid, gHelpHits[playerid][listitem]);
		return 1;
	}
	if (dialogid == DIALOG_HELP_TOPIC)
	{
		if (gHelpPage[playerid] + 1 < gHelpPages[playerid])
		{
			// «Дальше» / «К списку»
			if (response) Help_ShowTopic(playerid, gHelpTopic[playerid], gHelpPage[playerid] + 1);
			else Help_Show(playerid);
		}
		else if (response) Help_Show(playerid);
		return 1;
	}
	return 0;
}
