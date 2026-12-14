# OWA Widget

Календарь Exchange и OWA в строке меню macOS и в области уведомлений Windows. Статистика открывается в компактном виджете. Счётчики приглашений и пересечений можно включить в настройках.

## Скачать

[Релизы для Windows и macOS](https://github.com/yarosla7/owa-widget/releases) появятся после проверки сборок. Сейчас доступны исходники. Кнопка **Code → Download ZIP** скачивает проект для разработки.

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

Автообновление из исходного проекта отключено. Документация и файлы выпуска в каталоге macos унаследованы от исходного проекта, их ссылки на выпуски относятся к нему. Для этого репозитория канал обновлений macOS ещё не настроен.

[Лицензия MIT, Ilya Bazhenov](macos/LICENSE)
