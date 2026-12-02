# LED Control — Android-приложение для обслуживания LED-экранов

Приложение на смартфоне (Kotlin + Jetpack Compose, Material 3) управляет LED-экраном
(Amlogic t982 / Android 11 userdebug) по **ADB over TCP**. Собственный ADB-клиент: протокол
AOSP (CNXN/AUTH/OPEN/WRTE/CLSE), RSA-авторизация, root через `root:`-сервис, интерактивная
shell-сессия, TLS-транспорт (Conscrypt) и SPAKE2-pairing для Wireless Debugging.

## Возможности (v1.2)

Навигация: 5 вкладок внизу (**Статус, Действия, Логи, Установка, Терминал**) + **Настройки**
шестерёнкой в верхней панели. Подписи вкладок — одним словом без переносов; вывод в
Терминале и Логах переносится по ширине экрана (без горизонтальной прокрутки).

- **Статус** — дашборд-аналог `check.bat` + мониторинг как `led_dash.bat`: сервис `led_monitor`,
  живость watchdog/cleaner по PID, 10 маркеров версий, флаги обслуживания, порты ADB, SELinux,
  место на `/data`, заполненность `/data`, дата последней очистки, хвост событий watchdog,
  автообновление 10 с.
- **Действия** — перезапуск `led_monitor`, пауза/возобновление watchdog (`persist.led.debug`),
  очистка кэшей, открыть/закрыть ADB-порт, перезагрузка экрана, **сбор и анализ логов**
  (аналог `led_diag.bat`: снапшот ~20 файлов + kernel-ring + pstore, анализ по 6 сценариям,
  отчёт `[!]/[ok]/[--]`, копирование в буфер, именованная папка снапшота).
- **Логи** — watchdog / cache_cleaner / adb_guard, просмотр (перенос по ширине) и сохранение;
  авто-реконнект при обрыве (Broken pipe).
- **Установка** — полный аналог `deploy.bat` на новый экран: root → `/vendor` (overlayfs при
  dm-verity) → 4 файла с проверкой sha256 (замена только одноимённых) → маркер первого запуска →
  ребут → ожидание сервисов.
- **Терминал** — интерактивная shell-сессия (cd/export сохраняются), история команд;
  сессия корректно закрывается при уходе с вкладки, чтобы не перехватывать пакеты других вызовов.
- **Настройки** — корневая папка снапшотов через SAF (Android 12–16, tree-URI);
  **сопряжение по коду** (SPAKE2-Ed25519 + AES-128-GCM, TLS 1.3) для Wireless Debugging;
  **Обновить скрипты** — сверка `.sh/.rc` на устройстве с версией в `main` репозитория
  ADB-control (raw.githubusercontent с fallback на api.github.com) и push отличающихся
  (с remount `/vendor`).

## Wireless Debugging / TLS — статус

TLS-транспорт и pairing реализованы (Conscrypt bundled, SPAKE2 по AOSP/BoringSSL, имена с NUL,
fallback пароля «с TLS-exporter / только код» для Android 12+/11). **На реальном Android 11-экране
сопряжение пока возвращает `BAD_DECRYPT`** (расхождение ключа SPAKE2 с adbd Android 11) —
проблема ОТЛОЖЕНА (02.12.2026). Рабочий путь обслуживания — **классический порт 5555**:
откройте его на экране через `enable_network_adb.bat usb` (скрипты в корне репозитория).

## Исправленные баги v1.2 (реальный тест Infinix X6710, 02.12.2026)

1. GitHub `raw.githubusercontent` «Connection reset» на сети смартфона → fallback `api.github.com`.
2. GitHub-применение без remount `/vendor` → добавлен `mount -o rw,remount /vendor`.
3. Читатель терминал-сессии считал 15-с idle-таймаут обрывом → простой не рвёт сессию.
4. Открытая сессия Терминала перехватывала пакеты других shell-вызовов → закрытие CLSE при уходе с вкладки.
5. TLS-exporter через `Class.forName("org.conscrypt.Conscrypt")` → ClassNotFoundException → bundled Conscrypt.
6. Байтовый порядок констант SPAKE2 (M/N/G) и NUL в именах транскрипта → исправлено (BAD_DECRYPT на Android 11 ещё остаётся, см. выше).
7. Косметика: переносы вывода по ширине экрана; однострочные подписи вкладок (5 вкладок + шестерёнка).

## Сборка

Нужны JDK 17 и Android SDK (platform 34, build-tools 34.0.0). Gradle 8.9, wrapper не используется:

```cmd
set JAVA_HOME=<путь к JDK 17>
<gradle>\bin\gradle.bat -p <эта папка> assembleDebug
```

APK: `app/build/outputs/apk/debug/app-debug.apk`. В репозиторий бинарники не коммитятся.
Зависимости: Compose BOM, Material3, bcpkix (X509/HKDF), conscrypt-android (TLS/exporter), documentfile (SAF).

## Тестирование

- Эмуляторы (API 34, userdebug): «экран» (AVD `-writable-system` + `adb remount` + ребут, adbd TCP
  через `persist.adb.tcp.port`) и «смартфон» с приложением, подключение `10.0.2.2:5555`.
- Реальное устройство: Infinix X6710 (USB) → экран `192.168.1.2:5555`: подключение, Статус,
  GitHub-обновление, Терминал, Логи, Диагностика проверены вживую.