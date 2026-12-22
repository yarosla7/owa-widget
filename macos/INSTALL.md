# OWA Widget Installation

Choose the latest stable macos-vX.Y.Z archive from [fork releases](https://github.com/yarosla7/owa-widget/releases). Install OWAWidget.app in Applications. Leave Gatekeeper enabled. After the first signed installation use Settings → About → Update.

## If the menu bar icon doesn't appear

The app process may launch but its icon can be hidden by macOS (menu bar overflow on notch displays, third-party utilities, etc.). On every launch OWA Widget writes a diagnostic log to:

```text
~/Library/Application Support/OWAWidget/diagnostic.log
```

Open it directly to see what happened:

```bash
open ~/Library/Application\ Support/OWAWidget/diagnostic.log
```

If you can see the icon, right-click it → **Copy diagnostics** copies the same report to the clipboard. Attach the contents to a bug report.

---

# Установка OWA Widget

Выберите стабильный выпуск macos-vX.Y.Z в [релизах форка](https://github.com/yarosla7/owa-widget/releases). Перенесите OWAWidget.app в Applications. При блокировке остановите установку. Для следующих обновлений выберите «Настройки → О приложении → Обновить».

## Если иконка в строке меню не появилась

Процесс приложения может запуститься, но иконку может скрыть macOS (переполнение строки меню на дисплеях с notch, сторонние утилиты управления menu bar и т. п.). При каждом запуске OWA Widget пишет диагностический лог:

```text
~/Library/Application Support/OWAWidget/diagnostic.log
```

Откройте файл напрямую:

```bash
open ~/Library/Application\ Support/OWAWidget/diagnostic.log
```

Если иконка всё-таки видна — правый клик по ней → **Скопировать диагностику** кладёт тот же отчёт в буфер обмена. Приложите содержимое к багрепорту.
