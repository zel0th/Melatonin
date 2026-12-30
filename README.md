# Melatonin

<img src="docs/icon-preview.svg" alt="Melatonin capsule icon preview" width="96">

**Русский** · [English below](#english)

Утилита для macOS с нативным меню и настройками на SwiftUI. Управление сеансами предотвращения сна, триггеры, горячие клавиши и безопасное извлечение выбранных внешних томов перед сном. Независимый проект, не использует исходный код Amphetamine или Jettison.

## Функционал предпросмотра

- Ручные сеансы на время, бессрочно или до закрытия выбранного запущенного приложения, таймер, удержание дисплея; пользовательские условия по приложению, источнику питания, экрану, простою, времени и томам.
- Системные IOKit assertions, настройка предельного заряда, локальные уведомления и история сеансов.
- Полноэкранное изменяемое окно настроек, запуск сеанса при старте и пробуждении, ограничение при нагреве и режиме энергосбережения, приоритет триггеров по порядку, временная пауза.
- Горячие клавиши через публичный API Carbon, запуск при входе через ServiceManagement, автоматическая светлая/тёмная тема.
- Опциональный встроенный модуль управления дисками (отключён по умолчанию, отдельный SwiftPM target `MelatoninDisks`): явно выбранные внешние локальные тома: безопасное размонтирование без force перед сном, опционально при выключении экрана; повторное подключение по UUID после пробуждения. USB/Thunderbolt и другие физические шины проверяются по данным системы. Неизвестные/виртуальные/системные тома исключаются.
- Опциональная периодическая активность только на чтение выбранного файла.
- Меню строки состояния раскрывается вниз; при нехватке высоты верхний блок управления сеансом остаётся видимым, а нижняя часть прокручивается.
- Собственный значок приложения: двухцветная капсула на фоне вечернего градиента. Иконка состояния в строке меню сохраняет прежнюю настройку.
- Русская и английская локализации.

### Локальная автоматизация

Ссылки отключены по умолчанию. При явном включении можно использовать `melatonin://end`, `melatonin://pause?minutes=15`, `melatonin://resume`, `melatonin://signal?name=work&ttl=60` (только для заранее настроенного триггера, TTL 1–3600 секунд); отдельный переключатель разрешает `melatonin://start?minutes=60` (0 — бессрочно, максимум 1440). Ссылки не выполняют shell-команды, не работают с файлами и не управляют дисками. Команда `end` останавливает текущий сеанс; совпадающий активный триггер может начать новый. Чтобы этого не было, сначала приостановите триггеры. В правилах доступны группы «Все условия/Любое условие»; старые одиночные правила сохраняются.

### Скриншоты

Реальные нативные экраны Melatonin на macOS 27. Статистика показана на демонстрационных данных; модуль дисков в примере включён для показа настроек.

| Меню строки состояния | Сеансы |
| --- | --- |
| <img src="docs/screenshots/ru/menu.png" alt="Ручной сеанс и таймер" width="270"> | <img src="docs/screenshots/ru/settings.png" alt="Настройки сеансов и питания" width="700"> |

**Встроенный опциональный модуль дисков**

![Настройка управления дисками](docs/screenshots/ru/extensions.png)

**Статистика сеансов**

![Обзор статистики на демонстрационных сеансах](docs/screenshots/ru/statistics.png)

### Безопасность и ограничения

Предпросмотр, не готовый к эксплуатации на важных дисках без проверки. Не подключайте диски с единственными копиями данных для теста. Настройте и сначала проверьте каждый том вручную. Не извлекаем диск принудительно, не снимаем блокировки процессов, не устанавливаем root helper, не отключаем защиту macOS. Системный сон не всегда можно задержать; размонтирование отдельного тома не гарантирует безопасность отключения кабеля. Перед отключением извлекайте весь физический диск средствами macOS. Повторное подключение только томов, успешно размонтированных Melatonin, при совпадении UUID и текущего IOKit registry ID. При таймауте или несовпадении состояния операция помечается как неизвестная; автоматический повтор блокируется до ручной проверки. После перезапуска приложения незавершённые операции требуют ручной проверки. Некоторые APFS, зашифрованные, виртуальные, сетевые тома могут не поддерживаться; сетевой NAS, Time Machine, принудительное закрытие приложений и аппаратное поведение при закрытии крышки не проверены и не включены в обещания предварительной версии. Режим закрытой крышки, заставка и блокировка управляются macOS; Melatonin не переопределяет системную защиту.

Сборка: `swift test`, `bash scripts/package.sh` на macOS с Xcode. CI целится в Xcode 27 и Apple Silicon. Артефакт с ad hoc подписью, без нотаризации; Developer ID планируется отдельно. Репозиторий MIT, без телеметрии.

## English

Melatonin is an independent open-source macOS menu bar utility combining timed, indefinite and app-lifetime awake sessions, conditional triggers, keyboard shortcuts, optional drive activity, and safe unmount/remount of explicitly selected external local volumes. Resizable and full-screen native SwiftUI settings, English and Russian localization, system appearance, local statistics, no telemetry. Optional drive-management module is disabled by default (separate SwiftPM target). The status menu expands downward and scrolls its body when vertical space is limited, keeping the session control header pinned. A distinct two-tone capsule app icon uses native ICNS sizes; the existing configurable menu-bar status glyph stays unchanged.

This is a **preview**, not a claim of full equivalence or physical sleep/eject verification. No forced unmount, root helper, internal or system disks, or bypass of macOS closed-lid and security policy. Busy volumes remain mounted. Test with disposable media first. Before disconnecting a cable, eject the whole physical disk using macOS; unmounting one sibling volume is insufficient. A timed-out or unverified operation is marked unknown and cannot retry automatically until the user checks it. Remount receipts bind to the same attached IOKit media and do not survive restart. Unsupported, ambiguous, or unknown disks fail closed. Network shares and Time Machine are not automated in this preview. Build and unit-test with SwiftPM; package using the included script on a macOS ARM64 host. CI builds with Xcode 27. Preview binary is ad hoc signed, not notarized. MIT.


### Local automation

Disabled by default. With explicit opt-in, local URL commands `end`, `pause?minutes=15`, `resume`, and `signal?name=work&ttl=60` are supported under the `melatonin://` scheme; a separate setting allows `start?minutes=60` (0 means indefinitely, max 1440). Signals must match a configured trigger and expire within 1–3600 seconds. URLs cannot run scripts, access files, or control disks. `end` stops the current session; a matching active trigger can start another. Pause triggers first if that is not desired. Triggers support flat all/any groups and migrate older single-condition rules.

### Screenshots

Native macOS 27 views from the actual application. Statistics use synthetic demo sessions; the optional disk module is enabled in the demonstration.

| Menu bar | Session defaults |
| --- | --- |
| <img src="docs/screenshots/en/menu.png" alt="Manual session and timer" width="270"> | <img src="docs/screenshots/en/settings.png" alt="Session and power settings" width="700"> |

**Optional built-in disk module**

![Disk management settings](docs/screenshots/en/extensions.png)

**Session statistics**

![Session statistics with synthetic demo data](docs/screenshots/en/statistics.png)
