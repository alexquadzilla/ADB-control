# 📚 Полная инструкция по использованию скриптов LED-экрана

**Актуально на 8 декабря 2026 года.** Учитывает все исправления, подтверждённые тестами на устройстве.

---

## 📖 Содержание

1. [О системе](#1-о-системе)
2. [Состав файлов](#2-состав-файлов)
3. [Критические правила и форматы](#3-критические-правила-и-форматы)
4. [Быстрый старт](#4-быстрый-старт)
5. [Подключение к устройству](#5-подключение-к-устройству)
6. [Скрипты на устройстве](#6-скрипты-на-устройстве)
7. [Скрипты управления](#7-скрипты-управления)
8. [Скрипты обслуживания](#8-скрипты-обслуживания)
9. [Скрипты диагностики](#9-скрипты-диагностики)
10. [Типовые сценарии](#10-типовые-сценарии)
11. [Как работает система изнутри](#11-как-работает-система-изнутри)
12. [Устранение проблем](#12-устранение-проблем)
13. [Карта диагностики сбоев](#13-карта-диагностики-сбоев)
14. [Безопасность: что защищено, а что нет](#14-безопасность-что-защищено-а-что-нет)
15. [Регламент эксплуатации](#15-регламент-эксплуатации)
16. [Приложения](#16-приложения)

---

## 1. О системе

### 1.1 Назначение

Автономное обслуживание парка рекламных LED-экранов на Android без физического выезда на объект.

| Задача | Кто решает |
|---|---|
| Восстановление сети при сбое | `network_watchdog.sh` — перезагрузка до 3 раз |
| Освобождение места на накопителе | `cache_cleaner.sh` — по расписанию + при заполнении 90% |
| Автозапуск после любой перезагрузки | `led_monitor.rc` + `led_startup.sh` |
| Закрытие неаутентифицированного ADB по сети | `led_startup.sh` (сторож) + `harden.bat` |
| Выборочное обновление файлов без переустановки | `exchange.bat` |
| Сбор логов и диагностика | `collect_logs.bat`, `full_logger.bat` |

### 1.2 Целевое железо

| Параметр | Значение |
|---|---|
| Платформа | Amlogic t982 |
| ОС | Android 11 |
| Тип сборки | **`userdebug`** |
| SELinux | **`Permissive`** (сбрасывается при загрузке) |
| Root | `adb root` работает **всегда** |
| Плеер | `com.signage.player` |
| Накопитель | `/data` ≈ 24 ГБ |

### 1.3 Принципиальные ограничения

> ⚠️ **`adb root` на `userdebug` заблокировать программно невозможно.** Свойства `persist.adb.root` и `service.adb.root` игнорируются демоном `adbd`. Проверено на устройстве.

Следствия:
- Любой с USB-кабелем и разрешённой отладкой получает root
- Защита строится на **закрытии сетевого канала** + **физическом контроле USB**
- Скрипт `root_access.sh` из ранних версий **удалён** как создающий ложное чувство безопасности

### 1.4 Android-приложение LED Control (альтернатива bat-скриптам)

В папке [`LedControl/`](LedControl/) — Android-приложение (Kotlin / Jetpack Compose) для обслуживания
экрана со смартфона: дашборд, действия, логи, установка, терминал, диагностика, обновление скриптов с
GitHub. Поддерживает классический порт 5555 и Wireless Debugging (TLS + сопряжение по коду).
**Установка — через 5555; TLS — для управления, когда 5555 закрыт сторожем.** Возможности, сборка и
FAQ — в [`LedControl/README.md`](LedControl/README.md). Скрипты устройства в `LedControl/app/src/main/assets/scripts/`
идентичны эталонным в корне.

---

## 2. Состав файлов

```
C:\Users\User\Desktop\platform-tools\
├── adb.exe
└── led_setup\
    ├── _adb_target.bat           ← общий модуль выбора устройства
    ├── install.bat               ← установка
    ├── uninstall.bat             ← удаление
    ├── reinstall.bat             ← переустановка
    ├── deploy.bat                ← install + check + harden
    ├── check.bat                 ← диагностика состояния
    ├── harden.bat                ← ЗАВЕРШЕНИЕ обслуживания
    ├── enable_network_adb.bat    ← ВХОД в обслуживание
    ├── collect_logs.bat          ← сбор логов
    ├── exchange.bat              ← выборочная замена файлов
    ├── exchange_diff.ps1         ← движок diff для exchange
    ├── network_watchdog.sh       ← [на устройство] мониторинг сети
    ├── cache_cleaner.sh          ← [на устройство] очистка кэша
    ├── led_startup.sh            ← [на устройство] автозапуск + сторож ADB
    ├── led_monitor.rc            ← [на устройство] init-сервис
    └── full_logs\
        ├── full_logger.bat       ← расширенная диагностика
        └── trig_monitor.ps1      ← триггер-монитор инцидентов
```

**17 файлов.** Дополнительно создаются рабочие папки: `exchange_backup\`, `uninstall_backup\`, `logs_*\`.

### 2.1 Что удалено из проекта

| Файл | Причина |
|---|---|
| `root_access.sh` | На `userdebug` не блокирует root — иллюзия защиты |
| `startdsp_append.txt` | Модификация `startdsp.rc` не работает — init не исполняет shell-строки в `.rc` |
| Правки `init.amlogic.rc` | Заменены отдельным `led_monitor.rc` — безопаснее |

---

## 3. Критические правила и форматы

### 3.1 Форматы файлов

| Тип | Переносы | Кодировка |
|---|---|---|
| `.bat` | **CRLF** (Windows) | UTF-8 без BOM |
| `.ps1` | **CRLF** | UTF-8 без BOM |
| `.sh`, `.rc` | любые | любые |

`.sh` и `.rc` можно держать в CRLF — `install.bat` и `exchange.bat` **нормализуют их в LF и снимают BOM на ПК перед загрузкой**. Ручной `adb push` требует `sed` после загрузки.

**Проверка в Notepad++:** `Правка` → `Преобразование формата` → нужный формат.
**Проверка в VS Code:** индикатор `LF`/`CRLF` в правом нижнем углу.

### 3.2 Контракт `%ADB%` — главное правило batch

`_adb_target.bat` устанавливает `ADB` **с кавычками**:
```bat
set ADB="%ADB_EXE%" -s "%DEV%"
```

**✅ Можно** — прямые команды:
```bat
%ADB% shell "getprop init.svc.led_monitor"
%ADB% root
%ADB% pull /data/local/tmp/scripts/watchdog.log out.txt
```

**❌ Нельзя** — `%ADB%` внутри `for /f`:
```bat
for /f %%a in ('%ADB% shell "pgrep -f watchdog"') do ...
```
Вложенные кавычки ломают парсер: `'...adb.exe" -s "..." shell "pgrep' is not recognized`.

**✅ Правильно** — через временный файл:
```bat
"%ADB_EXE%" -s "%DEV%" shell "команда" > "%TEMP%\out.txt" 2>nul
set "VAL="
for /f "usebackq tokens=1" %%a in ("%TEMP%\out.txt") do set "VAL=%%a"
del "%TEMP%\out.txt" >nul 2>&1
```

### 3.3 Остальные правила batch

| Правило | Почему |
|---|---|
| Обнулять переменную перед `set /p` | Если файл пуст, `set /p` **не меняет** значение — остаётся прошлое |
| Сравнивать через `findstr`, не `if "%V%"=="X"` | Вывод adb содержит CR — сравнение строк ломается |
| Не использовать вложенные блоки `if (...) else (...)` | Парсер ломается на спецсимволах. Использовать `goto` |
| `2>/dev/null` **внутри** кавычек shell | `2>nul` внутри кавычек создаёт файл `nul` на устройстве |
| `2>nul` **вне** кавычек | Корректный Windows-редирект |
| `>file echo value`, не `echo value>file` | Цифра перед `>` трактуется как номер потока: `echo ...5555>f` обрежет адрес |
| Одинарный `$` в `sed 's/\r$//'` | В batch `$` не служебный, `$$` не нужно |
| `exit /b 0` в конце каждого `.bat` | Иначе вызывающий скрипт получит ненулевой errorlevel |
| Не использовать `!` в device-side командах | Delayed expansion съедает `*[!0-9]*` |
| `timeout /t N` не работает при перенаправленном stdin | Завершается сразу, паузы пропускаются. В install/deploy паузы через `ping -n N+1 127.0.0.1` |

### 3.4 Что нельзя удалять на устройстве

| Путь | Содержимое | Последствия удаления |
|---|---|---|
| `/data/data/com.signage.player/files/content_cache/` | **Ролики для оффлайн-показа** | Плеер перестаёт показывать рекламу, помогает только переустановка |
| `/data/data/com.signage.player/databases/` | Плейлисты, расписания, конфигурация (133 МБ) | Потеря настроек |
| `/data/data/com.signage.player/shared_prefs/` | Настройки, токены | Потеря авторизации |
| `/data/local/tmp/scripts/` | Сами скрипты | Система перестаёт работать |
| `/init.rc`, `init.amlogic.rc` | Загрузочная конфигурация | Bootloop |

`cache_cleaner.sh` использует `-maxdepth 2`, что физически не позволяет зайти внутрь `files/`.

---

## 4. Быстрый старт

### 4.1 Первое развёртывание экрана

```cmd
cd C:\Users\User\Desktop\platform-tools\led_setup

:: 1. Подключить USB-кабель, разрешить отладку на экране
:: 2. Установка
install.bat usb

:: 3. Проверка
check.bat usb

:: 4. Завершить обслуживание — закрыть порт 5555
harden.bat usb
```

Всё. Экран работает автономно.

### 4.2 Что должно быть в выводе `check.bat`

```
[3] Проверка версий:
  [OK] watchdog: PID-контроль [5]
  [OK] watchdog: sync перед reboot [3]
  [OK] watchdog: ротация лога в цикле [3]
  [OK] watchdog: поддержка Ethernet [1]
  [OK] cleaner: рабочий find -exec sh -c [3]
  [OK] startup: сторож порта 5555 [2]
  [OK] startup: не трогает Wireless Debugging
  [OK] rc: без oneshot

[4] PID-файлы и живость процессов:
  Watchdog: жив - PID 3760
  Cleaner: жив - PID 3761

[11] Статус сервиса init:
  init.svc.led_monitor: running

ИТОГ: все проверки пройдены
```

Если есть пометки `[!!]` — на устройстве не эталонная версия файла. Обновите: `exchange.bat usb 1,2,3,4`.

---

## 5. Подключение к устройству

Все `.bat` принимают адрес в **едином формате**.

| Команда | Результат |
|---|---|
| `check.bat` | Меню выбора USB / Wi-Fi |
| `check.bat usb` | Первое найденное USB-устройство |
| `check.bat YS05M18250903000557` | Конкретный USB serial |
| `check.bat wifi` | Запросить IP интерактивно |
| `check.bat 192.168.1.2` | Wi-Fi, порт 5555 |
| `check.bat 192.168.1.2:42395` | Wi-Fi, указанный порт |

### 5.1 Два разных механизма сетевого ADB

| | Классический ADB | Wireless Debugging |
|---|---|---|
| Управление | `persist.adb.tcp.port`, `service.adb.tcp.port` | `settings global adb_wifi_enabled` |
| Порт | фиксированный **5555** | **случайный**, меняется при каждом рестарте adbd |
| Авторизация | нет — кто угодно в сети | код сопряжения + TLS |
| Наша политика | ❌ **закрыт** | ✅ **оставлен под вашим контролем** |

### 5.2 Как найти порт Wireless Debugging без экрана

```cmd
adb mdns check
adb mdns services
```

Вывод:
```
adb-YS05M18250903000557-abc123   _adb-tls-connect._tcp   192.168.1.2:41234
```

Далее `adb connect 192.168.1.2:41234`. Устройство уже сопряжено — код не нужен.

**Ограничения:** mDNS должен проходить по сети (AP isolation его режет), на Windows иногда нужен Bonjour.

### 5.3 Первый запуск Wireless Debugging

```cmd
:: На экране: Настройки → Для разработчиков → Беспроводная отладка → Сопряжение по коду
adb pair 192.168.1.2:37891
:: ввести код с экрана
adb connect 192.168.1.2:41234
```

### 5.4 Важные нюансы подключения

**`adb root` меняет порт Wireless Debugging.** Наблюдалось: 42315 → 44795, 34969 → 34427. Для скриптов надёжнее USB или фиксированный 5555.

**USB-кабель отключает USB-модем.** Контроллер переключается из режима Host в Peripheral. Это архитектурная особенность, не баг. Модем на USB 2.0 перестаёт работать, пока кабель подключён к ПК.

**IP может меняться после перезагрузки (DHCP).** Решение — статический IP на экране или привязка MAC на роутере. `install.bat` умеет спросить новый адрес.

---

## 6. Скрипты на устройстве

### 6.1 `network_watchdog.sh`

**Путь:** `/data/local/tmp/scripts/network_watchdog.sh`
**Лог:** `watchdog.log` (ротация: 500 → 250 строк)
**PID:** `watchdog.pid`
**Счётчик:** `reboot_counter.txt`

#### Логика принятия решения

| Сценарий | Условие | Действие |
|---|---|---|
| **A** | Есть IPv4 на `wlan0` или `eth0` (кроме `169.254.x.x`) | Пинг `8.8.8.8`, при неудаче — `1.1.1.1`. Успех → сброс счётчиков. Неудача → +1 ошибка |
| **B** | IP только на `rndis0`/`usb0` | Режим отладки. Сброс счётчиков, **без перезагрузки** |
| **C** | Нет IP ни на одном интерфейсе | Авария. +1 ошибка → перезагрузка |
| **D** | Флаг обслуживания активен | **Полная пауза**, счётчики обнулены |

При 5 ошибках подряд → перезагрузка. Максимум 3 перезагрузки, затем лог `ЛИМИТ РЕБУТОВ` и ожидание восстановления сети.

#### Параметры

```sh
MAX_ERRORS=5           # ошибок до перезагрузки
MAX_REBOOTS=3          # максимум перезагрузок
CHECK_INTERVAL=30      # секунд между проверками
MAX_LOG_LINES=500      # порог ротации
KEEP_LOG_LINES=250     # оставить после ротации
```

#### ⚠️ Критично: режим обслуживания перед отладкой без сети

**Обычный ADB по USB не создаёт IP** на `rndis0`/`usb0` — он работает через functionfs. IP появляется только при USB-тетеринге. Значит при выключенном модеме и подключённом USB скрипт уйдёт в **сценарий C** и перезагрузит экран через ~2.5 минуты.

**Обязательно перед обслуживанием:**
```cmd
adb shell "setprop persist.led.debug 1"
```
**После обслуживания:**
```cmd
adb shell "setprop persist.led.debug 0"
```

Свойство `persist.` переживает перезагрузку. Забыли выключить — watchdog останется на паузе навсегда. `harden.bat` сбрасывает его автоматически.

Альтернатива — файл-флаг: `adb shell "touch /data/local/tmp/scripts/.debug_pause"`.

#### Защита от потери счётчика

Перед перезагрузкой выполняется `sync` — иначе запись `reboot_counter.txt` может не дописаться на флеш, лимит в 3 ребута не сработает, и получится вечный цикл.

---

### 6.2 `cache_cleaner.sh`

**Путь:** `/data/local/tmp/scripts/cache_cleaner.sh`
**Лог:** `cache_cleaner.log` (ротация: 200 → 100 строк)
**Маркеры:** `last_clean_timestamp.txt`, `last_storage_check.txt`

#### Три приоритета очистки

| № | Условие | Частота проверки | Причина в логе |
|---|---|---|---|
| 1 | `/data` заполнен ≥ 90% | раз в 24 часа | `КРИТИЧНО: /data заполнен на N%` |
| 2 | Сегодня 10 или 20 число **и** прошло > 2 суток | раз в час | `Плановая очистка (день N)` |
| 3 | Прошло > 25 суток с последней очистки | раз в час | `Страховка: ... более 25 суток` |

Приоритеты взаимоисключающие: если сработал первый, остальные не проверяются.

#### Что очищается

```sh
pm trim-caches 100G                                    # штатный API Android
find /data/data -maxdepth 2 -type d -name cache -exec sh -c 'rm -rf "$1"/*' _ {} \;
find /data/data -maxdepth 2 -type d -name code_cache -exec sh -c 'rm -rf "$1"/*' _ {} \;
find /sdcard/Android/data -maxdepth 2 -type d -name cache -exec sh -c 'rm -rf "$1"/*' _ {} \;
rm -rf /data/data/com.android.providers.downloads/cache/*
rm -rf /sdcard/etv/*                                   # неиспользуемый встроенный плеер рекламы
rm -rf /sdcard/crashlog/*
rm -rf /data/local/tmp/*.log /data/local/tmp/*.tmp     # только файлы верхнего уровня
```

> 🔴 **Исправленный баг, подтверждённый тестом.** Конструкция `find ... -exec rm -rf {}/* \;` **не работает**: `find` вызывает `execvp` без shell, поэтому `*` уходит в `rm` как литеральный символ. Тест с `TESTFILE` показал, что файл выживает. Теперь glob раскрывает `sh -c`.

#### Первая очистка срабатывает сразу

Маркера нет → `LAST_CLEAN=0` → «прошло 56 лет» → страховка. Это правильно: скрипт приводит устройство в порядок при установке, дальше ждёт 10/20 числа.

#### Лог показывает реальный эффект

```
2026-11-26 14:56:08 Страховка: прошло больше 25 дней с последней очистки
2026-11-26 14:56:13 Очистка завершена. /data занят: было 16%, стало 13%
```

---

### 6.3 `led_startup.sh`

**Путь:** `/vendor/etc/init/led_startup.sh`
**Лог:** `adb_guard.log` (только по событиям)

#### Задачи

1. **Маркер первого запуска** `.first_run_after_install` — после `install.bat` ADB не трогается, чтобы можно было проверить работу
2. **Закрытие классического порта 5555** при всех последующих загрузках
3. **Сторож** — проверка каждые 60 секунд: прошивка Amlogic сама выставляет `service.adb.tcp.port=5555`, скрипт закрывает его снова
4. **Не трогает `adb_wifi_enabled`** — Wireless Debugging остаётся под вашим контролем
5. **Запуск сервисов** через 90 секунд после загрузки
6. **Бесконечный цикл** — держит init-сервис живым, иначе init убивает всех дочерних процессов

#### Управление сторожем

```cmd
:: Пауза на время обслуживания (чтобы не рвал вашу сессию)
adb shell "touch /data/local/tmp/scripts/.adb_guard_pause"

:: Возобновить
adb shell "rm -f /data/local/tmp/scripts/.adb_guard_pause"

:: Посмотреть, что делал сторож
adb shell "cat /data/local/tmp/scripts/adb_guard.log"
```

`harden.bat` снимает флаг паузы автоматически. `enable_network_adb.bat` ставит его.

---

### 6.4 `led_monitor.rc`

```
service led_monitor /system/bin/sh /vendor/etc/init/led_startup.sh
    class main
    user root
    group root system
    seclabel u:r:su:s0
    disabled

on property:sys.boot_completed=1
    start led_monitor
```

**Ключевое: нет `oneshot`.** С `oneshot` init убивал все фоновые процессы при завершении скрипта — watchdog и cleaner не выживали после загрузки. Проверено на устройстве.

`seclabel u:r:su:s0` работает, потому что SELinux в `Permissive`. При переводе в `Enforcing` домен может отсутствовать.

**init читает `.rc` только при загрузке системы.** После замены файла нужен `adb reboot`.

---

## 7. Скрипты управления

### 7.1 `_adb_target.bat` — общий модуль

Не запускается напрямую. Вызывается из всех остальных:
```bat
call "%~dp0_adb_target.bat" "%~1"
if errorlevel 1 goto :fail
```

**Устанавливает:** `ADB_EXE`, `MODE` (usb/wifi), `DEV`, `ADB`, `IP`, `PORT`, `SERIAL`.

**Особенности:**
- Поиск `adb.exe`: рядом → `..` → `..\..` → PATH
- USB-детект через временный файл с фильтрацией сетевых устройств
- Предупреждает, если найдено несколько USB-устройств
- Ограниченный retry: 5 попыток × 2 сек (не висит бесконечно)
- Различает `unauthorized` / `offline` / нет устройства с конкретными подсказками
- **Нет `setlocal`** — иначе переменные не передадутся вызывающему скрипту

---

### 7.2 `install.bat` — установка

```cmd
install.bat usb
install.bat 192.168.1.2:5555
install.bat                      :: меню
```

#### Этапы

| Шаг | Действие |
|---|---|
| 1/7 | Подключение (retry 5 для Wi-Fi) |
| 2/7 | Получение root, переподключение |
| 3/7 | `/vendor`: remount + **тест записью**; при dm-verity — `adb remount` (overlayfs) с ребутом при необходимости; затем запрос на `disable-verity` |
| 4/7 | Загрузка 4 файлов, проверка формата, конвертация только при необходимости, chmod, маркер |
| 5/7 | Проверка файлов и формата через `od -c` |
| 6/7 | Перезагрузка для регистрации сервиса |
| 7/7 | Ожидание `boot_completed` (до 180 сек), затем повторный root с проверкой `id` (adbd сразу после ребута может быть ещё не готов повыситьcя), реальный подъём watchdog/cleaner по PID-файлам (до 150/60 сек), проверка |

#### `disable-verity` больше не запускается автоматически

Вы явно запретили эту команду после того, как экран ушёл в standby. Теперь:
1. `mount -o rw,remount /vendor` + **тест записью** (`touch`/`rm` в `/vendor/etc/init`)
2. При неудаче — `adb remount` (overlayfs **без отключения verity**); если требует ребута — перезагрузка и повторная проверка
3. Если не вышло — **запрос Y/N** с предупреждением про риск для подсветки
4. По умолчанию — не выполняется

#### После перезагрузки

- 3 попытки подключиться к исходному адресу
- Fallback на `IP:5555`
- Если не вышло — сразу запрос нового адреса (без 10 бесполезных попыток)

Сохраняет актуальный адрес в `%TEMP%\led_setup_last_target.txt` для `deploy.bat` и `reinstall.bat`.

---

### 7.3 `check.bat` — диагностика состояния

```cmd
check.bat usb
check.bat 192.168.1.2:42395
```

**Только читает, ничего не запускает и не убивает.** Автоперезапуск в старых версиях плодил дубли процессов.

#### Блоки вывода

| Блок | Что показывает |
|---|---|
| [0] | Статус root |
| [1] | Наличие и размеры 4 файлов на устройстве |
| [2] | **Формат LF/CRLF** каждого файла |
| [3] | **Маркеры эталонных версий** (10 проверок) |
| [4] | PID-файлы и живость процессов |
| [5] | **Флаги обслуживания** (`.adb_guard_pause`, `.debug_pause`, `persist.led.debug`, маркер) |
| [6–8] | Логи watchdog, cleaner, adb_guard |
| [9] | Счётчик перезагрузок |
| [10] | **Читаемые даты** маркеров (конвертация через PowerShell) |
| [11] | `init.svc.led_monitor` |
| [12] | Три свойства сетевого ADB |
| [13] | SELinux |
| [14] | Свободное место на `/data` |
| Итог | Счётчик предупреждений |

#### Маркеры версий — как ловить «загрузился старый файл»

| Маркер | Ожидание | Что проверяет |
|---|---|---|
| `WD_PIDFILE` | ≥ 1 | PID-контроль в watchdog |
| `WD_SYNC` | ≥ 1 | `sync` перед reboot |
| `WD_ROTATE` | ≥ 3 | ротация лога **внутри цикла** |
| `WD_ETH` | ≥ 1 | поддержка Ethernet |
| `WD_DEBUG` | ≥ 1 | флаг обслуживания |
| `CL_SHC` | ≥ 3 | рабочий `find -exec sh -c` |
| `CL_ROTATE` | ≥ 3 | ротация в цикле |
| `ST_GUARD` | ≥ 1 | сторож порта 5555 |
| `ST_WIFI` | **= 0** | не трогает Wireless Debugging |
| `RC_ONESHOT` | **= 0** | `oneshot` убран |

Пометка `[!!]` → на устройстве не эталонная версия.

---

### 7.4 `uninstall.bat` — удаление

```cmd
uninstall.bat usb
uninstall.bat usb --backup           :: сохранить логи и скрипты на ПК
uninstall.bat usb --reset-adb        :: + открыть порт 5555
uninstall.bat usb --yes              :: без подтверждений
```

| Флаг | Действие |
|---|---|
| `--backup` | Выгрузка в `uninstall_backup\<stamp>\` перед удалением |
| `--reset-adb` | Открывает порт **5555** (всегда, не текущий случайный) |
| `--yes` | Без подтверждений — для вызова из `reinstall.bat` |

**Удаляет:** `led_monitor.rc`, `led_startup.sh`, `/data/local/tmp/scripts/`, `exchange_backup/`
**Сбрасывает:** `persist.led.debug = 0`
**Не удаляет:** `/data/local/tmp/diag*` (диагностические папки — подсказка для ручного удаления)
**Не перезагружает** устройство.

> ⚠️ init не забывает сервис до перезагрузки. `getprop init.svc.led_monitor` может ещё показывать `stopped`. Полная очистка — после `adb reboot`.

---

### 7.5 `reinstall.bat` — полная переустановка

```cmd
reinstall.bat usb
reinstall.bat usb --skip-harden      :: оставить порт открытым
reinstall.bat usb --yes              :: без вопросов
reinstall.bat usb --no-backup        :: не сохранять логи
```

#### Этапы

1. **Удаление** — `uninstall.bat --reset-adb --yes --backup`, ожидание 30 сек
2. **Установка** — `install.bat`
3. **Диагностика** — `check.bat`
4. **Завершение обслуживания** — `harden.bat` (опционально)

Перед вызовом install **удаляет** `%TEMP%\led_setup_last_target.txt` — иначе при раннем падении прочитается адрес из прошлого запуска.

Подтверждение спрашивается **один раз** (в uninstall передаётся `--yes`).

---

### 7.6 `deploy.bat` — развёртывание без удаления

```cmd
deploy.bat usb
deploy.bat usb --skip-harden
deploy.bat usb --yes
```

Этапы: `install` → `check` → `harden`.

Перед harden deploy ждёт живые watchdog и cleaner (до 90 сек). Если сервисы не поднялись — **harden пропускается**, порт 5555 остаётся открытым: закрывать доступ к нерабочему устройству нельзя. Паузы в deploy/install работают и при перенаправленном stdin (неинтерактивный запуск).

| | `deploy.bat` | `reinstall.bat` |
|---|---|---|
| Удаляет старое | ❌ | ✅ |
| Бэкап логов | ❌ | ✅ |
| Сбрасывает счётчики | ❌ | ✅ |
| Когда использовать | Первое развёртывание, повторный прогон | Сломанная установка, конфликт версий |

---

## 8. Скрипты обслуживания

### 8.1 Пара «вход / выход из обслуживания»

Роли симметричны:

| | `enable_network_adb.bat` | `harden.bat` |
|---|---|---|
| Смысл | **ВХОД** в обслуживание | **ВЫХОД** из обслуживания |
| Сторож 5555 | ставит `.adb_guard_pause` | снимает `.adb_guard_pause` |
| Порт 5555 | открывает | закрывает сразу |
| Watchdog | опционально пауза | снимает паузу |
| Маркер первого запуска | не трогает | снимает |
| `adb_wifi_enabled` | **не трогает** | **не трогает** |
| Проверка живости процессов | нет | **есть, блокирует при риске** |

### 8.2 `enable_network_adb.bat`

```cmd
enable_network_adb.bat usb
enable_network_adb.bat usb --port=5556
```

1. Root
2. Ставит `.adb_guard_pause` — **без этого сторож закроет порт через ≤60 сек**
3. Спрашивает, приостановить ли watchdog (Enter = N). Отвечайте `Y`, если модем будет выключен
4. Открывает порт (по умолчанию 5555)
5. Перезапускает adbd, показывает IP, пробует подключиться

> ⚠️ Ответили `Y` и забыли запустить `harden.bat` — watchdog останется на паузе **навсегда**. Скрипт предупреждает об этом в финальном выводе.

### 8.3 `harden.bat`

```cmd
harden.bat usb
harden.bat 192.168.1.2:5555
harden.bat usb --force               :: обойти проверку живости
```

1. Root
2. Проверка watchdog и cleaner по PID-файлам
3. Проверка `led_startup.sh` (наличие сторожа) и `led_monitor.rc`
4. **При проблеме — предупреждение и требование подтверждения.** Не даст закрыть доступ к нерабочему устройству
5. Снимает все флаги обслуживания, `persist.led.debug = 0`
6. Закрывает порт 5555 (три свойства)
7. Перезапускает adbd **последней командой**

#### Зачем нужен, если сторож есть в `led_startup.sh`

Сторож закрывает порт в течение ≤60 секунд автоматически. Уникальная ценность `harden.bat`:
- **Одна команда** вместо двух ручных `adb shell` — меньше шансов забыть снять флаг
- **Проверка живости** перед закрытием — страховка от «закрыл доступ к сломанному экрану»
- Работает, даже если сервис `led_monitor` мёртв и сторож не работает
- `deploy.bat` и `reinstall.bat` вызывают его без правок

### 8.4 `exchange.bat` — выборочная замена файлов

Главный инструмент обновления. Не удаляет логи, счётчики и маркеры, не перезагружает экран.

```cmd
exchange.bat usb 1                          :: только watchdog
exchange.bat usb 1,2 --yes                  :: watchdog + cleaner
exchange.bat usb all --dry-run              :: посмотреть diff, ничего не менять
exchange.bat usb 3,4                        :: startup + rc
exchange.bat usb 1 --from-screen            :: забрать файл с экрана как эталон
exchange.bat usb --custom "C:\tmp\my.sh" /data/local/tmp/scripts/my.sh
```

#### Слоты файлов

| № | Файл | Путь на устройстве | Права |
|---|---|---|---|
| 1 | `network_watchdog.sh` | `/data/local/tmp/scripts/` | 755 |
| 2 | `cache_cleaner.sh` | `/data/local/tmp/scripts/` | 755 |
| 3 | `led_startup.sh` | `/vendor/etc/init/` | 755 |
| 4 | `led_monitor.rc` | `/vendor/etc/init/` | 644 |
| 5 | custom | произвольный | по расширению / `--mode=` |

#### Флаги

| Флаг | Действие |
|---|---|
| `--dry-run` | только diff, без записи |
| `--yes` | без подтверждений |
| `--force` | грузить идентичные / игнорировать lint |
| `--no-restart` | не перезапускать процессы |
| `--from-screen` (`--pull`) | экран → ПК вместо ПК → экран |
| `--custom <local> <remote>` | произвольные пути |
| `--mode=NNN` | права для custom-слота |

#### Что происходит

1. Pull текущего файла с устройства
2. Нормализация на ПК: **LF + снятие BOM**
3. Построчный **diff с подсветкой** (`-` красным, `+` зелёным)
4. **Lint опасных команд** — блокирует `rm -rf /data/local/tmp/*`, `signage.player/files`, `content_cache`
5. Подтверждение
6. Бэкап на ПК и на устройстве
7. Push нормализованного файла
8. **Сверка SHA256** — доказательство, что залито именно то, что нужно

#### Пример вывода

```
FILE: network_watchdog.sh
  Локальный : 3599 байт, CRLF -> LF (исправлено)
  К записи  : 3401 байт, 118 строк
  sha256    : 4f9a1c...
  На экране : 3350 байт, 115 строк

  --- ИЗМЕНЕНИЯ (- было, + станет) ---
  @@ -41,6 +41,9 @@
      41| has_internet() {
  -   42|     ping -c 2 -W 10 8.8.8.8 > /dev/null 2>&1
  +   42|     ping -c 2 -W 10 8.8.8.8 > /dev/null 2>&1 && return 0
  +   43|     ping -c 2 -W 10 1.1.1.1 > /dev/null 2>&1
  ИТОГО: +3 строк, -1 строк

  [OK] sha256 совпадает: 4f9a1c...
```

#### Предохранители

| Защита | Поведение |
|---|---|
| Критичные загрузочные файлы | `/init.rc`, `init.amlogic*.rc`, `startdsp.rc` — **жёсткий запрет** |
| Нестандартный путь | Предупреждение + подтверждение |
| Раздел read-only | Файл пропускается, остальные обрабатываются. **Никакого `disable-verity` и ребута** |
| `led_monitor.rc` заменён | Предупреждает: нужен `adb reboot`, но сам не перезагружает |
| `led_startup.sh` заменён | Спрашивает, создать ли маркер перед `ctl.restart led_monitor` |

#### Откат

```cmd
adb shell "cp /data/local/tmp/exchange_backup/network_watchdog.sh.20261130_1430 /data/local/tmp/scripts/network_watchdog.sh"
```

### 8.5 `collect_logs.bat` — сбор логов

```cmd
collect_logs.bat develop usb
collect_logs.bat usb                        :: автоимя папки
collect_logs.bat logs_2026-11-30 192.168.1.2:5555
```

Порядок аргументов не важен.

#### Что собирается

```
develop\
├── watchdog.log
├── cache_cleaner.log
├── adb_guard.log
├── reboot_counter.txt
├── last_clean_timestamp.txt
├── last_storage_check.txt
├── watchdog.pid
├── cache_cleaner.pid
├── version_check.txt          ← маркеры версий
├── flags_state.txt            ← флаги обслуживания
├── logcat.txt
├── device_info.txt
└── device_scripts\            ← КОПИИ файлов с устройства
    ├── network_watchdog.sh
    ├── cache_cleaner.sh
    ├── led_startup.sh
    └── led_monitor.rc
```

**`device_scripts\` — самое полезное.** Позволяет сравнить напрямую:
```cmd
fc /L develop\device_scripts\network_watchdog.sh network_watchdog.sh
```

Кириллица выводится корректно: `Get-Content -Encoding UTF8` + `[Console]::OutputEncoding=UTF8`.

Пустой logcat помечается явно: `[пусто] ... Возможно logd отключён`.

---

## 9. Скрипты диагностики

### 9.1 `full_logger.bat`

**Расположение:** `led_setup\full_logs\`

```cmd
full_logger.bat                                    :: меню
full_logger.bat audit usb --snapshot               :: снимок и выход
full_logger.bat develop 192.168.1.2:5555 --ring    :: длительный мониторинг
full_logger.bat --out=logs_kitchen --dev=usb --snapshot
full_logger.bat usb --snapshot --keep=30
```

| Аргумент | Действие |
|---|---|
| `[папка]` / `--out=NAME` | Куда сохранять |
| `usb` / `IP[:PORT]` / `--dev=X` | Устройство |
| `--snapshot` | Полный снимок и выход |
| `--ring` | Кольцевые буферы + монитор; любая клавиша → остановка и выгрузка |
| `--keep=N` | Срок хранения папок `logs_*`, дней (по умолчанию 14) |

#### Режимы меню

1. dmesg
2. START ring + триггер-монитор
3. STOP ring + выгрузка
4. logcat dump
5. Thermal snapshot
6. **FULL SNAPSHOT** — 5 блоков
7. Выход

#### Состав FULL SNAPSHOT

| Блок | Файлы |
|---|---|
| Сеть | `wifi_status`, `wifi_scan`, `wifi_dumpsys`, `connectivity`, `dhcp`, `iw_link`, `net_dev`, `ip_stats`, `wifi_driver_dbg` |
| Краши/ребуты | `boot_reason`, `dmesg`, `dropbox` (включая `last_kmsg`), `crash_list`, `pstore/`, `tombstones/`, `anr/` |
| Накопители | `df`, `diskstats`, `emmc_health`, `ufs_health`, `memory`, `top`, `threads` |
| Система | `getprop`, `thermal_snapshot`, `power_ac`, `ksm`, `usb_devices`, `media_player` |
| Логи | `log.txt`, логи наших скриптов, маркеры |

#### Ключевые особенности

- **Реальные PID** фоновых процессов через `Start-Process -PassThru` → `taskkill /f /t /pid`. Не полагается на заголовок окна
- **`:wifi_driver_probe`** — проверяет existence путей rwnx / aicwf / cnss / mtk_wifi / ieee80211 перед чтением. Не засоряет вывод на других чипах
- **`--ring` не требует Ctrl+C** — нажмите любую клавишу, скрипт корректно остановит процессы и выгрузит буферы
- Автоочистка `logs_*` **исключает текущую папку** из удаления
- `dmesg` plain + попытка `-T` (toybox не поддерживает `-T`)

### 9.2 `trig_monitor.ps1`

Запускается из `full_logger.bat`, можно вручную:

```cmd
powershell -NoProfile -ExecutionPolicy Bypass -File trig_monitor.ps1 ^
  -AdbPath "..\adb.exe" -Serial "usb" -OutputDir "develop\incidents" -IdleTimeoutSec 900
```

| Параметр | По умолчанию | Смысл |
|---|---|---|
| `-BufferSize` | 4000 | строк контекста до триггера |
| `-PostLines` | 800 | строк после триггера |
| `-Cooldown` | 60 | секунд между файлами инцидентов |
| `-IdleTimeoutSec` | 300 | выход при тишине в логе (0 = отключить) |

#### Категории триггеров

`WiFi-Driver`, `Storage-IO`, `App-Crash`, `Memory`, `Kernel`, `Watchdog`, `Thermal`, `Video`, `Network`

#### Исправленный критический баг

Старая версия использовала `Start-Process -RedirectStandardOutput` + `StreamReader` по тому же файлу. Две поломки: файл мог быть заблокирован, и `EndOfStream` становился `true`, как только читатель догонял писателя — **монитор умирал после первого всплеска**.

Теперь читается **поток процесса** через `ReadLineAsync().Wait(timeout)` — блокируется до новых данных или реального EOF.

---

## 10. Типовые сценарии

### 10.1 Первый выезд на объект

```cmd
:: USB-кабель подключён, отладка разрешена
install.bat usb
check.bat usb
harden.bat usb
```

### 10.2 Обновил один файл — залить на работающий экран

```cmd
:: Посмотреть, что изменится
exchange.bat 192.168.1.2:42395 1 --dry-run

:: Залить
exchange.bat 192.168.1.2:42395 1

:: Проверить
check.bat 192.168.1.2:42395
```

Без переустановки, без ребута, логи и счётчики целы.

### 10.3 Обслуживание защищённого экрана

```cmd
:: 1. USB-кабель
enable_network_adb.bat usb
:: ответить Y на вопрос о паузе watchdog, если модем будет выключен

:: 2. Отключить USB, работать по сети
check.bat 192.168.1.2:5555
exchange.bat 192.168.1.2:5555 1,2
collect_logs.bat audit_2026-11-30 192.168.1.2:5555

:: 3. Завершить
harden.bat 192.168.1.2:5555
```

### 10.4 Экран не показывает рекламу — диагностика

```cmd
collect_logs.bat incident_001 usb
full_logger.bat incident_001_full usb --snapshot
```

Далее — по [карте диагностики](#13-карта-диагностики-сбоев).

### 10.5 Экран не отвечает по сети

```cmd
:: USB-кабель
check.bat usb
```

Если сервис мёртв:
```cmd
adb shell "setprop ctl.restart led_monitor"
:: подождать 120 сек
check.bat usb
```

### 10.6 Правка на устройстве → забрать как эталон → раскатать

```cmd
:: Забрать
exchange.bat usb 1 --from-screen

:: Раскатать на остальные
exchange.bat 192.168.1.3:5555 1 --yes
exchange.bat 192.168.1.4:5555 1 --yes
```

### 10.7 Полная переустановка / удаление

```cmd
reinstall.bat usb
uninstall.bat usb --reset-adb --backup
```

---

## 11. Как работает система изнутри

### 11.1 Цепочка автозапуска

```
Питание → загрузка Android
    ↓
init парсит /vendor/etc/init/*.rc  (ТОЛЬКО при загрузке)
    ↓
sys.boot_completed=1 → start led_monitor
    ↓
led_startup.sh:
    ├─ маркер .first_run_after_install есть? → удалить, ADB не трогать
    ├─ иначе → закрыть порт 5555 + ctl.restart adbd
    ├─ sleep 90
    ├─ nohup network_watchdog.sh &
    ├─ nohup cache_cleaner.sh &
    └─ while true: sleep 60 → сторож порта 5555
```

Без бесконечного цикла init убивает всех дочерних процессов при завершении скрипта.

### 11.2 PID-контроль

Каждый скрипт при старте:
1. Читает свой PID-файл
2. Если PID жив **и** `/proc/PID/cmdline` содержит имя скрипта → выход
3. Иначе записывает свой PID, ставит `trap 'rm -f "$PIDFILE"' EXIT`

Проверка cmdline защищает от переиспользования PID после SIGKILL.

> 💡 **Почему `pgrep -f` давал «дубли»:** `adb shell "pgrep -f network_watchdog.sh"` запускает на устройстве `sh -c "pgrep -f network_watchdog.sh"`, и cmdline **этого sh тоже содержит искомую строку**. `pgrep` исключает только себя, но не родителя. Часть «дублей» была фантомом. Реальные дубли добавлял автоперезапуск в старых `check.bat`.

### 11.3 Файлы состояния

| Файл | Кто пишет | Содержимое | Растёт? |
|---|---|---|---|
| `watchdog.pid` | watchdog | PID | нет |
| `cache_cleaner.pid` | cleaner | PID | нет |
| `reboot_counter.txt` | watchdog | 1–3, удаляется при успехе | нет |
| `last_clean_timestamp.txt` | cleaner | epoch-секунды | нет (перезапись) |
| `last_storage_check.txt` | cleaner | epoch-секунды | нет (перезапись) |
| `.first_run_after_install` | install.bat | пустой | нет |
| `.adb_guard_pause` | enable_network_adb | пустой | нет |
| `.debug_pause` | вручную | пустой | нет |
| `watchdog.log` | watchdog | текст | **да, ротация 500→250** |
| `cache_cleaner.log` | cleaner | текст | **да, ротация 200→100** |
| `adb_guard.log` | led_startup | текст | да, ротация 200→100 |

Все маркеры удаляются только при `uninstall.bat`.

### 11.4 Политика ADB — сквозная

| Файл | Классический 5555 | `adb_wifi_enabled` |
|---|---|---|
| `led_startup.sh` | закрывает при загрузке + сторож | **не трогает** |
| `harden.bat` | закрывает немедленно | **не трогает** |
| `enable_network_adb.bat` | открывает + пауза сторожа | **не трогает** |
| `install.bat` | не трогает (маркер) | не трогает |
| `uninstall.bat --reset-adb` | открывает 5555 | не трогает |

Ваше решение «оставить отладку по Wi-Fi, закрыть 5555» соблюдается во всех файлах.

---

## 12. Устранение проблем

| Симптом | Причина | Решение |
|---|---|---|
| PID-файлы отсутствуют, но `pgrep` находит процессы | На устройстве **старая версия** `.sh` | `check.bat` блок [3] покажет `[!!]`. Обновить: `exchange.bat usb 1,2` |
| Файлы исчезают с устройства | Старый `cache_cleaner.sh` содержал `rm -rf /data/local/tmp/*` | Обновить cleaner. Текущая версия чистит только `*.log`/`*.tmp` верхнего уровня |
| Плеер перестал показывать рекламу | Удалён `files/content_cache/` | Только переустановка плеера. Текущий cleaner `files/` не трогает |
| `pkill: Operation not permitted` | Не получен root | `adb root` перед `pkill` |
| `... was unexpected at this time` | Вложенные блоки `if (...)` со спецсимволами | Использовать эталонные версии на `goto` |
| `'/b' is not recognized` и подобное | `.bat` сохранён в **LF** | Пересохранить в **CRLF** |
| `can't create nul: Read-only file system` | `2>nul` **внутри** кавычек shell | Заменить на `2>/dev/null` |
| `syntax error: unexpected 'done'` в `.sh` | Файл в **CRLF** | `sed -i 's/\r$//' файл` |
| `more than one device/emulator` | `adb push` без `-s` | Все эталонные версии используют `-s` |
| Дата выводится как `m-H:M` | `date -d @` не поддерживается toybox + batch съедает `%Y` | Конвертация через PowerShell (в эталонном `check.bat`) |
| Mojibake `РќРµС‚ РёРЅС‚РµСЂРЅРµС‚Р°` | `Get-Content` без `-Encoding UTF8` | В эталонном `collect_logs.bat` исправлено |
| Экран перезагружается при отладке по USB без модема | Обычный ADB не создаёт IP → сценарий C | `setprop persist.led.debug 1` перед работой |
| Watchdog не перезагружает при отсутствии сети | Достигнут лимит 3 | `rm reboot_counter.txt` + перезапуск сервиса |
| Порт 5555 открыт после `harden.bat` и ребута | Прошивка выставила `service.adb.tcp.port` | Сторож в `led_startup.sh` закроет через ≤60 сек |
| `enable_network_adb.bat` открыл порт, но через минуту он закрылся | Не поставлен `.adb_guard_pause` | Эталонная версия ставит флаг автоматически |
| `install.bat` 180 сек ждёт впустую | После ребута сменился IP/порт | Эталонная версия: 3 попытки + fallback 5555 + запрос адреса |
| `install.bat`: root не получен после ребута (особенно по TCP) | adbd сразу после ребута ещё не готов повыситьcя | Эталонная версия: ожидание `boot_completed` + повторный `root:` с проверкой `id` |
| `Failed to set property 'ctl.start' to 'led_monitor'` | init не знает сервис до перезагрузки | `adb reboot` |
| `/vendor` read-only | overlayfs сброшен после ребута | Повторный `mount -o rw,remount /vendor` |
| Экран ушёл в standby после `disable-verity` | Особенность прошивки | `input keyevent 26` + `svc power stayon true`. В эталонном install команда только по запросу |
| `logcat` пустой | `logd` отключён в прошивке | Смотреть `dmesg`, `dropbox`, `pstore`, `tombstones` |
| Не удаётся подключиться по Wi-Fi | Порт закрыт | USB + `enable_network_adb.bat usb`, либо `adb mdns services` |

---

## 13. Карта диагностики сбоев

### 13.1 Потеря сети / Wi-Fi отваливается

**Файлы:** `device_ring/ring_kernel.log`, `wifi_dumpsys.txt`, `connectivity.txt`, `dhcp.txt`, `ip_stats.txt`, `iw_link.txt`, `net_dev.txt`, `wifi_driver_dbg.txt`

| Искать | Значение |
|---|---|
| `cmd queue crashed` | Зависание Wi-Fi чипа (Realtek/AIC8800) — нужна перезагрузка |
| `NL80211_CMD_TRIGGER_SCAN failed` | Драйвер не отвечает |
| `RSSI: -85` и ниже | Критически слабый сигнал |
| `disconnect failed`, `deauth` | Обрывы линка |
| `meson-gx-mmc` | Ошибки eMMC, блокирующие шину Wi-Fi на Amlogic |
| В `ip_stats.txt` нет `inet` на `wlan0` | Wi-Fi подключён, но IP не получен (DHCP) |
| Рост `drop`/`error` в `net_dev.txt` | Физическая проблема линка |

### 13.2 Зависание приложения / чёрный экран / ANR

**Файлы:** `incidents/`, `log.txt`, `dropbox.txt`, `crash_list.txt`, `tombstones/`, `anr/`, `threads.txt`, `top.txt`

| Искать | Значение |
|---|---|
| `ANR in com.signage.player` | Главный поток заблокирован > 5 сек |
| `FATAL EXCEPTION`, `NullPointerException`, `OutOfMemoryError` | Вылет Java-кода |
| `tombstone_00` | Нативный краш (сегфолт в библиотеке декодера) |
| `lowmemorykiller`, `oom_reaper` | Система убила плеер из-за нехватки RAM |
| Статус `D` у потока в `threads.txt` | Uninterruptible sleep — ждёт ответа от железа |

### 13.3 Самопроизвольные перезагрузки

**Файлы:** `boot_reason.txt`, `dmesg.txt`, `pstore/`, `dropbox.txt`

| `ro.boot.bootreason` | Значение |
|---|---|
| `watchdog` | Аппаратный watchdog — система зависла |
| `kernel_panic` | Критическая ошибка ядра |
| `power_loss`, `brownout` | Просадка питания — БП или контакт |
| `reboot`, `userrequested` | Штатная перезагрузка (наш watchdog) |

Искать `Kernel panic`, `Oops`, `BUG:`, `Call trace` в `dmesg`/`pstore`. `system_server_watchdog` в `dropbox` — завис системный сервис Android.

### 13.4 Нехватка памяти / места

**Файлы:** `df.txt`, `memory.txt`, `emmc_health.txt`, `ufs_health.txt`, `top.txt`, `cache_cleaner.log`

| Искать | Порог |
|---|---|
| `Use%` для `/data` в `df.txt` | > 90% → cleaner должен был сработать |
| `MemAvailable` в `memory.txt` | Близко к 0 → система задыхается |
| `life_time` в `emmc_health.txt` | `0x0A` и выше → износ флеш-памяти |
| `%wa` в `top.txt` | > 10–20% → накопитель не справляется |

### 13.5 Перегрев / питание

**Файлы:** `thermal_snapshot.txt`, `power_ac.txt`, `dmesg.txt`

| Температура | Эффект |
|---|---|
| > 80–85 °C | Thermal throttling — сброс частот, видео тормозит |
| > 95–100 °C | Thermal shutdown — аварийное выключение |

Значения в миллиградусах: `65000` = 65 °C.

### 13.6 Проблемы с видео

**Файлы:** `log.txt`, `device_ring/ring_main.log`, `dmesg.txt`, `threads.txt`, `media_player.txt`

Искать: `OMX`, `MediaCodec`, `decoder error`, `timeout`, `buffer overflow`, `underrun`, `mmc0: timeout`, `I/O error`.

### 13.7 Инструменты для больших логов

Блокнот зависнет на файлах в сотни МБ. Используйте **Notepad++**, **VS Code**, **Total Commander Lister** или:

```cmd
findstr /I /C:"FATAL EXCEPTION" develop\log.txt
findstr /I /C:"cmd queue crashed" develop\device_ring\ring_kernel.log
```

---

## 14. Безопасность: что защищено, а что нет

### 14.1 Защищено

| Мера | Механизм |
|---|---|
| Классический ADB по сети закрыт | `led_startup.sh` при каждой загрузке + сторож каждые 60 сек |
| Немедленное закрытие | `harden.bat` |
| Скрипты работают от root автономно | init-сервис, не зависит от `adb root` |
| Wireless Debugging требует кода сопряжения | Штатный механизм Android 11+ |
| Логи доступны только root | Права `-rw------- root root` |
| Защита от закрытия доступа к сломанному экрану | `harden.bat` проверяет живость процессов |

### 14.2 НЕ защищено — честно

| Уязвимость | Почему |
|---|---|
| **`adb root` по USB** | `userdebug` — свойство игнорируется, обойти нельзя |
| SELinux `Enforcing` после ребута | Сбрасывается в `Permissive` прошивкой |
| Физический доступ с кабелем | Следствие первого пункта |
| Factory reset через recovery | Обходит любую программную защиту |
| Сопряжённый Wireless Debugging хост | На `userdebug` сразу получает root; код показывается на экране в публичном месте |

### 14.3 Обязательные физические меры

1. **USB Data Blocker** на неиспользуемые порты — размыкает D+/D−, оставляет питание
2. **Отключить «Отладка по USB»** в настройках, когда не проводится обслуживание
3. **Отозвать авторизацию компьютеров** в настройках разработчика
4. **PIN на устройство** — без него нельзя подтвердить запрос отладки
5. **Скрыть меню разработчика** после настройки
6. **Изоляция клиентов Wi-Fi** (AP isolation) — экраны не должны видеть друг друга и устройства гостей

### 14.4 Что даёт максимум при контроле прошивки

Пересборка Android как **`user` build** вместо `userdebug`. Тогда `adb root` физически не работает. Это единственное полное решение проблемы физического доступа.

---

## 15. Регламент эксплуатации

### 15.1 Ежедневно

**Ничего.** Система автономна.

### 15.2 Раз в неделю (удалённо)

```cmd
check.bat 192.168.1.2:42395
```

Смотреть:
- Все маркеры версий `[OK]`
- Процессы живы
- Флаги обслуживания сняты
- Счётчик ребутов небольшой
- Свободное место > 20%

### 15.3 Раз в месяц (после 10 и 20 числа)

```cmd
collect_logs.bat monthly_2026-11 192.168.1.2:42395
```

Проверить в `cache_cleaner.log`:
```
2026-11-20 ... Плановая очистка (день 20)
2026-11-20 ... Очистка завершена. /data занят: было 18%, стало 14%
```

### 15.4 Ключевые метрики

| Метрика | Норма | Тревога |
|---|---|---|
| `init.svc.led_monitor` | `running` | `stopped`, `restarting` |
| PID-файлы | оба есть, процессы живы | отсутствуют |
| `reboot_counter.txt` | отсутствует или 1 | 3 (лимит достигнут) |
| Свободное место `/data` | > 20% | < 10% |
| Последняя очистка | < 25 дней | > 30 дней |
| Маркеры версий в `check.bat` | все `[OK]` | любой `[!!]` |
| `persist.led.debug` | 0 | 1 (забыли снять) |

### 15.5 Порядок обновления системы

1. Собрать текущие логи: `collect_logs.bat before_update usb`
2. Внести правки в локальные файлы
3. Проверить diff: `exchange.bat usb 1 --dry-run`
4. Протестировать **на одном устройстве**: `exchange.bat usb 1`
5. Проверить: `check.bat usb`
6. Раскатать на остальные
7. При проблеме — откат из `exchange_backup\`

---

## 16. Приложения

### 16.1 Шпаргалка команд

```cmd
:: === РАЗВЁРТЫВАНИЕ ===
install.bat usb                      :: установка
deploy.bat usb                       :: install + check + harden
reinstall.bat usb                    :: полная переустановка

:: === ПРОВЕРКА ===
check.bat usb                        :: состояние + версии
collect_logs.bat logs usb            :: сбор логов
full_logger.bat audit usb --snapshot :: расширенная диагностика

:: === ОБСЛУЖИВАНИЕ ===
enable_network_adb.bat usb           :: вход (открыть 5555)
harden.bat usb                       :: выход (закрыть 5555)

:: === ОБНОВЛЕНИЕ ФАЙЛОВ ===
exchange.bat usb 1 --dry-run         :: посмотреть diff
exchange.bat usb 1,2                 :: залить
exchange.bat usb 1 --from-screen     :: забрать с экрана

:: === УДАЛЕНИЕ ===
uninstall.bat usb --reset-adb --backup

:: === РУЧНЫЕ КОМАНДЫ ===
adb shell "setprop ctl.restart led_monitor"
adb shell "setprop persist.led.debug 1"     :: пауза watchdog
adb shell "setprop persist.led.debug 0"
adb shell "touch /data/local/tmp/scripts/.adb_guard_pause"
adb shell "rm -f /data/local/tmp/scripts/.adb_guard_pause"
adb mdns services                            :: найти порт Wireless Debugging
```

### 16.2 Проверка, что залиты эталонные версии

```cmd
cd C:\Users\User\Desktop\platform-tools\led_setup

findstr /C:"sh -c" cache_cleaner.sh
findstr /N /C:"rotate_log" network_watchdog.sh cache_cleaner.sh
findstr /C:"sync" /C:"debug_pause" /C:"eth0" network_watchdog.sh
findstr /C:"GUARD_PAUSE" /C:"close_tcp_adb" led_startup.sh
findstr /C:"adb_wifi_enabled" led_startup.sh          :: должно быть ПУСТО
findstr /C:"oneshot" led_monitor.rc                   :: должно быть ПУСТО
findstr /C:"RESET_PORT=5555" uninstall.bat
findstr /C:"ReadLineAsync" full_logs\trig_monitor.ps1
findstr /C:"usebackq" /C:"USB_COUNT" _adb_target.bat
findstr /C:"setlocal" _adb_target.bat                 :: должно быть ПУСТО
```

### 16.3 Что отложено на будущее

| Идея | Статус |
|---|---|
| `adb_port.bat` — переключатель 5555 с таймером автозакрытия | Отложено по вашему решению |
| Пакетный режим `exchange.bat` по списку экранов | Предложено, не реализовано |
| Пароль на выход из плеера / kiosk-режим | Обсуждались варианты, не реализовано |
| App Watchdog (мониторинг приложения) | **Отклонено** — плеер сам себя мониторит и шлёт данные в вашу MQTT-систему |

### 16.4 История ключевых исправлений

| Что | Как обнаружено | Исправление |
|---|---|---|
| `find -exec rm -rf {}/*` не чистит кэш | Тест с `TESTFILE` — файл выжил | `-exec sh -c 'rm -rf "$1"/*' _ {} \;` |
| `rotate_log` только при старте | `findstr` показал 2 вхождения | Вызов внутри цикла |
| `cache_cleaner` удалял сам себя | Файлы исчезали 10-го числа | Убран `rm -rf /data/local/tmp/*` |
| Удалён `content_cache` → плеер сломан | Сообщили вы | Убрана очистка `files/`, добавлен `-maxdepth 2` |
| `oneshot` убивал фоновые процессы | `pgrep` пуст после ребута | Убран `oneshot` + бесконечный цикл |
| CRLF ломал `.sh` | `od -c` показал `\r` | Нормализация на ПК перед push |
| `%ADB%` в `for /f` ломал парсер | `'...adb.exe" -s "...' is not recognized` | Временные файлы |
| `pgrep` давал фантомные дубли | Анализ cmdline обёртки adb | PID-файлы + проверка cmdline |
| `2>nul` создавал файл на устройстве | `can't create nul` | `2>/dev/null` внутри кавычек |
| `echo value>file` обрезал адрес | Цифра перед `>` = номер потока | `>file echo value` |
| Нет `sync` перед reboot | Риск потери счётчика | `sync` до и после записи |
| USB-отладка не создаёт IP | Functionfs, не RNDIS | Флаг `persist.led.debug` |
| `trig_monitor` умирал рано | `EndOfStream` при догоне писателя | `ReadLineAsync` по потоку процесса |
| Прошивка переоткрывает 5555 | `persist=0`, `service=5555` | Сторож каждые 60 сек |
| Дата `m-H:M` | Вывод `check.bat` | PowerShell-конвертация |
| Mojibake в логах | Вывод `collect_logs.bat` | `-Encoding UTF8` |

---

**Конец инструкции.** При расхождении поведения с описанным — сначала выполните `check.bat` и сверьте маркеры версий в блоке [3].