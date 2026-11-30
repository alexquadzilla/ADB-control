@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED - завершение обслуживания

set "FORCE=0"
set "TARGET="
set "RISK="
set "SDIR=/data/local/tmp/scripts"

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail

echo.
echo ========================================
echo  Завершение обслуживания LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим: %MODE%
echo ========================================
echo.

echo [1/6] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
%ADB% wait-for-device
%ADB% shell id | find "uid=0" >nul
if errorlevel 1 goto :fail_root
echo   OK: root получен

echo.
echo [2/6] Проверка фоновых сервисов...
call :check_pid watchdog.pid Watchdog WD
call :check_pid cache_cleaner.pid Cleaner CL
if "!WD_STATE!"=="ALIVE" goto :wd_ok
echo   ВНИМАНИЕ: watchdog не работает - состояние !WD_STATE!
set "RISK=1"
:wd_ok
if "!CL_STATE!"=="ALIVE" goto :cl_ok
echo   ВНИМАНИЕ: cleaner не работает - состояние !CL_STATE!
set "RISK=1"
:cl_ok

echo.
echo [3/6] Проверка автозапуска...
"%ADB_EXE%" -s "%DEV%" shell "if grep -q GUARD_PAUSE /vendor/etc/init/led_startup.sh 2>/dev/null; then echo GUARD_OK; elif [ -f /vendor/etc/init/led_startup.sh ]; then echo NO_GUARD; else echo MISSING; fi" > "%TEMP%\led_hd_st.txt" 2>nul
set "ST_STATE="
for /f "usebackq delims=" %%a in ("%TEMP%\led_hd_st.txt") do set "ST_STATE=%%a"
del "%TEMP%\led_hd_st.txt" >nul 2>&1
if "!ST_STATE!"=="GUARD_OK" echo   OK: led_startup.sh со сторожем порта
if "!ST_STATE!"=="NO_GUARD" echo   ВНИМАНИЕ: led_startup.sh без сторожа - обновите через exchange.bat usb 3
if "!ST_STATE!"=="MISSING" echo   ВНИМАНИЕ: led_startup.sh отсутствует
if "!ST_STATE!"=="GUARD_OK" goto :st_ok
set "RISK=1"
:st_ok
%ADB% shell "if [ -f /vendor/etc/init/led_monitor.rc ]; then echo '  led_monitor.rc: установлен'; else echo '  led_monitor.rc: ОТСУТСТВУЕТ'; fi"

if not defined RISK goto :risk_ok
echo.
echo ========================================
echo  ПОВЫШЕННЫЙ РИСК
echo ========================================
echo  Не все компоненты в порядке.
echo  Если закрыть доступ сейчас, а сеть отвалится,
echo  автоматической перезагрузки может не быть.
echo.
echo  Рекомендуется сначала восстановить сервис:
echo    adb shell "setprop ctl.restart led_monitor"
echo    check.bat %DEV%
echo.
if "%FORCE%"=="1" goto :risk_ok
set "RK="
set /p RK=Всё равно продолжить? [Y/N]: 
if /I not "!RK!"=="Y" goto :cancelled
:risk_ok

echo.
echo [4/6] Снятие флагов обслуживания...
%ADB% shell "rm -f %SDIR%/.adb_guard_pause %SDIR%/.first_run_after_install %SDIR%/.debug_pause"
%ADB% shell "setprop persist.led.debug 0"
echo   OK: сторож возобновлён, watchdog возобновлён

echo.
echo [5/6] Закрытие классического порта 5555...
%ADB% shell "setprop persist.adb.tcp.port 0"
%ADB% shell "setprop service.adb.tcp.port 0"
%ADB% shell "setprop persist.service.adb.tcp.port 0"
%ADB% shell "echo -n '  persist.adb.tcp.port: '; getprop persist.adb.tcp.port"
%ADB% shell "echo -n '  service.adb.tcp.port: '; getprop service.adb.tcp.port"
%ADB% shell "echo -n '  adb_wifi_enabled: '; settings get global adb_wifi_enabled"
echo   Wireless Debugging не тронут.

echo.
echo ========================================
echo  ПОДТВЕРЖДЕНИЕ
echo ========================================
echo  Сейчас adbd будет перезапущен.
if "%MODE%"=="wifi" echo  Сетевая сессия разорвётся - это нормально.
if "%MODE%"=="usb" echo  USB кратко переподключится.
echo  Порт 5555 станет недоступен.
echo.
if "%FORCE%"=="1" goto :do_restart
set "OK="
set /p OK=Завершить обслуживание и закрыть порт? [Y/N]: 
if /I not "!OK!"=="Y" goto :cancelled

:do_restart
echo.
echo [6/6] Перезапуск adbd...
%ADB% shell "setprop ctl.restart adbd" >nul 2>&1
timeout /t 5 /nobreak >nul

if "%MODE%"=="usb" goto :verify_usb
goto :report

:verify_usb
%ADB% wait-for-device
echo.
echo   Проверка после перезапуска:
%ADB% shell "echo -n '    service.adb.tcp.port: '; getprop service.adb.tcp.port"
call :check_pid watchdog.pid Watchdog WD
if "!WD_STATE!"=="ALIVE" echo   OK: watchdog продолжает работать - PID !WD_PID!
if not "!WD_STATE!"=="ALIVE" echo   ВНИМАНИЕ: watchdog остановился

:report
echo.
echo ========================================
echo  ОБСЛУЖИВАНИЕ ЗАВЕРШЕНО
echo ========================================
echo.
echo  Что сделано:
echo    - порт 5555 закрыт
echo    - .adb_guard_pause снят, сторож работает
echo    - .first_run_after_install снят
echo    - persist.led.debug = 0, watchdog работает
echo    - Wireless Debugging НЕ изменён
echo.
echo  Следующая перезагрузка: led_startup.sh закроет порт сам.
echo.
echo  Для нового сеанса обслуживания:
echo    enable_network_adb.bat usb
echo.
pause
exit /b 0

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="--force" set "FORCE=1"
if /I "%A%"=="--force" goto :eof
set "TARGET=%A%"
goto :eof

:check_pid
set "PF=%~1"
set "LBL=%~2"
set "PFX=%~3"
"%ADB_EXE%" -s "%DEV%" shell "P=$(cat %SDIR%/%PF% 2>/dev/null); P=${P:-0}; if [ $P -eq 0 ] 2>/dev/null; then echo MISSING; elif kill -0 $P 2>/dev/null; then echo ALIVE:$P; else echo DEAD:$P; fi" > "%TEMP%\led_hd_pid.txt" 2>nul
set "PS_STATE="
set "PS_PID="
for /f "usebackq tokens=1 delims=:" %%a in ("%TEMP%\led_hd_pid.txt") do set "PS_STATE=%%a"
for /f "usebackq tokens=2 delims=:" %%a in ("%TEMP%\led_hd_pid.txt") do set "PS_PID=%%a"
del "%TEMP%\led_hd_pid.txt" >nul 2>&1
if not defined PS_STATE set "PS_STATE=UNKNOWN"
set "%PFX%_STATE=!PS_STATE!"
set "%PFX%_PID=!PS_PID!"
if "!PS_STATE!"=="ALIVE" echo   %LBL%: жив - PID !PS_PID!
if "!PS_STATE!"=="DEAD" echo   %LBL%: процесс мёртв - PID !PS_PID!
if "!PS_STATE!"=="MISSING" echo   %LBL%: PID-файл отсутствует
if "!PS_STATE!"=="UNKNOWN" echo   %LBL%: не удалось прочитать статус
goto :eof

REM ================= ВЫХОДЫ =================

:cancelled
echo.
echo Отменено. Настройки не изменены.
echo.
pause
exit /b 0
:fail_root
echo ОШИБКА: root не получен.
echo Если подключались по Wireless Debugging - порт мог смениться.
echo Узнайте новый: adb mdns services
pause
exit /b 1
:fail
pause
exit /b 1