# Прямая ходьба через open.mp на локальном стенде

`DirectWalk` — изолированный эксперимент Unity + C++17. Адрес задан в коде как 127.0.0.1. Стенд использует один локальный профиль Bastion_Lab и свой одноразовый `walk.pwn`. Нет входа в RP-аккаунт, диалогов, стриминга мира, карт, коллизий и синхронизации с наблюдателем. В сборке SwiftUI и в обычном режиме Unity остаётся HTTPS. Установка на iPhone и подключение к Bastion Peace здесь не проверяются.

## Протокол стенда

* Транспорт — [клиент openmultiplayer/RakNet](https://github.com/openmultiplayer/RakNet/tree/b4d5d68169f235ea9ac69181ad5b57f7140dcfbb). Зависимость собирается отдельно. Перед распространением проверить права на включение библиотеки в приложение. Бинарники не входят в репозиторий и архив нативного клиента.
* После принятия соединения идут RPC 25, 139, 128, 129, 52. Клиент ждёт разрешение спавна и первую позицию RPC 12 от тестового режима. Форматы сверены с [core.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/core.hpp) и [class.hpp](https://github.com/openmultiplayer/open.mp/blob/v1.6.7.3218/Shared/NetCode/class.hpp).
* Пакет 207 занимает 69 байт с ID. Оси стика ограничены единичным кругом, кодируются в диапазоне ±128. При движении интервал от 33 мс, отпускание сразу, нулевой ввод повторяется через 100 мс. Через 150 мс без нового кадра Unity ввод обнуляется. Сессия завершается при отсутствии подтверждённой позиции более 2 с после спавна.
* Только тестовый Pawn интегрирует оси со скоростью до 3 м/с и шагом до 50 мс. Позиция в пакете повторяет последнее значение сервера. Стенд использует фиксированные параметры персонажа. Переносить эту модель на RP-сервер без обработки его реального состояния нельзя.
* В Unity точка входа служит началом координат. Сетевым объектом владеет один фоновый поток, перенос координат в сцену происходит в Update. После паузы нужен нейтральный ввод.

## Воспроизведение на Windows x64

Из корня репозитория, с CMake 3.22+, Visual Studio C++, Python 3.10+ и официальным [архивом open.mp v1.6.7.3218](https://github.com/openmultiplayer/open.mp/releases/download/v1.6.7.3218/open.mp-win-x86.zip) в `openmp.zip`. SHA256 архива закреплён в `.github/workflows/ios-direct-walk.yml`.

```powershell
git clone https://github.com/openmultiplayer/RakNet.git ../raknet-lab
git -C ../raknet-lab checkout b4d5d68169f235ea9ac69181ad5b57f7140dcfbb
cmake -S mobile/ios/DirectWalk -B ../walk-build -A x64 "-DRAKNET_DIR=$PWD/../raknet-lab"
cmake --build ../walk-build --config Release
python mobile/ios/DirectWalk/verify.py openmp.zip ../walk-build/Release/walk-probe.exe
python mobile/ios/DirectWalk/verify.py openmp.zip ../walk-build/Release/BastionDirect.dll --unity "C:/Program Files/Unity/Hub/Editor/6000.6.12f1/Editor/Unity.exe"
```

Скрипт компилирует Pawn, запускает отдельный open.mp на свободном локальном порту и проверяет порядок событий CONNECT → REQUEST → SPAWN → FORWARD → TURN → STOP. Во втором запуске он создаёт временную копию проекта Unity с флагом `BASTION_DIRECT_LAB`, проверяет смещение и паузу в PlayMode. XML результата и лог остаются в текущем каталоге. При ручной сборке порт берётся из `BASTION_LAB_PORT` или 17777.

## Проверка iOS

Команды кросс-сборки для iOS 16 ARM64 находятся в workflow `ios-direct-walk.yml`. Для экспериментальной статической линковки в экспорт Unity нужны обе библиотеки, `libBastionDirect.a` и `libraknet.a`. C# использует `__Internal` на iOS. Тестовый сервер на ПК недоступен с физического iPhone по 127.0.0.1. Сценарий проверяет сборку библиотек и отдельно сетевой обмен на Windows.
