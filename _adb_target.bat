@echo off
REM ============================================================
REM  _adb_target.bat - общий модуль выбора устройства
REM
REM  Вызов:  call "%~dp0_adb_target.bat" "%~1"
REM          if errorlevel 1 goto :fail
REM
REM  Аргумент:
REM    [пусто]          - меню выбора USB / Wi-Fi
REM    usb              - первое найденное USB-устройство
REM    SERIAL           - конкретный USB serial
REM    wifi             - запросить IP интерактивно
REM    192.168.1.2      - Wi-Fi, порт 5555
REM    192.168.1.2:PORT - Wi-Fi, указанный порт
REM
REM  На выходе устанавливает:
REM    ADB_EXE - путь к adb.exe
REM    MODE    - usb | wifi
REM    DEV     - SERIAL или IP:PORT
REM    ADB     - "adb.exe" -s "DEV"   [с кавычками]
REM    IP      - IP для wifi, пусто для usb
REM    PORT    - порт для wifi, 5555 по умолчанию
REM    SERIAL  - serial для usb
REM
REM  ВАЖНО для вызывающих скриптов:
REM    %ADB% содержит кавычки - НЕ использовать внутри for /f.
REM    Для чтения значений: "%ADB_EXE%" -s "%DEV%" ... > temp-файл
REM
REM  Формат: CRLF, UTF-8 без BOM. Без setlocal.
REM ============================================================

REM ================= ПОИСК adb.exe =================
set "ADB_EXE="
if exist "%~dp0adb.exe" set "ADB_EXE=%~dp0adb.exe"
if not defined ADB_EXE if exist "%~dp0..\adb.exe" set "ADB_EXE=%~dp0..\adb.exe"
if not defined ADB_EXE if exist "%~dp0..\..\adb.exe" set "ADB_EXE=%~dp0..\..\adb.exe"
if defined ADB_EXE goto :adb_found
where adb >nul 2>&1
if errorlevel 1 goto :err_no_adb
set "ADB_EXE=adb"
:adb_found

set "FL_TMP=%TEMP%\_adb_target_%RANDOM%.txt"
set "ARG=%~1"
set "MODE="
set "DEV="
set "IP="
set "PORT=5555"
set "SERIAL="
set "USB_COUNT=0"

REM ================= РАЗБОР АРГУМЕНТА =================
if "%ARG%"=="" goto :ask_mode
if /I "%ARG%"=="usb" goto :usb_auto
if /I "%ARG%"=="wifi" goto :ask_ip
echo "%ARG%"| find ":" >nul
if not errorlevel 1 goto :wifi_parse
echo "%ARG%"| find "." >nul
if not errorlevel 1 goto :wifi_noport
goto :usb_serial

REM ================= МЕНЮ =================
:ask_mode
echo.
echo ========================================
echo  Выберите способ подключения
echo ========================================
echo   1. Wi-Fi
echo   2. USB
echo.
set "CHOICE="
set /p CHOICE=Ваш выбор [1 или 2]: 
if "%CHOICE%"=="1" goto :ask_ip
if "%CHOICE%"=="2" goto :usb_auto
echo ОШИБКА: неверный выбор.
goto :err_cleanup

:ask_ip
set "IPIN="
set /p IPIN=Введите IP или IP:PORT: 
if "%IPIN%"=="" goto :err_no_ip
set "ARG=%IPIN%"
echo "%ARG%"| find ":" >nul
if not errorlevel 1 goto :wifi_parse
goto :wifi_noport

REM ================= WI-FI =================
:wifi_noport
set "IP=%ARG%"
set "PORT=5555"
goto :wifi_setup

:wifi_parse
for /f "tokens=1 delims=:" %%a in ("%ARG%") do set "IP=%%a"
for /f "tokens=2 delims=:" %%a in ("%ARG%") do set "PORT=%%a"
goto :wifi_setup

:wifi_setup
if "%IP%"=="" goto :err_no_ip
if "%PORT%"=="" set "PORT=5555"
set "DEV=%IP%:%PORT%"
set "MODE=wifi"
set ADB="%ADB_EXE%" -s "%DEV%"
echo Подключение по Wi-Fi: %DEV%
set "TRY=0"

:wifi_retry
set /a TRY+=1
"%ADB_EXE%" connect "%DEV%" >nul 2>&1
timeout /t 2 /nobreak >nul
"%ADB_EXE%" -s "%DEV%" shell id > "%FL_TMP%" 2>&1
findstr /C:"uid=" "%FL_TMP%" >nul 2>&1
if not errorlevel 1 goto :wifi_ok
if %TRY% GEQ 5 goto :err_wifi
echo   Попытка %TRY%/5 не удалась, повтор...
timeout /t 2 /nobreak >nul
goto :wifi_retry

:wifi_ok
echo   OK: подключено
goto :done

REM ================= USB: АВТОПОИСК =================
:usb_auto
echo.
echo Поиск USB-устройств...
"%ADB_EXE%" devices
"%ADB_EXE%" devices > "%FL_TMP%" 2>&1
set "SERIAL="
set "USB_COUNT=0"
for /f "usebackq tokens=1" %%a in (`findstr /E /C:"device" "%FL_TMP%" ^| findstr /V ":"`) do call :pick_usb "%%a"
if not defined SERIAL goto :err_no_usb
if %USB_COUNT% GTR 1 goto :usb_multi
goto :usb_setup

:usb_multi
echo.
echo   ВНИМАНИЕ: найдено USB-устройств: %USB_COUNT%
echo   Выбрано первое: %SERIAL%
echo   Для выбора другого укажите serial явно: script.bat SERIAL
echo.
goto :usb_setup

:pick_usb
set /a USB_COUNT+=1
if defined SERIAL goto :eof
set "SERIAL=%~1"
goto :eof

REM ================= USB: ЯВНЫЙ SERIAL =================
:usb_serial
set "SERIAL=%ARG%"
echo Используется USB-устройство: %SERIAL%
goto :usb_setup

:usb_setup
set "DEV=%SERIAL%"
set "MODE=usb"
set ADB="%ADB_EXE%" -s "%DEV%"
set "VTRY=0"

:usb_verify
set /a VTRY+=1
"%ADB_EXE%" -s "%DEV%" shell id > "%FL_TMP%" 2>&1
findstr /C:"uid=" "%FL_TMP%" >nul 2>&1
if not errorlevel 1 goto :usb_ok
if %VTRY% GEQ 5 goto :err_state
timeout /t 2 /nobreak >nul
goto :usb_verify

:usb_ok
echo   OK: устройство доступно
goto :done

REM ================= ДИАГНОСТИКА СОСТОЯНИЯ =================
:err_state
"%ADB_EXE%" devices > "%FL_TMP%" 2>&1
findstr /C:"unauthorized" "%FL_TMP%" >nul 2>&1
if not errorlevel 1 goto :err_unauth
findstr /C:"offline" "%FL_TMP%" >nul 2>&1
if not errorlevel 1 goto :err_offline
goto :err_no_device

REM ================= УСПЕХ =================
:done
del "%FL_TMP%" >nul 2>&1
exit /b 0

REM ================= ОШИБКИ =================
:err_no_adb
echo.
echo ОШИБКА: adb.exe не найден.
echo Искал в:
echo   %~dp0adb.exe
echo   %~dp0..\adb.exe
echo   %~dp0..\..\adb.exe
echo   системный PATH
exit /b 1

:err_no_ip
echo ОШИБКА: IP-адрес не указан.
goto :err_cleanup

:err_wifi
echo.
echo ОШИБКА: не удалось подключиться к %DEV%
echo.
echo Проверьте:
echo   - устройство в той же сети и включено
echo   - IP и порт актуальны
echo   - если использовалась беспроводная отладка, порт мог смениться
echo     узнайте новый: adb mdns services
echo   - классический порт 5555 мог быть закрыт через harden.bat
echo     включите: enable_network_adb.bat usb
goto :err_cleanup

:err_no_usb
echo.
echo ОШИБКА: USB-устройство не найдено.
echo.
echo Проверьте:
echo   - кабель подключён
echo   - Отладка по USB включена в настройках разработчика
echo   - драйвер установлен
echo   - устройство видно в: adb devices
goto :err_cleanup

:err_unauth
echo.
echo ОШИБКА: устройство не авторизовано [unauthorized].
echo.
echo На экране устройства подтвердите запрос
echo "Разрешить отладку с этого компьютера?"
echo Поставьте галочку "Всегда разрешать" и нажмите ОК.
goto :err_cleanup

:err_offline
echo.
echo ОШИБКА: устройство в состоянии offline.
echo.
echo Попробуйте:
echo   adb kill-server
echo   adb start-server
echo   adb devices
echo Или переподключите кабель.
goto :err_cleanup

:err_no_device
echo.
echo ОШИБКА: устройство %DEV% не отвечает.
echo.
echo Текущий список:
"%ADB_EXE%" devices
goto :err_cleanup

:err_cleanup
del "%FL_TMP%" >nul 2>&1
set "MODE="
set "DEV="
set "ADB="
exit /b 1