# OWA Widget

Календарь Exchange и OWA в строке меню macOS и в области уведомлений Windows. Статистика открывается в компактном виджете. Счётчики приглашений и пересечений можно включить в настройках.

## Скачать

**Windows** · [Скачать для Intel и AMD (x64)](https://github.com/yarosla7/owa-widget/releases/latest/download/OWA-Widget-Setup-x64.exe) · [Скачать для ARM64](https://github.com/yarosla7/owa-widget/releases/latest/download/OWA-Widget-Setup-arm64.exe)

[Последняя версия для Windows](https://github.com/yarosla7/owa-widget/releases/latest) · [Контрольные суммы SHA-256](https://github.com/yarosla7/owa-widget/releases/latest/download/SHA256SUMS.txt)

Установщик подписан самоподписанным сертификатом. Windows может показать неизвестного издателя. При блокировке обратитесь к администратору. Перед обновлением закройте виджет в трее. Удалять прежнюю версию не нужно.

В разделе **Настройки → Обновления** можно проверить версию вручную или включить «Уведомлять о новых версиях». Виджет проверяет GitHub при запуске и затем не чаще раза в сутки. Установку запускает пользователь.

**macOS 13 и новее** · [Стабильная версия 1.0.53 (35) для Apple Silicon и Intel](https://github.com/yarosla7/owa-widget/releases/tag/macos-manual-v1.0.53) · [Скачать ZIP](https://github.com/yarosla7/owa-widget/releases/download/macos-manual-v1.0.53/OWAWidget-v1.0.53-macos.zip) · [Контрольная сумма SHA-256](https://github.com/yarosla7/owa-widget/releases/download/macos-manual-v1.0.53/SHA256SUMS.txt)

С версии 1.0.52 и более ранних версий перейдите на 1.0.53 вручную один раз. Сверьте SHA-256, сохраните копию предыдущего приложения, закройте виджет и замените `OWAWidget.app` в «Программах». В 1.0.53 (35) и новее откройте «Настройки → Обновления» для проверки следующих выпусков. Общая ссылка GitHub Latest предназначена для Windows.

| Платформа | Код | Основа |
| --- | --- | --- |
| Windows x64 и ARM64 | [windows](windows/) | [win-owa-widget 1.10.0](https://github.com/dmitrbrvsk/win-owa-widget/tree/v1.10.0) |
| macOS 13 и новее | [macos](macos/) | [mac-owa-widget 1.0.48](https://github.com/ilyabazhenov/mac-owa-widget/tree/v1.0.48) |

Это самостоятельные версии виджета. Корпоративные интеграции и установщики здесь не распространяются. Если вы пользуетесь корпоративной сборкой, обновляйте её через ваш канал поставки.

## Windows

[Разработка и проверка Windows](windows/README.md) · [Лицензия MIT, Dmitry Borovskiy](windows/LICENSE) · [Лицензии зависимостей](windows/THIRD_PARTY_NOTICES.txt)

## macOS

Нужны Swift 6 и инструменты разработчика Apple. Из корня репозитория выполните команды по очереди.

```sh
cd macos
make test
make bundle
```

Команда `make bundle` собирает отдельное приложение OWA Planner. Для проверки с действующим профилем используйте `make bundle-live`. Результат появится в `Build/Live/OWAWidget.app`. Перед запуском закройте предыдущую копию виджета.

Виджет скачивает ZIP после подтверждения и проверяет его подпись Ed25519, целостность, версию и архитектуры. Замену приложения вы завершаете в Finder. [Как работает проверка обновлений](updates/finder-macos.md). Сборка имеет локальную подпись ad hoc без Developer ID и нотариализации Apple. Если macOS блокирует запуск, верните предыдущую версию и оставьте системную защиту включённой.

[Лицензия MIT, Ilya Bazhenov](macos/LICENSE)
