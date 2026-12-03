# Bastion RP на iPhone

Распакуй весь комплект на Mac. Проект в `mobile/ios/Bastion.xcodeproj` использует общие ресурсы из соседних папок.

## Запуск на своём телефоне

1. Открой проект в Xcode, добавь свой Apple Account в настройках Xcode и подключи iPhone.
2. У цели **Bastion** в **Signing & Capabilities** выбери свою **Team**. Если идентификатор занят, укажи уникальный Bundle Identifier.
3. Выбери схему **Bastion**, свой iPhone и нажми **Run**. При запросе на телефоне разреши режим разработчика.

Учебный порт открывается из лаунчера. Для входа в RP нужен доступный с телефона HTTPS-адрес модуля BastionIOS. Настройка ПК описана в `server/ios/README.md`.

## Подписанный IPA для тестеров

Для экспорта нужны Xcode 16 или новее с активной командой Apple Developer Program, доступ к профилям и сертификату распространения. Открой терминал в корне распакованного комплекта и укажи свои значения. Для способа `registered` заранее зарегистрируй телефоны тестеров в команде Apple.

```bash
bash tools/ios-release/export-ipa.sh registered TEAM_ID BUNDLE_ID 3 "$HOME/Desktop/Bastion-devices-3"
```

Команда сохраняет подписанный `Bastion-registered.ipa` в новую папку. Для TestFlight замени `registered` на `testflight` и укажи новую папку. Выбери Bundle ID приложения из App Store Connect и свободный номер сборки. Экспорт сохраняет `Bastion-testflight.ipa` локально. Загрузи файл в App Store Connect через Transporter, затем назначь сборку группе в TestFlight.

Скрипт использует учётную запись в Xcode, проверяет подпись приложения, срок и назначение встроенного профиля, команду, Bundle ID и номер сборки. Закрытые ключи остаются в связке ключей Mac.

## TestFlight из GitHub Actions

Для выпуска без локальной сборки создай приложение в App Store Connect и настрой один раз секреты репозитория. `APPLE_CERTIFICATE_P12_BASE64` содержит экспортированный сертификат **Apple Distribution** с закрытым ключом в P12 (base64), `APPLE_CERTIFICATE_PASSWORD` — пароль этого P12. `APPLE_APPSTORE_PROFILE_BASE64` содержит профиль **App Store Connect** в base64 для того же сертификата и точного Bundle ID. Подготовь командный API-ключ App Store Connect с доступом к загрузке сборок. Запиши идентификаторы в `ASC_KEY_ID` и `ASC_ISSUER_ID`, а содержимое P8 в base64 — в `ASC_API_KEY_BASE64`. Эти данные вводятся владельцем в настройках GitHub.

В **Actions → Bastion TestFlight → Run workflow** выбери **main** и укажи новый номер сборки. Облачный Mac соберёт приложение, проверит подпись и передаст IPA в App Store Connect. После обработки у Apple назначь сборку группе в TestFlight. Для внешних тестеров может потребоваться бета-проверка Apple. Ссылку приглашения создаёт владелец группы. Участники устанавливают Bastion через TestFlight.
