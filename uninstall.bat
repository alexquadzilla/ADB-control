@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Uninstall - удаление скриптов

set "SDIR=/data/local/tmp/scripts"
set "VDIR=/vendor/etc/init"
set "TMPF=%TEMP%\led_un.txt"
set "RESET_ADB=0"
set "ASSUME_YES=0"
set "DO_BACKUP=0"
set "TARGET="
set "WARN=0"

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail_target

echo.
echo ========================================
echo  Удаление LED-скриптов
echo ========================================
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo  Сброс ADB:  %RESET_ADB%
echo  Бэкап:      %DO_BACKUP%
echo ========================================
echo.
echo  Будет удалено:
echo    %VDIR%/led_monitor.rc
echo    %VDIR%/led_startup.sh
echo    %SDIR%/  - скрипты, логи, маркеры, PID
echo    /data/local/tmp/exchange_backup/
echo.
echo  Будет сброшено:
echo    persist.led.debug = 0
if "%RESET_ADB%"=="1" echo    Сетевой ADB будет открыт на порт 5555
echo.
if "%ASSUME_YES%"=="1" goto :do_work
set "OK="
set /p OK=Продолжить удаление? [Y/N]: 
if /I not "%OK%"=="Y" goto :cancelled

:do_work
echo.
echo [1/6] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" shell id > "%TMPF%" 2>nul
findstr /C:"uid=0" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :root_ok
del "%TMPF%" >nul 2>&1
echo   ОШИБКА: root не получен.
echo   Процессы запущены от root, без него их не остановить.
echo   Если подключались по Wireless Debugging - порт мог смениться.
echo   Узнайте новый: adb mdns services
goto :fail
:root_ok
del "%TMPF%" >nul 2>&1
echo   OK: root получен

echo.
echo [2/6] Бэкап перед удалением...
if "%DO_BACKUP%"=="1" goto :do_backup
echo   Пропущено. Для сохранения используйте флаг --backup
goto :backup_done
:do_backup
for /f %%a in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%a"
set "BK=%~dp0uninstall_backup\!STAMP!"
if not exist "!BK!" mkdir "!BK!" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" pull %SDIR% "!BK!\scripts" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" pull %VDIR%/led_startup.sh "!BK!\led_startup.sh" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" pull %VDIR%/led_monitor.rc "!BK!\led_monitor.rc" >nul 2>&1
echo   OK: бэкап сохранён в !BK!
:backup_done

echo.
echo [3/6] Остановка сервиса и процессов...
%ADB% shell "setprop ctl.stop led_monitor" >nul 2>&1
timeout /t 2 /nobreak >nul
call :kill_by_pid watchdog.pid network_watchdog.sh
call :kill_by_pid cache_cleaner.pid cache_cleaner.sh
timeout /t 2 /nobreak >nul

echo.
echo [4/6] Проверка остановки процессов...
call :check_pid watchdog.pid Watchdog WD
call :check_pid cache_cleaner.pid Cleaner CL
if "!WD_STATE!"=="ALIVE" goto :wd_alive
echo   OK: watchdog остановлен
goto :wd_done
:wd_alive
echo   ВНИМАНИЕ: watchdog всё ещё жив - PID !WD_PID!
set /a WARN+=1
:wd_done
if "!CL_STATE!"=="ALIVE" goto :cl_alive
echo   OK: cleaner остановлен
goto :cl_done
:cl_alive
echo   ВНИМАНИЕ: cleaner всё ещё жив - PID !CL_PID!
set /a WARN+=1
:cl_done

echo.
echo [5/6] Удаление файлов...
%ADB% shell "mount -o rw,remount %VDIR%/.." >nul 2>&1
%ADB% shell "mount -o rw,remount /vendor" >nul 2>&1
%ADB% shell "rm -f %VDIR%/led_monitor.rc %VDIR%/led_startup.sh" >nul 2>&1
%ADB% shell "rm -rf %SDIR% /data/local/tmp/exchange_backup" >nul 2>&1
%ADB% shell "setprop persist.led.debug 0" >nul 2>&1
echo   Команды удаления выполнены

echo.
echo [6/6] Проверка удаления...
"%ADB_EXE%" -s "%DEV%" shell "if [ -f %VDIR%/led_monitor.rc ]; then echo RC:EXISTS; else echo RC:GONE; fi; if [ -f %VDIR%/led_startup.sh ]; then echo ST:EXISTS; else echo ST:GONE; fi; if [ -d %SDIR% ]; then echo DIR:EXISTS; else echo DIR:GONE; fi; echo DBG:$(getprop persist.led.debug)" > "%TMPF%" 2>nul
call :gone RC "led_monitor.rc"
call :gone ST "led_startup.sh"
call :gone DIR "каталог scripts"
set "DBG="
for /f "usebackq tokens=1,2 delims=:" %%a in ("%TMPF%") do if "%%a"=="DBG" set "DBG=%%b"
del "%TMPF%" >nul 2>&1
if "!DBG!"=="1" goto :dbg_bad
echo   OK: persist.led.debug сброшен
goto :dbg_done
:dbg_bad
echo   ВНИМАНИЕ: persist.led.debug остался = 1
set /a WARN+=1
:dbg_done

if "%RESET_ADB%"=="1" goto :reset_adb
echo.
echo   Настройки ADB не изменялись.
goto :summary

:reset_adb
echo.
echo   Сброс настроек ADB...
set "RESET_PORT=5555"
%ADB% shell "setprop persist.adb.tcp.port 5555"
%ADB% shell "setprop service.adb.tcp.port 5555"
%ADB% shell "echo -n '    persist.adb.tcp.port: '; getprop persist.adb.tcp.port"
%ADB% shell "echo -n '    service.adb.tcp.port: '; getprop service.adb.tcp.port"
echo   Wireless Debugging не тронут.
echo.
echo   Сейчас adbd будет перезапущен.
if "%MODE%"=="wifi" echo   Сетевая сессия разорвётся - это нормально.
if "%ASSUME_YES%"=="1" goto :reset_go
set "RK="
set /p RK=Перезапустить adbd? [Y/N]: 
if /I not "!RK!"=="Y" goto :summary
:reset_go
%ADB% shell "setprop ctl.restart adbd" >nul 2>&1
timeout /t 5 /nobreak >nul
echo   Сетевой ADB открыт на порт 5555.

:summary
echo.
echo ========================================
if "!WARN!"=="0" goto :sum_ok
echo  УДАЛЕНИЕ ЗАВЕРШЕНО С ЗАМЕЧАНИЯМИ: !WARN!
echo ========================================
echo.
echo  Смотрите пункты ВНИМАНИЕ выше.
goto :sum_tail
:sum_ok
echo  УДАЛЕНИЕ ЗАВЕРШЕНО
echo ========================================
:sum_tail
echo.
echo  ВАЖНО: init читает .rc только при загрузке.
echo  Определение сервиса led_monitor остаётся в памяти init
echo  до перезагрузки. Для полного удаления:
echo    adb -s %DEV% reboot
echo.
if "%DO_BACKUP%"=="1" echo  Бэкап: !BK!
echo  Диагностические папки не удалялись:
echo    /data/local/tmp/diag  и  /data/local/tmp/diag_stage
echo  Удалить при необходимости:
echo    adb shell "rm -rf /data/local/tmp/diag /data/local/tmp/diag_stage"
echo.
echo  Для установки заново:
echo    install.bat %DEV%
echo.
pause
exit /b 0

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="--reset-adb" set "RESET_ADB=1"
if /I "%A%"=="--reset-adb" goto :eof
if /I "%A%"=="--yes" set "ASSUME_YES=1"
if /I "%A%"=="--yes" goto :eof
if /I "%A%"=="--backup" set "DO_BACKUP=1"
if /I "%A%"=="--backup" goto :eof
set "TARGET=%A%"
goto :eof

:kill_by_pid
set "PF=%~1"
set "PN=%~2"
"%ADB_EXE%" -s "%DEV%" shell "P=$(cat %SDIR%/%PF% 2>/dev/null); P=${P:-0}; if [ $P -gt 0 ] 2>/dev/null; then kill -9 $P 2>/dev/null; fi" >nul 2>&1
%ADB% shell "pkill -9 -f %PN%" >nul 2>&1
goto :eof

:check_pid
set "PF=%~1"
set "PL=%~2"
set "PX=%~3"
"%ADB_EXE%" -s "%DEV%" shell "P=$(cat %SDIR%/%PF% 2>/dev/null); P=${P:-0}; if [ $P -eq 0 ] 2>/dev/null; then echo MISSING; elif kill -0 $P 2>/dev/null; then echo ALIVE:$P; else echo DEAD:$P; fi" > "%TMPF%" 2>nul
set "PS="
set "PP="
for /f "usebackq tokens=1 delims=:" %%a in ("%TMPF%") do set "PS=%%a"
for /f "usebackq tokens=2 delims=:" %%a in ("%TMPF%") do set "PP=%%a"
del "%TMPF%" >nul 2>&1
if not defined PS set "PS=UNKNOWN"
set "%PX%_STATE=!PS!"
set "%PX%_PID=!PP!"
goto :eof

:gone
set "GK=%~1"
set "GL=%~2"
findstr /B /C:"%GK%:GONE" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :gone_ok
echo   ВНИМАНИЕ: %GL% не удалён
set /a WARN+=1
goto :eof
:gone_ok
echo   OK: %GL% удалён
goto :eof

REM ================= ВЫХОДЫ =================

:cancelled
echo.
echo Отменено пользователем. Ничего не удалено.
echo.
pause
exit /b 0
:fail_target
echo ОШИБКА: не удалось выбрать устройство.
pause
exit /b 1
:fail
pause
exit /b 1