# OWA Widget

![OWA Widget: встречи из Exchange / OWA в строке меню macOS](docs/images/readme-hero.png)

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](#требования)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange)](DEVELOPMENT.md)
[![Latest release](https://img.shields.io/github/v/release/yarosla7/owa-widget?label=latest%20release)](https://github.com/yarosla7/owa-widget/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

**OWA Widget** показывает ближайшие встречи из Microsoft Exchange / OWA прямо в строке меню macOS и помогает подключаться к Teams, Zoom, Webex, Google Meet и другим звонкам в один клик.

## Что умеет

- Показывает ближайшие встречи в компактном popover из строки меню.
- Отображает день как таймлайн, включая пересекающиеся и параллельные встречи.
- Находит ссылку подключения в поле встречи, локации и описании.
- Распознает Teams, Zoom, Webex, Google Meet, KTalk и другие платформы.
- Показывает локальные уведомления до начала встречи.
- Поддерживает несколько Exchange / OWA аккаунтов.
- Хранит пароли только в macOS Keychain.
- Проверяет подпись обновления после подтверждения.

## Требования

| Что нужно | Версия |
|---|---|
| macOS | 13 Ventura или новее |
| Exchange / OWA | Exchange 2016, 2019 или Exchange Online |
| Доступ к серверу | Напрямую или через корпоративный VPN |

## Установка

Откройте [релизы форка](https://github.com/yarosla7/owa-widget/releases) и выберите стабильный тег macos-vX.Y.Z. Если подписанного архива для Mac ещё нет, дождитесь первого выпуска. Распакуйте архив и перенесите OWAWidget.app в Applications. Если система блокирует запуск, остановитесь и проверьте подпись.

После запуска OWA Widget появится в строке меню. Иконки в Dock нет, приложение работает только как menu bar app.

## Первый запуск

1. Нажмите на иконку OWA Widget в строке меню.
2. Откройте **Настройки**.
3. На вкладке **Аккаунты** нажмите **+**.
4. Укажите имя аккаунта, URL OWA-сервера, email и пароль.
5. Нажмите **Проверить подключение**.
6. Сохраните аккаунт и разрешите уведомления, когда macOS спросит об этом.

URL OWA-сервера обычно совпадает с адресом корпоративной почты в браузере:

```text
https://mail.company.com
https://owa.company.com
https://outlook.company.com
```

Если Exchange доступен только из внутренней сети, перед синхронизацией подключитесь к корпоративному VPN.

## Обновления

Выберите «Настройки → О приложении → Обновить» и подтвердите версию. [Подробности проверки](../updates/README.md).

## Частые вопросы

**Где взять URL OWA-сервера?**

Используйте адрес, по которому вы открываете корпоративную почту в браузере. Если сомневаетесь, спросите IT-отдел.

**Нужен ли VPN?**

Если Exchange / OWA доступен только из корпоративной сети, да. Приложение должно видеть тот же сервер, что и браузер.

**Где хранится пароль?**

Пароль сохраняется в macOS Keychain. Он не хранится в открытом виде в файлах репозитория или настроек.

**Почему macOS блокирует первый запуск?**

Остановите установку и проверьте подпись.

**Почему у встречи нет кнопки подключения?**

Кнопка появляется, когда приложение находит ссылку на звонок в данных встречи. Проверьте, что организатор добавил ссылку в описание, локацию или отдельное поле онлайн-встречи.

## Диагностика

При каждом запуске OWA Widget пишет короткий лог лайфцикл-событий (запуск, появление иконки в строке меню, состояние аккаунтов, ошибки синхронизации). Лог не содержит названий встреч, email-адресов или паролей — только метаданные.

Файлы находятся здесь:

```text
~/Library/Application Support/OWAWidget/diagnostic.log           # текущая сессия
~/Library/Application Support/OWAWidget/diagnostic.previous.log  # предыдущая сессия
```

**Если иконка в строке меню видна:** правый клик по иконке → **Скопировать диагностику**. Содержимое окажется в буфере обмена.

**Если иконки нет:** откройте файл напрямую. В Finder нажмите `⌘⇧G` и вставьте путь:

```text
~/Library/Application Support/OWAWidget/diagnostic.log
```

Или из терминала:

```bash
open ~/Library/Application\ Support/OWAWidget/diagnostic.log
```

Прикрепите содержимое к багрепорту — этого обычно достаточно, чтобы понять, на какой стадии запуска что-то пошло не так.

## Разработка

Информация для разработчиков вынесена в [DEVELOPMENT.md](DEVELOPMENT.md): сборка из исходников, XcodeGen, архитектура, релизная упаковка и GitHub release flow.

## English

**OWA Widget** is a macOS menu bar app that shows upcoming meetings from Microsoft Exchange / OWA and helps you join Teams, Zoom, Webex, Google Meet, and other calls in one click.

### Features

- Compact menu bar popover with upcoming meetings.
- Day timeline with overlapping and parallel meetings.
- Join link detection in the meeting field, location, and body.
- Platform recognition for Teams, Zoom, Webex, Google Meet, KTalk, and more.
- Local notifications before meetings start.
- Multiple Exchange / OWA accounts.
- Password storage in macOS Keychain.
- Manual signed updates from the fork.

### Requirements

| Requirement | Version |
|---|---|
| macOS | 13 Ventura or later |
| Exchange / OWA | Exchange 2016, 2019, or Exchange Online |
| Network access | Direct access or corporate VPN |

### Installation

Choose a stable macos-vX.Y.Z tag in [fork releases](https://github.com/yarosla7/owa-widget/releases). Extract the archive and move OWAWidget.app to Applications. Stop if the system blocks the launch.

OWA Widget will appear in the macOS menu bar. It has no Dock icon.

### First setup

1. Click the OWA Widget menu bar icon.
2. Open **Settings**.
3. Go to the **Account** tab and click **+**.
4. Enter display name, OWA server URL, email, and password.
5. Click **Test Connection**.
6. Save the account and allow notifications when macOS asks.

Your OWA server URL is usually the same address you use for corporate webmail:

```text
https://mail.company.com
https://owa.company.com
https://outlook.company.com
```

If Exchange is only available inside the corporate network, connect to VPN before syncing.

### Updates

Use Settings → About → Update and confirm the version.

### FAQ

**Where do I find my OWA server URL?**

Use the same address you open corporate webmail with in the browser. Ask your IT department if you are not sure.

**Do I need VPN?**

If Exchange / OWA is only available from the corporate network, yes. The app must be able to reach the same server as your browser.

**Where is my password stored?**

The password is stored in macOS Keychain. It is not stored as plain text in repository or settings files.

**Why does macOS block the first launch?**

Stop and check the package signature.

**Why is there no Join button for a meeting?**

The button appears when the app finds a meeting link in the event data. Check that the organizer included the link in the body, location, or online meeting field.

### Diagnostics

On every launch OWA Widget writes a short lifecycle log (boot, menu bar icon appearance, account state, sync errors). The log contains no meeting titles, email addresses, or passwords — only metadata.

Files live here:

```text
~/Library/Application Support/OWAWidget/diagnostic.log           # current session
~/Library/Application Support/OWAWidget/diagnostic.previous.log  # previous session
```

**If the menu bar icon is visible:** right-click the icon → **Copy diagnostics**. The full report lands on the clipboard.

**If the icon is missing:** open the file directly. In Finder press `⌘⇧G` and paste the path:

```text
~/Library/Application Support/OWAWidget/diagnostic.log
```

Or from the terminal:

```bash
open ~/Library/Application\ Support/OWAWidget/diagnostic.log
```

Attach the contents to your bug report — usually enough to pinpoint what stage of launch failed.

### Development

Developer documentation lives in [DEVELOPMENT.md](DEVELOPMENT.md): source builds, XcodeGen, architecture, release packaging, and the GitHub release flow.

## License

[MIT](LICENSE)
