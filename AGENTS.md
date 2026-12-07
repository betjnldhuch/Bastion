# AGENTS.md — правила для ИИ-агента (Codex и др.) в проекте Bastion Online

Это главный файл для агента. Подробная карта проекта, системы и команды — в `docs/HANDOFF.md`.
Полный бэкап и восстановление — `docs/BACKUP.md`. Инструкция по серверу — `server/README.md`.

## 1. Как работать с владельцем (обязательно)

- **Говори искренне.** Не соглашайся ради одобрения владельца. Если идея имеет недостатки или вывод расходится с ожиданиями, скажи это прямо и объясни почему. Различай написанный код, результаты проверок и предположения.

- Отвечай **коротко и по-русски**. Не пересказывай, что сделал по шагам: только результат и что сделать владельцу.
- **Не понимаешь — спроси.** Если после проверки доступного контекста остаётся вопрос, ответ на который может повлиять на результат, задай владельцу короткий конкретный вопрос до того, как принимать зависящее от ответа решение.
- **Экономь токены без потери качества.** Читай только нужные фрагменты, используй уже проверенные сведения и отвечай по существу. Сохраняй все требования задачи, выполняй необходимые проверки и сообщай о существенных ограничениях.
- **После каждого изменения/слияния — одна строка, что обновить на ПК-сервере** и нужен ли перезапуск. Примеры:
  - «обнови gamemodes (rp.amx), перезапусти сервер»
  - «замени genintintpolicea.txd в gta_int.img»
  - «поставь новый APK», «обнови лаунчер ПК», «обнови BastionServer.exe», «поправь config.json».
  Без длинных пошаговых инструкций.
- **Всё делать сразу для ПК и для телефона (APK)**: графика, текстуры, HUD, окна, фичи клиента. Окно на сервере — для ПК через диалог/TextDraw, для телефона через HTML-окно (`ui.inc`) — обе ветки.
- **Генерируй графику прямо в чате.** Для задач по графике сам создавай иконки, текстуры и изображения по описанию и референсам владельца. Подготавливай готовые материалы для ПК и Android.
- **Большие файлы (`rp.pwn`, `factions.inc` ~5700 строк и др.) не читать целиком**: ищи `grep -n` нужную функцию и читай только кусок (`sed -n 'A,Bp'`).
- Не проверяй повторно то, что не менялось.
- **Компиляцию и CI запускать один раз** после всех правок, не после каждой. Не опрашивай сборку каждую минуту.
- Без «глубоких исследований» и пачек субагентов, если владелец прямо не попросил.
- **Выкладывай все изменения по задаче на GitHub сразу после готовности.** Проверь изменения, закоммить их, отправь рабочую ветку и открой PR в `main` или обнови существующий. Сливай свой PR в `main`, как только пройдут обязательные проверки, без отдельного подтверждения.

## 2. Кодировка — самое важное

- `*.pwn` и `*.inc` — в **Windows-1251** (иначе русский текст в игре ломается). `.gitattributes` хранит их байты как есть (`-text`).
- Читать: `iconv -f cp1251 -t utf-8 file.inc | sed -n '100,160p'`.
- Править: конвертируй в UTF-8, правь, конвертируй обратно `iconv -f utf-8 -t cp1251`, проверь, что `git diff` показывает только твои строки. Никогда не сохраняй `.inc` в UTF-8.
- Остальное (md, cs, py, kt, html, yml) — UTF-8.

## 3. Структура репо (коротко)

| Путь | Что |
|---|---|
| `server/gamemodes/rp.pwn` | главный файл мода (open.mp, Pawn, SQLite `scriptfiles/rp.db`) |
| `server/gamemodes/bastion/*.inc` | 80 модулей мода (таблица в `docs/HANDOFF.md`) |
| `server/starter/` | `BastionServer.exe` (C#, .NET 4, C# 5): старт/стоп, логи, обновление мода, бэкап, **Telegram-бот** (`Telegram.cs`) |
| `server/tools/` | PowerShell-скрипты бэкапа базы |
| `launcher/` | ПК-лаунчер (C#), `launcher.ini` (адреса серверов), `client-pack/` (HUD, txd, интерьеры) |
| `mobile/` | Android: лаунчер `online.bastion.launcher` + submodule `mobile/samp-mobile` (SAMP-Mobile GTA-2.11) + `samp-mobile-patches/` |
| `client-mods/` | исходники модов клиента (txd/dff, HTML-окна `bastion-ui`), сборка `client-mods/tools/build_*.py` |
| `forum/`, `bots/`, `cloud/` | сайт/форум (Python), боты VK/TG, раздача game.zip |
| `.github/workflows/` | CI (см. ниже) |

## 4. Сборка и где брать файлы

- **rp.amx**: CI `server-build.yml` (на push/PR с изменениями в `server/**`), компилятор pawncc 3.10.11 + omp-stdlib:
  `pawncc rp.pwn -i<omp-stdlib> -i. -orp.amx -d3 '-;+' '-(+'` в `server/gamemodes`. Артефакт сборки или релиз.
- **Всё сразу**: каждый push в `main` → `release-main.yml` → релиз `main-<дата>-<коммит>` (APK, ПК-лаунчер, `Bastion-gamemodes` с rp.amx) и ветка `release/*` (не удалять).
- **APK**: `bastion-single-apk.yml` (артефакт `Bastion-Launcher-SAMP-Mobile-debug`, символы `Bastion-native-symbols`). Вылеты разбирать `symbolize-crash.yml`.
- **ПК-лаунчер**: `pc-launcher.yml` (артефакт `BastionLauncher-PC`). **Стартер**: `server-starter.yml`. **HTML-окна для ПК**: `bastion-ui-pc.yml`.
- Секреты Actions (`BASTION_GH_TOKEN`, `BASTION_DOWNLOAD_KEY`, `BASTION_GAME_URL`, `BASTION_GAME_MD5`, `BASTION_PC_GAME_URL`, `BASTION_PC_GAME_MD5`, `BASTION_B2_KEY_ID`, `BASTION_B2_KEY`) — не трогать и не печатать.

## 5. Как добавлять в мод

- Новая команда: функция `Cmd_X` в модуле + строка в `Commands_Process` (`bastion/commands.inc`) + пункт в `/help` (`help.inc`).
- Номера диалогов — только в `dialogs.inc`. Новые настройки с цифрами — в `/srvset` (`srvcfg.inc`: enum `CFG_*` + `gCfgDef`, в коде `Cfg(CFG_...)`).
- Окна: для телефона — HTML-окно через `ui.inc` (`UI_Has(playerid)`), иначе обычный диалог. Делать обе ветки.
- Таблицы SQLite создаются модулем сам (`CREATE TABLE IF NOT EXISTS`).
- Ветки: работать в своей ветке, PR в `main`. Описание PR — по-русски, коротко.

## 6. Что открыто

Список открытых задач и ожиданий от владельца — в `docs/HANDOFF.md`, раздел «Что осталось».

## 7. iOS: карта архитектуры и обязательные правила

Аудит main: `95ff3a87c15384787cd4f98ca88bbc4161f93c16` (07.12.2026). Сетевой контракт и побайтовые форматы — [PROTOCOL.md](PROTOCOL.md). Это отдельный собственный клиент Bastion, не порт готового бинарника GTA/SA-MP. Не путать три платформы и экспериментальный Unity-проект.

| Путь | Ответственность / ключевые типы |
|---|---|
| `mobile/ios/Bastion.xcodeproj/` | Нативная цель Bastion, схема Bastion; Swift 5, iOS 16+, C++17, bridging header `Bastion/LocalWorldMap.h`. |
| `mobile/ios/Bastion/BastionApp.swift`, `LauncherStore.swift` | SwiftUI, выбор сервера, каталог, ник, сохранение настроек; LauncherStore — MainActor. |
| `mobile/ios/Bastion/RoleplayView.swift` | RoleplaySession (MainActor): HTTPS-вход, polling, последовательность действий, выход; RoleplayView, HUD, Radar, OnlineWorldViewport/SceneModel, нативные диалоги и SharedDialogWebView. |
| `mobile/ios/Core/RoleplayAPI.swift` | RoleplayEndpoint, RoleplayAPI (URLSession), Codable DTO запросов и WorldSnapshot; LocalWorldPoint, BastionMapProjection, проверка диалогов и автомобилей. |
| `mobile/ios/Core/Catalog.swift`, `ServerQuery.swift` | Общий каталог ПК/Android, IPv4 UDP SAMP info query; не RakNet-сессия. |
| `mobile/ios/Core/PortWorld.swift`, `Core/Maps/`, `Bastion/PortScene.swift`, `PortView.swift` | Отдельный локальный учебный порт: геометрия, коллизии, движение, учебный автомобиль и задание. Не доказательство сетевой физики. |
| `mobile/ios/Bastion/LocalMapSession.swift`, `LocalWorldMap.h/.mm` | LocalMapReader (actor), LocalMapSession (MainActor), BastionMapFiles/Region; Objective-C++ мост из C++ моделей в SceneKit, доступ к выбранной папке карты. |
| `mobile/ios/WorldAssets/` | C++17: Catalog (PlacementCatalog.cpp), Model::decode (RenderWareModel.cpp), Asset/Placement/Mesh/Material/Frame/Atomic, AssetBytes.hpp. IPL/IDE/IMG/DFF и поиск локальных текстур. |
| `server/ios/network.cpp` | IOSNetwork (Impl::Network, INetworkComponent, CoreEventHandler), Session, onTick, SDK-диспетчеры; формирование снимков и входных sync/RPC. |
| `server/ios/transport.hpp/.cpp` | Transport, Call, Reply: HTTPS, ограниченная очередь, promise/future; сетевые worker-потоки не владеют игроками. |
| `server/ios/text.hpp`, `walk_sector.hpp` | UTF-8 ↔ CP1251 и проверка текста; серверная проверка экспериментального шага. |
| `mobile/ios/Tests/`, `UITests/`, `server/ios/verify_world.py`, `verify_station_route.py`, `tools/ios-map/`, `tools/ios-release/` | Тесты ядра, UI, временного open.mp, карты, профиля подписи/IPA. |
| `mobile/unity/` | Отдельный Unity 6.3 LTS прототип на C# (Station, StationSession, NetworkVehicle), тот же HTTPS API. Не менять его вместо нативного клиента без задачи. |

### 7.1. Стек и границы платформы

- SwiftUI + SceneKit + UIKit + Foundation/URLSession + WKWebView; C++17 используется для разбора ресурсов, Objective-C++ — для моста. Нет собственного Metal renderer, OpenGL ES игрового рендера или RakNet-клиента в нативной цели. Поддержка упакованных Android OpenGL-атрибутов в DFF-декодере — формат данных, а не работающий GLES-движок. SceneKit выбирает графический backend сам.
- `server/ios` — C++17 модуль open.mp для Windows/Linux **x86**, а не ARM64 библиотека, которую нужно линковать в IPA. Он синтезирует локальные NetworkBitStream события; клиент передаёт HTTPS JSON. Не переносить на iPhone Android JNI, ELF/libGame.so, ShadowHook/GlossHook, Android EGL/GLES или адреса функций.
- Физический iPhone — ARM64, Mach-O, AOT/подписанный исполняемый код. Симулятор — другая платформа (архитектура зависит от Mac). Обычное подписанное приложение не должно рассчитывать на JIT, произвольные executable mappings, RWX или изменение подписанных страниц. Не добавлять jailbreak, обход подписи, инъекции или приватные API. Не придумывать offsets/хуки; в текущей нативной архитектуре они не требуются.
- ARM64 не равен 32-битному SDK: не использовать размеры указателя, long, bool, bitfield, sizeof(GLM) или невыравненные reinterpret_cast в сетевом формате. Для внешних бинарных данных — проверка границ/переполнения, fixed-width типы, явное чтение байтов/мемкопирование в выровненные объекты. Не сериализовать C++ объекты сырым memcpy.
- Никаких чужих бинарников/ресурсов в IPA без подтверждённых прав; сохранять собственную реализацию. Существующий Android upstream и его лицензии — см. `mobile/ios/ANDROID-PORT.md`; не копировать Android APK как iOS-клиент.

### 7.2. Потоки, владение и жизненный цикл

- Сервер: `Transport` принимает HTTPS на listener и worker pool; под mutex кладёт shared_ptr<Call> в очередь. `IOSNetwork::onTick` забирает batch и единственный выполняет join, perform, sync, snapshot, drop и обращения к ICore/IPlayer/IVehicle, Session и Pawn RPC. Не вызывать SDK из worker, не удерживать mutex во время game callback или future.wait. Сохранять deadline, shutdown и обработку rejected callbacks.
- Клиент: `@MainActor` для RoleplaySession, LauncherStore и LocalMapSession; обновления @Published, UI и присоединение SceneKit узлов — на соответствующем UI/scene-владельце. URLSession async, блокирующий DNS/UDP — в detached background task. Не блокировать main ожиданием сети.
- LocalMapReader — actor для сериализации чтения карты и построения региона, начальное индексирование в detached task. Не менять один SCNNode из двух потоков; готовые регионы передавать владельцу сцены, не продолжать изменять их из фоновой задачи. Соблюдать lifetime C++ объектов и security-scoped URL; отмена, UUID selection и generation защищают от устаревших результатов.
- `RoleplaySession.busy` и generation предотвращают параллельные действия и перезапись состояния старым poll. Сохранять проверку sequence/revision, прекращать движение при ошибке/уходе в фон, завершать сессию. Не повышать частоту действий в обход server rate limit.
- SceneKit: open.mp X/Y — плоскость, Z — высота; локальная сцена X = dx, Y = dz, Z = -dy. Не смешивать с системой координат учебного порта; сохранять floating origin, интерполяцию, лимиты геометрии/текстур и fallback.

### 7.3. Конвенции и запреты

- Сохраняй стиль ближайшего кода: Swift — типизированные DTO, guard, async/await и actor isolation; C++ — RAII, const, std::optional, std::vector, std::uint*_t, проверка ошибок и конечности чисел; Objective-C++ — тонкий мост, не второй сетевой клиент. Не вводить глобальное состояние, сырые owning pointers и новые зависимости без необходимости.
- UTF-8 для исходников iOS/C++/Markdown; Pawn .pwn/.inc строго CP1251 как выше. Изменения сетевого контракта проверять одновременно в RoleplayAPI.swift, network.cpp, transport.cpp, тестах и PROTOCOL.md; не менять ID/ширину/порядок полей по аналогии с другим клиентом.
- Сервер авторитетен для аккаунта, спавна, позиции, HP, брони, машин, инвентаря, checkpoint и наград. Не создавать альтернативную БД, не доверять координатам/скорости/ID выбранной машины из запроса, не пропускать Pawn callbacks или ограничения стриминга/мира/интерьера.
- Ходьба и езда iOS включены по умолчанию в обычном RP-мире (`BASTION_IOS_WALK` / `BASTION_IOS_DRIVE`). Не выключать их и не ослаблять проверку сектора ради обхода. Не обходить TLS/ATS, не отключать проверку сертификатов, не логировать токены, пароли, закрытые ключи, содержимое Actions secrets.
- Не менять рабочие карту/архив/секреты, серверный endpoint/порты, `rp.db`, PC/Android transport, закреплённые версии SDK и release/* без отдельной задачи. Общие ассеты использовать из существующих путей; не дублировать их в репо. Не считать экспериментальный Unity клиент заменой нативного.
- Не трогать игровой код в задачах только по документации. Сохранять прежние разделы корневого AGENTS.md. PR должен содержать только заявленные файлы.

### 7.4. Сборка и приёмка

- Ядро: `swift test --package-path mobile/ios` (SwiftPM tools 5.9, macOS 12+/iOS 16+, тесты ядра работают и на Linux). Это не сборка UI, SceneKit или Objective-C++ моста.
- Mac: открыть `mobile/ios/Bastion.xcodeproj`, схема Bastion; `xcodebuild -project mobile/ios/Bastion.xcodeproj -scheme Bastion -showdestinations`, затем test с доступным iOS Simulator destination. Архив: `xcodebuild archive -project mobile/ios/Bastion.xcodeproj -scheme Bastion -configuration Release -destination 'generic/platform=iOS' -archivePath /tmp/Bastion.xcarchive CODE_SIGNING_ALLOWED=NO`. Для установки нужен подписанный IPA, Team/provisioning и корректный bundle ID; см. tools/ios-release/README.md. Не считать unsigned IPA пригодным для установки.
- `.github/workflows/bastion-ios.yml`: Linux Swift tests, macOS simulator UI test и unsigned архив. `ios-testflight.yml` — подпись/экспорт/TestFlight; не запускать публикацию без задачи.
- `server/ios/CMakeLists.txt`: CMake >=3.22, C++17, OpenSSL, Threads, OMP-SDK и OMP-Network; open.mp v1.6.7.3218, SDK 08cc69a32d96c0eb8fe063d26c78259e54ca853f, network dc3eac9d5dc30f96edcf4e7e64f33d8c241d49ff; httplib/json загружаются с SHA256. Windows Win32 ClangCL/vcpkg x86-windows-static-md, Linux x86 -m32 с i386 OpenSSL. Точные команды и артефакты — bastion-ios-server.yml и bastion-ios-linux.yml.
- Минимальная проверка сетевых правок: Swift tests, сборка компонента нужной ABI, verify_world.py на одноразовом open.mp с отдельно скомпилированным Pawn и временной БД. Карта: ios-map-inventory.yml и tools/ios-map tests; не включать закрытый архив в логи или артефакт.
- Приёмка на настоящем iPhone + наблюдатель ПК/Android: вход, авторизация, спавн, чат/команды/диалоги, отображение игроков/машин, сравнение карты и изолированные тесты ходьбы/транспорта. Отдельно фиксировать результат каждого теста, ошибки, версию устройства/сервера. Не выдавать наличие кода или зелёный unit-test за подтверждение полноценного игрового клиента.
