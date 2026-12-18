# PROTOCOL.md — сетевой контракт Bastion iOS v1

Снимок `main` на 07.12.2026: `95ff3a87c15384787cd4f98ca88bbc4161f93c16`. Компонент BastionIOS 0.2.0. Документация статического аудита; не сертификат прохождения тестов на iPhone.

## 1. Какой протокол действительно используется

Отдельный [стенд прямой ходьбы](mobile/ios/DirectWalk/README.md) проверяет Unity и RakNet на 127.0.0.1 с тестовым Pawn или временной копией RP. В RP-сценарии есть диалоги 61/62, окончание наблюдения 124 и чтение позиции второго игрока из серверного пакета 207. Он не входит в нативную цель Bastion и не меняет контракт v1.

Нативный iOS-клиент НЕ реализует RakNet handshake, UDP игровую сессию SA-MP, reliability/ordering/ACK или прямой обмен ID_PLAYER_SYNC/ID_VEHICLE_SYNC с сервером. Он использует собственный HTTPS JSON API. UDP используется только для запроса статуса сервера. На стороне open.mp компонент BastionIOS создаёт обычного игрока через SDK, синтезирует входные события legacy 0.3.7 и превращает состояние SDK/часть исходящих RPC в JSON.

```text
iOS SwiftUI / RoleplaySession
    | HTTPS POST /bastion/v1/* (JSON UTF-8, TCP)
    v
Transport (TLS workers -> bounded queue)
    | Call + promise/future
    v
IOSNetwork::onTick (open.mp main thread)
    | requestPlayer / receive(id, NetworkBitStream, rpc)
    v
open.mp core + Pawn RP -> SDK snapshot + captured RPC
    | JSON reply
    v
iOS SceneKit / HUD / chat

PC/Android <-> open.mp legacy RakNet UDP (existing separate network)
iOS -> UDP SAMP 'i' query -> open.mp status only
```

Источники: [RoleplayAPI.swift](mobile/ios/Core/RoleplayAPI.swift), [RoleplayView.swift](mobile/ios/Bastion/RoleplayView.swift), [ServerQuery.swift](mobile/ios/Core/ServerQuery.swift), [network.cpp](server/ios/network.cpp), [transport.cpp](server/ios/transport.cpp), [transport.hpp](server/ios/transport.hpp), [text.hpp](server/ios/text.hpp).

## 2. HTTPS: фактический wire contract iPhone ↔ BastionIOS

Все операции POST, Content-Type application/json, тело — JSON object. Ответ 200 JSON; ошибки — HTTP status + {"error":"текст"}. Кроме join, нужен Authorization: Bearer <64 hex chars> (32 random bytes OpenSSL RAND_bytes); для прежних клиентов сессия привязана к адресу подключения. Клиент использует только HTTPS origin, запрещает redirects, cookies/cache/credential storage. Для обычных адресов URLSession использует системное TLS-доверие и таймауты запроса 8 с и ресурса 12 с. Для https://46.174.52.245:25016 на Apple действует отдельное соединение Network.framework с TLS 1.3, проверкой адреса, срока и SHA-256 сертификата Peace, таймаутом 8 с на обмен. Запросы идут последовательно, тела ответов ограничены 1 МиБ и требуют Content-Length. После потери ответа клиент сверяет sequence через state перед следующим действием. Стандартный listener 127.0.0.1:8443 с обязательными PEM cert/key; внешний хост/порт задаёт оператор, не hardcode.

| Endpoint (под /bastion/v1/) | JSON request | Ответ 200 | Статус |
|---|---|---|---|
| join | nick:string, serverPassword:string, installation:string UUID, signedRequests?:bool | {token:string,signingKey?:string,state:WorldSnapshot} | Реализован: requestPlayer, peer connect, ChooseClass(0); аккаунт проверяет Pawn через dialog. |
| state | {} | WorldSnapshot | Реализован: polling состояния, без изменения sequence. |
| dialog | id:int, revision:int, sequence:int, row:int, accepted:bool, text:string | WorldSnapshot | Реализован: активный ID и revision, RPC 62. |
| chat | text:string, sequence:int | WorldSnapshot | Реализован: RPC 101 или 50 для строки с '/'. |
| move | dx:number, dy:number, sequence:int | WorldSnapshot | Направление в мировых XY, длина 0..1. (0,0) останавливает движение. |
| key | key:string (Alt/H/F/Y/N), sequence:int | WorldSnapshot | Нажатие на один игровой тик, отпускание на следующем. Общие правила sequence, повторов и интервала 150 мс. Требуются canKey и отсутствие диалога. |
| drive | action:string (enter/enter_passenger/step/exit), dx:number, dy:number, sequence:int | WorldSnapshot | enter выбирает машину на сервере. step задаёт руль dx и педаль dy, независимо в [−1,1]. (0,0) отпускает управление. enter_passenger выбирает свободное место от 1 до вместимости модели. exit доступен обоим. |
| leave | {} | {} | Реализован: peer disconnect, удаление сессии. |

Swift DTO: JoinRequest, EmptyRequest, DialogRequest, ChatRequest, MoveRequest, DriveRequest, GameLogin, EmptyResponse, WorldSnapshot, GameFailure. JSON numbers не являются C++ packed ABI; nullable и отсутствующие optional поля допускаются только там, где Swift-модель optional.

**Ограничения:** JSON body ≤4096 bytes; очередь ≤32, worker pool 3–6 (queue 32), deadline Call 4 с, server read/write 5 с, keep-alive max 15; ≤32 iOS-сессий, общий max_players также действует. Ник 6–24 bytes по [A-Z][a-z]+_[A-Z][a-z]+; installation UUID; повтор join с IP <2 с — 429, таблица ограничена 512 IP, очистка через 10 с. Idle timeout 35 с. State/leave не требуют sequence. Для actions: sequence == current+1, повтор current >0 возвращает snapshot без повторной обработки; иное — 409; минимальный интервал 150 мс для действий кроме move и drive/step. Это не гарантия атомарного отката Pawn при частично выполненном ошибочном действии. Клиент инкрементирует sequence, игнорирует устаревший poll по generation/sequence. Диалоги дополнительно проверяют revision, row от -1 до 32766; cancel списка без выбора может быть преобразован в row=0. Текст — UTF-8 в JSON, CP1251 в Pawn, до 128 представимых байт, без управляющих символов/непредставимого Unicode; пустой chat запрещён.

При `signedRequests=true` сервер выдаёт в ответе на `join` отдельный случайный `signingKey` (32 байта в виде 64 hex-символов). Клиент хранит ключ в памяти до выхода. Каждый последующий запрос, включая `state` и `leave`, содержит заголовок `X-Bastion-Proof: <counter>.<mac>`. Ключ HMAC-SHA256 — 64 ASCII-байта самой строки `signingKey`. Сообщение — UTF-8 `bastion/v1/<operation>\n<counter>\n` и точные байты JSON из HTTP-запроса. MAC передаётся в нижнем hex. Счётчик запросов растёт от 1, записывается десятичными цифрами без ведущих нулей и действует независимо от игрового `sequence`. Пропуски разрешены. Повтор или устаревший счётчик получает 409, неверная или отсутствующая подпись получает 401.

Подписанный запрос с разрешённого нового IP продолжает ту же сессию. Сохраняются персонаж, состояние диалога и порядок действий. Peer open.mp хранит адрес входа, модуль проверяет блокировки на адресе входа, текущем и новом адресах. Поле `networkChanges` в собственном снимке считает принятые смены адреса. Если сервер не выдал ключ, клиент использует прежний протокол.

Если действующий токен сессии без подписей приходит с другого IP, сервер отвечает HTTP 401 с полем `reason` равным `address_changed` и закрывает это HTTP-соединение. Сессия остаётся привязана к исходному IP, таймер простоя продолжает идти. Клиент приостанавливает ввод и запрашивает только `state` через 1, 2 и 4 секунды до первого успешного ответа. Повтор действий исключён. Обычный 401 завершает сессию сразу. При 403 на `move` клиент запрашивает актуальное состояние, поскольку после спавна мог открыться диалог.

HTTP: 400 invalid JSON/fields/input, 401 expired/kicked session, 403 forbidden (ban, пароль, тестовый режим, состояние), 409 conflict/rejected action/sequence, 429 rate limit, 503 queue/capacity/timeout/shutdown. Неизвестный путь не зарегистрирован; ветка perform также содержит 404.

### 2.1. WorldSnapshot

| Объект | Поля (типы JSON) |
|---|---|
| WorldSnapshot | nick:string; spawned:bool; x,y,z:number; dialog:object/null; messages:string[]; nearby:object[]; sequence:int; canKey:bool; canMove:bool; money:int; health,armour:number; vehicles:object[]; gps:object/null; checkpoint,raceCheckpoint:object/null; virtualWorld,interior:int; drive:object; heading:number/null; skin:int |
| GameDialog | id,revision,style:int; title,body,first,second:string |
| NearbyPlayer | id:int; name:string; x,y,z:number; heading:number/null; skin:int; vehicleID,seat:int/null |
| NearbyVehicle | id,model:int; x,y,z,angle:number; occupied:bool; health:number/null; color1,color2:int/null (необязательные индексы open.mp 0–255, основной и дополнительный цвет из getColour, при отсутствии используется запасной цвет соответствующего материала) |
| GPSWaypoint | x,y,z:number |
| GameCheckpoint | x,y,z,radius:number; inside:bool |
| VehicleControlState | canEnter,canControl:bool; canEnterPassenger:bool?; seat:int? (0 водитель, ≥1 пассажир); vehicleID:int/null |

Swift поддерживает отсутствие ряда новых полей для старых ответов: id/z/heading/skin/vehicleID/seat у NearbyPlayer, occupied/health у NearbyVehicle, money/canKey/canMove (legacy testWalking)/health/armour/vehicles/gps/checkpoint/raceCheckpoint/virtualWorld/interior/drive (legacy testDrive)/heading/skin у WorldSnapshot. Серверный spawned включает Spawned/OnFoot/Driver/Passenger. Nearby: максимум 48, тот же мир/интерьер, уже streamed-in, расстояние ≤80 м; машины — ближайшие 48, только видимые, живые, не respawning. Клиент дополнительно проверяет конечность, ID моделей 400–611, дедупликацию и радиус ≤81 м. Позиция, витальные показатели и checkpoint берутся из SDK, не присылаются клиентом как авторитетные. Сообщения — последние 24 строки, не очередь гарантированной доставки; цвет RPC 93 не передаётся, RPC 101 добавляет имя отправителя.

В покое клиент запрашивает state через секунду после ответа, рядом с игроками и в транспорте без активного диалога через 250 мс; при активном джойстике — последовательные move с задержкой 90 мс (drive — 80 мс, старый testDrive — 300 мс) после запроса. В фоне останавливает движение и завершает сессию. Координаты open.mp XYZ (Z вверх), SceneKit relative XYZ = (dx,dz,-dy). GPS слот 99/type 41; checkpoints читаются из IPlayerCheckpointData, не из сетевых RPC, полученных телефоном.

## 3. UDP query (не RakNet)

`ServerQuery.request/parse/read`: IPv4 UDP, SAMP info opcode 'i' (105). Ответ начинается с тех же 11 bytes, далее password byte 0/1, players/capacity u16 LE, три строки с u32 LE length: hostname, gamemode, language. Парсер проверяет длины/echo/players≤capacity, декодирует UTF-8 или Windows-1251, использует hostname и локально измеренный RTT. DNS и poll блокирующие, выполнять вне UI. Default poll timeout 1800 мс после DNS.

```cpp
#include <cstdint>
#include <cstddef>
#include <limits>
#pragma pack(push, 1)
struct SampInfoRequest {
    char magic[4];         // SAMP
    std::uint8_t ipv4[4]; // network address octets
    std::uint16_t portLE; // 2 bytes little-endian
    std::uint8_t opcode;  // 105
};
struct SampInfoResponsePrefix {
    SampInfoRequest echo;
    std::uint8_t password;
    std::uint16_t playersLE, capacityLE;
    // u32 LE len + raw hostname; repeat for gamemode, language
};
#pragma pack(pop)
static_assert(sizeof(SampInfoRequest) == 11);
static_assert(sizeof(SampInfoResponsePrefix) == 16);
```

## 4. Внутренние SA-MP/open.mp packets (client semantics → server handlers)

Это payload, который серверный компонент **сам** записывает в NetworkBitStream. ID передаётся отдельным аргументом receive(..., id, bs, false); нет leading ID, playerID или RakNet frame. Не копировать эти форматы в парсер iPhone. Сверено с [open.mp v1.6.7.3218 core.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/core.hpp), [vehicle.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/vehicle.hpp) и [закреплённым bitstream.hpp](https://github.com/openmultiplayer/open.mp-network/blob/dc3eac9d5dc30f96edcf4e7e64f33d8c241d49ff/bitstream.hpp).

| ID | Название в Bastion / распространённое название | Статус |
|---|---|---|
| 207 (0xCF) | OnFoot / ID_PLAYER_SYNC, SDK PlayerFootSync | Реализована серверная idle sync с подтверждением заданной сервером позиции/HP/брони/поворота; движение с серверными velocity и heading. |
| 200 (0xC8) | DriverSync / ID_VEHICLE_SYNC, SDK PlayerVehicleSync | Посадка, подтверждение состояния водителя, непрерывная синхронизация на игровом тике и выход. |
| 211 | ID_PASSENGER_SYNC | Входная пассажирская синхронизация на тике, координаты машины из SDK. |
| 209 | ID_UNOCCUPIED_SYNC | Нет входной реализации. |
| прочие (aim/bullet/trailer/spectator и др.) | legacy packets | Не генерируются BastionIOS; прямого RakNet dispatch на iPhone нет. |

### 4.1. Точные byte layouts

Входной payload 211 занимает 24 байта без ID. Порядок little-endian.

| Смещение | Поле |
|---|---|
| 0 | u16 vehicleId |
| 2 | u8: seat в битах 0–5, driveBy и cuffed в битах 6–7 равны нулю |
| 3 | u8: weaponId в битах 0–5, additionalKey в битах 6–7 |
| 4, 5 | health и armour, по одному u8 0..100 |
| 6, 8, 10 | u16 leftRight, upDown, keys |
| 12, 16, 20 | float32 X, Y, Z машины |

В 207, 200 и 211 Alt устанавливает keys=1024, H=2, F=16. Y и N кодируются в additionalKey значениями 1 и 2. open.mp восстанавливает KEY_YES и KEY_NO для Pawn. На следующем тике keys и additionalKey обнуляются. Старые серверы могут опускать canKey, seat и canEnterPassenger.

Ниже — **документационные** C++ представления payload, восстановленные из sendOnFoot/sendDriver и сверенные с read() закреплённого NetCode. Это не существующие packed structs проекта: текущий код использует последовательные writeUINT*, writeFLOAT, writeVEC*. Для поддерживаемых x86/ARM64 little-endian, float IEEE-754 binary32; quaternion raw W,X,Y,Z. Никаких C++ bool, pointers, compiler-dependent bitfields или aligned GLM types в wire layout. Не разыменовывать packed поля как выровненные ссылки, не заменять явный bitstream write/read кастом. Размеры не включают transport headers.

```cpp
#include <cstdint>
#include <cstddef>
#include <limits>
static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);
#pragma pack(push, 1)
struct Vec3Wire { float x, y, z; };
struct QuatWire { float w, x, y, z; };

struct OnFootPayload { // 207, 68 bytes
    std::uint16_t leftRight, upDown, keys; // 0,2,4
    Vec3Wire position;                    // 6
    QuatWire rotation;                    // 18
    std::uint8_t health, armour;          // 34,35
    std::uint8_t weaponAdditionalKey;     // 36 (weapon & 63)
    std::uint8_t specialAction;           // 37 (zero)
    Vec3Wire velocity;                    // 38 (zero)
    Vec3Wire surfingOffset;               // 50 (zero)
    std::uint16_t surfingId;              // 62 (zero)
    std::uint16_t animationId;            // 64 (zero)
    std::uint16_t animationFlags;         // 66 (zero)
};

struct DriverPayload { // 200, 63 bytes
    std::uint16_t vehicleId;               // 0
    std::uint16_t leftRight, upDown, keys; // 2,4,6
    QuatWire rotation;                    // 8
    Vec3Wire position;                    // 24
    Vec3Wire velocity;                    // 36 (server velocity, GTA units)
    float vehicleHealth;                  // 48
    std::uint8_t health, armour;          // 52,53 (each 0..100)
    std::uint8_t weaponAdditionalKey;     // 54 (weapon & 63)
    std::uint8_t siren, landingGear;      // 55,56 (zero)
    std::uint16_t trailerId;              // 57 (zero)
    std::uint32_t hydraThrustAngle;        // 59 (zero)
};
#pragma pack(pop)
static_assert(sizeof(Vec3Wire) == 12 && sizeof(QuatWire) == 16);
static_assert(sizeof(OnFootPayload) == 68);
static_assert(offsetof(OnFootPayload, rotation) == 18);
static_assert(offsetof(OnFootPayload, animationFlags) == 66);
static_assert(sizeof(DriverPayload) == 63);
static_assert(offsetof(DriverPayload, health) == 52);
static_assert(offsetof(DriverPayload, hydraThrustAngle) == 59);
```

OnFoot health/armour clamp 0..255; driver clamps finite values 0..100. Оба используют **два u8**: readCompressedPercentPair() в закреплённом network читает два байта. writeCompressedPercentPair() — другой, исходящий формат (два nibble в одном байте). Не менять один на другой. Исходящие legacy 207/200 имеют ID + playerID, сжатые quaternion/velocity, bit flags, а 200 ещё u16 vehicle health; приведённые structs для них неверны. BastionIOS::sendPacket/broadcastPacket только пропускают out dispatch (при dispatch=true), не доставляют эти пакеты телефону. getStatistics() возвращает {}, getPing() — 0, update() пустой.

## 5. RPC: полный список явной обработки в network.cpp

Направление дано относительно игрового SDK, а не HTTP-клиента. IN = синтезируется receive(..., rpc=true); OUT = capture() после out dispatch. ID может совпадать у разных направлений и иметь разный layout. SDK получает ID отдельно.

| RPC ID | Направление | Payload / что использовано | Статус |
|---|---|---|---|
| 128 ChooseClass | IN | u16 classId=0 | join |
| 52 Spawn | IN | пусто (0 bytes) | sync при spawnOrdered |
| 62 DialogAnswer | IN | i16 id, u8 accepted, i16 row, dynStr8 text | реализован |
| 50 ChatCommand | IN | dynStr32 text | реализован, ведущий '/' |
| 101 Chat | IN | dynStr8 text | реализован |
| 26 EnterVehicle | IN | u16 vehicleId, u8 passenger (0 водитель, 1 пассажир) | повторная проверка машины и свободного места после Pawn |
| 154 ExitVehicle | IN | u16 vehicleId | изолированный тест |
| 129 RequestSpawn | OUT | u32 allow, 1 или 2 → spawnOrdered | реализован захват разрешения; IN request не генерируется |
| 124 Spectate | OUT | u32 enable, 0 → spawnOrdered | захват выключения spectate, не полный spectator mode |
| 61 Dialog | OUT | только ++revision; активный диалог из IPlayerDialogData | реализован через SDK, не binary decode |
| 12 SetPos | OUT | 3×float32 position | реализован |
| 13 SetPosZ | OUT | 3×float32 position | реализован |
| 14 Health | OUT | float32 health | реализован |
| 19 Facing | OUT | float32 angle | реализован |
| 66 Armour | OUT | float32 armour | реализован |
| 56 SetMapIcon | OUT | u8 slot, 3×float32 pos, u8 type, u32 RGBA, u8 style | частично: первые 14 bytes, только slot99/type41; цвет/стиль игнорируются |
| 144 RemoveMapIcon | OUT | u8 slot | только 99 |
| 93 ClientMessage | OUT | u32 RGBA, dynStr32 message | текст, цвет не сохраняется |
| 101 Chat | OUT | u16 sender, dynStr8 message | реализован |
| 159 SetVehiclePosition | OUT | u16 vehicleID, vec3 position | завершение вождения при переносе активной машины |
| 24 SetVehicleParams | OUT | u16 vehicleID, params | замки, в том числе индивидуальные |
| 71 RemovePlayerFromVehicle | OUT | пусто | флаг driveExitOrdered при вождении |

Все прочие RPC не интерпретируются capture(); sendRPC/broadcastRPC могут возвратить успех после dispatch, но не отправляют сырой RPC в приложение. Например, ответ ChooseClass 128 не декодируется; сведения спавна берутся из SDK. Полного набора legacy RPC на iPhone нет.

### 5.1. Packed RPC headers

dynStr8 = u8 длина + ровно N байт текста, dynStr32 = u32 LE длина + N байт. Без NUL. Для динамических частей структура описывает только фиксированный prefix; пустой payload — ноль байт, не sizeof(empty struct).

```cpp
#include <cstdint>
#pragma pack(push, 1)
struct ChooseClassIn { std::uint16_t classId; };
struct DialogAnswerPrefix {
    std::int16_t id;
    std::uint8_t accepted;
    std::int16_t row;
    std::uint8_t length;
    // length bytes CP1251
};
struct ChatInPrefix { std::uint8_t length; };
struct CommandInPrefix { std::uint32_t length; };
struct EnterVehicleIn { std::uint16_t vehicleId; std::uint8_t passenger; };
struct ExitVehicleIn { std::uint16_t vehicleId; };
struct SpawnPermissionOut { std::uint32_t allow; };
struct SpectateOut { std::uint32_t enable; };
struct SetPositionOut { float x, y, z; };
struct ScalarOut { float value; }; // health, armour, angle
struct MapIconOut {
    std::uint8_t slot;
    float x,y,z;
    std::uint8_t type;
    std::uint32_t rgba;
    std::uint8_t style;
};
struct RemoveMapIconOut { std::uint8_t slot; };
struct ClientMessageOutPrefix { std::uint32_t rgba, length; };
struct ChatOutPrefix { std::uint16_t sender; std::uint8_t length; };
struct ShowDialogOutPrefix { std::int16_t id; std::uint8_t style; };
#pragma pack(pop)
static_assert(sizeof(ChooseClassIn)==2 && sizeof(DialogAnswerPrefix)==6);
static_assert(sizeof(ChatInPrefix)==1 && sizeof(CommandInPrefix)==4);
static_assert(sizeof(EnterVehicleIn)==3 && sizeof(ExitVehicleIn)==2);
static_assert(sizeof(SpawnPermissionOut)==4 && sizeof(SpectateOut)==4);
static_assert(sizeof(SetPositionOut)==12 && sizeof(ScalarOut)==4);
static_assert(sizeof(MapIconOut)==19 && sizeof(RemoveMapIconOut)==1);
static_assert(sizeof(ClientMessageOutPrefix)==8 && sizeof(ChatOutPrefix)==3);
static_assert(sizeof(ShowDialogOutPrefix)==3);
```

ShowDialog (61) в upstream после prefix: dynStr8 title, dynStr8 first, dynStr8 second, WriteCompressedStr(body) — битовый компрессор, не packed C++ строка. BastionIOS его не декодирует. Сверка: [class.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/class.hpp), [dialog.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/dialog.hpp). В capture()/sent() Span size интерпретируется как число бит и округляется до bytes для NetworkBitStream; не менять эту конвенцию на основании sizeof(struct).

## 6. Реализация и ограничения gameplay

| Возможность | Статус по исходникам |
|---|---|
| Join / регистрация / авторизация / выбор места спавна / выход | Реализованы через существующие SDK/Pawn callbacks и диалоги; пароль игрового аккаунта не отдельный REST login. |
| Чат, команды, HUD, инвентарь | Реализованы через RPC и snapshots. /invlist — Pawn, клиент не владеет предметами; HTML для стилей 0/2/4/5 с ограничениями, password/input/inventory native; -bui/custom HUD пока не поддержан. |
| Движение своего игрока в обычном мире | На игровом тике до 3 м/с, поворот до 540°/с, dt ограничен 50 мс. Через 380 мс без ввода — стоп. Повтор sequence не продлевает движение. |
| Доступность ходьбы | Включена по умолчанию, BASTION_IOS_WALK=0 отключает. Требуются Spawned/OnFoot, controllable, отсутствие диалога и ожидающих spawn/position. BASTION_IOS_WALK_SECTOR принимает пути JSON через точку с запятой. В пределах сетки своего мира и интерьера проверяются опора и препятствия. Вне покрытия сохраняется текущий серверный Z, стены и перепады там не моделируются. |
| Другие игроки/машины | Снимки видимых SDK сущностей, 3D/radar и интерполяция. Состояние и место пассажира берутся из SDK. |
| Вождение | BASTION_IOS_DRIVE=0 отключает. Сервер выбирает ближайшее видимое живое авто без водителя и прицепа в пределах 3 м в том же мире/интерьере. Проверяет замок и повторяет выбор после RPC 26. На тике dt ≤50 мс, вперёд до 20 м/с, назад до 5 м/с, разгон 6 м/с², торможение 14 м/с². Через 380 мс без ввода включается торможение. Выход через RPC 154 и 207. |
| Опора авто | В сетке проверяется весь путь с запасом 2,5 м, перепад до 0,32 м и сохранение клиренса. Вне покрытия сохраняется серверная Z. |
| Совместимость | Новый клиент принимает drive и прежний testDrive. Новый сервер публикует только drive. Старый клиент сохраняет остальные возможности без кнопок экспериментального вождения. |
| Полноценная синхронизация транспорта, пассажиров, стрельбы, анимаций, физики GTA и массовой карты | Не реализована как сетевой игровой клиент. Локальный учебный порт и Unity прототип не заменяют эти функции. |
| Сетевые stats/ping/raw outbound packets | Заглушки/dispatch-only; UDP query RTT отдельно. |

Клиент посылает намерение, не позицию, скорость, здоровье, автомобиль ID или размер шага. Серверные ограничения и проверки Pawn обязательны.

## 7. Тестирование и известные границы аудита

- `swift test --package-path mobile/ios`: Core DTO, UDP query, каталог, координаты, локальный порт. `UITests` — симулятор.
- `server/ios/verify_world.py`: временный open.mp с Pawn, регистрация/спавн/чат, видимость и тест транспорта, при наличии сектора — ходьба. `verify_station_route.py` и инструменты карты — отдельные проверки. Workflows bastion-ios-server.yml / bastion-ios-linux.yml / bastion-ios.yml.
- При изменении форматов — сверить read/write upstream, добавить golden payload fixtures и assert размера/offset, проверить отказ при неверных длинах/sequence и повторном действии; не менять закреплённый SDK без повторной ABI-проверки. Два процента здоровья/брони особенно важны.
- Этот аудит прочитал исходники и закреплённые определения протокола; не запускал Xcode, open.mp, физический iPhone или тесты. Размеры выше вычислены из порядка записи, а не из сетевого capture; C++ примеры служат документацией и не добавлены в игровой код. Производственная работоспособность и соответствие реальной карте требуют отдельной проверки.

Ссылки на сборку: [iOS README](mobile/ios/README.md), [server README](server/ios/README.md), [CMakeLists.txt](server/ios/CMakeLists.txt), [AGENTS.md](AGENTS.md).
