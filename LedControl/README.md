# LED Control — Android-приложение для обслуживания LED-экранов

Приложение на смартфоне (Kotlin + Jetpack Compose, Material 3) управляет LED-экраном
(Amlogic t982 / Android 11 userdebug) по **классическому ADB over TCP** (порт 5555 или любой
другой классический порт). Собственный ADB-клиент: протокол AOSP (CNXN/AUTH/OPEN/WRTE/CLSE),
RSA-авторизация, получение root через `root:`-сервис.

## Возможности (v1.1)

- **Статус** — дашборд-аналог `check.bat`: сервис `led_monitor`, живость watchdog/cleaner по PID,
  10 маркеров версий, флаги обслуживания, порты ADB, SELinux, место на `/data`.
- **Действия** — перезапуск `led_monitor`, пауза/возобновление watchdog (`persist.led.debug`),
  очистка кэшей, открыть/закрыть ADB-порт, перезагрузка экрана.
- **Логи** — watchdog / cache_cleaner / adb_guard, просмотр и сохранение на телефон.
- **Установка** — полный аналог `deploy.bat` на новый экран: root → `/vendor` (overlayfs при
  dm-verity) → 4 файла с проверкой sha256 → маркер первого запуска → ребут → ожидание сервисов.

**Wireless Debugging (TLS-порты) НЕ поддерживается** (решение 30.11.2026): приложение показывает
понятную ошибку и предлагает классический порт. Откройте 5555 на экране через
`enable_network_adb.bat usb` (скрипты в корне репозитория).

## Сборка

Нужны JDK 17 и Android SDK (platform 34, build-tools 34.0.0). Gradle 8.9, wrapper не используется:

```cmd
set JAVA_HOME=<путь к JDK 17>
<gradle>\bin\gradle.bat -p <эта папка> assembleDebug
```

APK: `app/build/outputs/apk/debug/app-debug.apk`. В репозиторий бинарники не коммитятся.

## Тестирование

Проверено end-to-end на двух эмуляторах (API 34, userdebug): «экран» (AVD с `-writable-system`
+ `adb remount` + ребут, adbd TCP через `persist.adb.tcp.port`) и «смартфон» с приложением,
подключение к `10.0.2.2:5555`. Классический путь: подключение, дашборд, установка, логи, действия.