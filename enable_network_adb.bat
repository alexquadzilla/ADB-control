@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED - вход в обслуживание

set "TARGET="
set "CLASSIC_PORT=5555"
set "PAUSE_WD=0"
set "SDIR=/data/local/tmp/scripts"

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail

echo.
echo ========================================
echo  Вход в обслуживание LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим: %MODE%
echo  Порт для открытия: %CLASSIC_PORT%
echo ========================================
echo.

echo [1/5] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
%ADB% wait-for-device
%ADB% shell id | find "uid=0" >nul
if errorlevel 1 goto :fail_root
echo   OK: root получен

echo.
echo [2/5] Пауза сторожа порта...
%ADB% shell "mkdir -p %SDIR%"
%ADB% shell "touch %SDIR%/.adb_guard_pause"
echo   OK: .adb_guard_pause создан
echo   Сторож в led_startup.sh не будет закрывать порт.

echo.
echo [3/5] Пауза watchdog на время работ...
echo   Нужно, если будете работать БЕЗ интернета:
echo   при отсутствии сети watchdog иначе перезагрузит экран.
echo.
set "PW="
set /p PW=Приостановить watchdog? [Y/N, Enter=N]: 
if /I "!PW!"=="Y" set "PAUSE_WD=1"
if "!PAUSE_WD!"=="1" goto :wd_pause
echo   Watchdog продолжает работать.
goto :wd_done
:wd_pause
%ADB% shell "touch %SDIR%/.debug_pause"
%ADB% shell "setprop persist.led.debug 1"
echo   OK: watchdog на паузе
:wd_done

echo.
echo [4/5] Открытие порта %CLASSIC_PORT%...
%ADB% shell "setprop persist.adb.tcp.port %CLASSIC_PORT%"
%ADB% shell "setprop service.adb.tcp.port %CLASSIC_PORT%"
%ADB% shell "echo -n '  persist.adb.tcp.port: '; getprop persist.adb.tcp.port"
%ADB% shell "echo -n '  adb_wifi_enabled: '; settings get global adb_wifi_enabled"
echo   Wireless Debugging не тронут.

echo.
echo [5/5] Перезапуск adbd...
echo   Текущая сессия будет разорвана.
echo   Wireless Debugging получит НОВЫЙ случайный порт.
%ADB% shell "setprop ctl.restart adbd" >nul 2>&1
timeout /t 6 /nobreak >nul

set "DEV_IP="
if "%MODE%"=="wifi" goto :get_ip_wifi
%ADB% wait-for-device
:get_ip_wifi
"%ADB_EXE%" -s "%DEV%" shell "ip addr show wlan0 2>/dev/null | grep 'inet ' | awk '{print $2}' | cut -d/ -f1; ip addr show eth0 2>/dev/null | grep 'inet ' | awk '{print $2}' | cut -d/ -f1" > "%TEMP%\led_en_ip.txt" 2>nul
for /f "usebackq delims=" %%a in ("%TEMP%\led_en_ip.txt") do if not defined DEV_IP set "DEV_IP=%%a"
del "%TEMP%\led_en_ip.txt" >nul 2>&1
if defined DEV_IP goto :try_connect
echo.
echo   IP устройства определить не удалось.
echo   Узнайте его на экране или в списке клиентов роутера.
goto :report

:try_connect
echo.
echo   IP устройства: !DEV_IP!
"%ADB_EXE%" connect !DEV_IP!:%CLASSIC_PORT%
timeout /t 2 /nobreak >nul
"%ADB_EXE%" -s !DEV_IP!:%CLASSIC_PORT% shell id >nul 2>&1
if errorlevel 1 goto :no_connect
echo   OK: подключено по сети !DEV_IP!:%CLASSIC_PORT%
set "DEV=!DEV_IP!:%CLASSIC_PORT%"
goto :report
:no_connect
echo   ВНИМАНИЕ: автоподключение не удалось.
echo   Попробуйте вручную: adb connect !DEV_IP!:%CLASSIC_PORT%

:report
echo.
echo ========================================
echo  РЕЖИМ ОБСЛУЖИВАНИЯ АКТИВЕН
echo ========================================
echo.
echo  Порт %CLASSIC_PORT% открыт.
echo  Сторож порта приостановлен.
if "!PAUSE_WD!"=="1" echo  Watchdog ПРИОСТАНОВЛЕН.
if "!PAUSE_WD!"=="0" echo  Watchdog работает.
echo.
echo  Проверка: check.bat !DEV!
echo  Обновление файлов: exchange.bat !DEV! 1,2
echo.
echo ========================================
echo  ОБЯЗАТЕЛЬНО ПОСЛЕ РАБОТ
echo ========================================
echo.
echo    harden.bat !DEV!
echo.
echo  Он закроет порт, снимет паузу сторожа и watchdog.
if "!PAUSE_WD!"=="1" echo  Иначе watchdog останется на паузе НАВСЕГДА -
if "!PAUSE_WD!"=="1" echo  флаг persist.led.debug переживает перезагрузку.
echo.
pause
exit /b 0

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
echo "%A%"| findstr /I /C:"--port=" >nul
if not errorlevel 1 goto :parse_port
set "TARGET=%A%"
goto :eof
:parse_port
for /f "tokens=2 delims==" %%m in ("%A%") do set "CLASSIC_PORT=%%m"
goto :eof

REM ================= ВЫХОДЫ =================

:fail_root
echo ОШИБКА: root не получен.
echo Если подключались по Wireless Debugging - порт мог смениться.
echo Узнайте новый: adb mdns services
pause
exit /b 1
:fail
pause
exit /b 1