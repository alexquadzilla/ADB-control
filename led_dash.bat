@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Dashboard

set "SELF=%~dp0"
set "SDIR=/data/local/tmp/scripts"
set "TMPF=%TEMP%\led_dash.txt"
set "LOGF=%TEMP%\led_dash_log.txt"

REM === Цвета отключены: захват ESC ненадёжен в batch ===
set "C0="
set "CR="
set "CG="
set "CY="
set "CC="
set "DIM="
set "CB="

REM === Детект неинтерактивного stdin: timeout ломается при редиректе ===
set "NI=0"
timeout /t 1 /nobreak >nul 2>&1
if errorlevel 1 set "NI=1"

call "%SELF%_adb_target.bat" "%~1"
if errorlevel 1 goto :fail
"%ADB_EXE%" -s "%DEV%" root >nul 2>&1
ping -n 3 127.0.0.1 >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1

:refresh
call :clear_vars
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1

REM === ОДИН вызов adb для всех метрик ===
"%ADB_EXE%" -s "%DEV%" shell "echo SVC=$(getprop init.svc.led_monitor); echo WDPID=$(cat %SDIR%/watchdog.pid 2>/dev/null); echo CLPID=$(cat %SDIR%/cache_cleaner.pid 2>/dev/null); echo RB=$(cat %SDIR%/reboot_counter.txt 2>/dev/null); echo LC=$(cat %SDIR%/last_clean_timestamp.txt 2>/dev/null); echo USE=$(df /data 2>/dev/null | tail -1 | awk '{print $5}' | tr -d '%%'); echo TP=$(getprop persist.adb.tcp.port); echo TS=$(getprop service.adb.tcp.port); echo WA=$(settings get global adb_wifi_enabled); echo SE=$(getenforce); echo DBG=$(getprop persist.led.debug); P=$(cat %SDIR%/watchdog.pid 2>/dev/null); P=${P:-0}; if [ $P -gt 0 ] 2>/dev/null; then kill -0 $P 2>/dev/null && echo WDA=1 || echo WDA=0; else echo WDA=0; fi; Q=$(cat %SDIR%/cache_cleaner.pid 2>/dev/null); Q=${Q:-0}; if [ $Q -gt 0 ] 2>/dev/null; then kill -0 $Q 2>/dev/null && echo CLA=1 || echo CLA=0; else echo CLA=0; fi; if [ -f %SDIR%/.adb_guard_pause ]; then echo GP=1; else echo GP=0; fi" > "%TMPF%" 2>nul

set "ONLINE=0"
for /f "usebackq tokens=1,* delims==" %%a in ("%TMPF%") do (
    set "D_%%a=%%b"
    set "ONLINE=1"
)

REM === Дата последней очистки ===
set "LCDATE=нет данных"
if defined D_LC call :ts_date "!D_LC!"

cls
echo.
echo !CC!+--------------------------------------------------+!C0!
echo !CC!!CB!^|                LED DASHBOARD                    ^|!C0!
echo !CC!+--------------------------------------------------+!C0!
echo !DIM!  !DEV!   %TIME:~0,8%!C0!
echo !CC!+--------------------------------------------------+!C0!

if "!ONLINE!"=="1" goto :show_data
echo !CR!  УСТРОЙСТВО НЕ ОТВЕЧАЕТ!C0!
echo !DIM!  Проверьте подключение / адрес!C0!
goto :show_footer

:show_data
REM --- сервис ---
if "!D_SVC!"=="running" echo   Сервис led_monitor    !CG!running!C0!
if not "!D_SVC!"=="running" echo   Сервис led_monitor    !CR!!D_SVC!!C0!

REM --- watchdog ---
if "!D_WDA!"=="1" echo   Watchdog              !CG!жив!C0!  PID !D_WDPID!
if not "!D_WDA!"=="1" echo   Watchdog              !CR!не работает!C0!

REM --- cleaner ---
if "!D_CLA!"=="1" echo   Cache cleaner         !CG!жив!C0!  PID !D_CLPID!
if not "!D_CLA!"=="1" echo   Cache cleaner         !CR!не работает!C0!

echo !CC!+--------------------------------------------------+!C0!

REM --- счётчик ребутов ---
if not defined D_RB echo   Ребутов подряд        !CG!0!C0!
if defined D_RB if "!D_RB!"=="0" echo   Ребутов подряд        !CG!0!C0!
if defined D_RB if "!D_RB!"=="3" echo   Ребутов подряд        !CR!!D_RB! - ЛИМИТ!C0!
if defined D_RB if not "!D_RB!"=="3" if not "!D_RB!"=="0" echo   Ребутов подряд        !CY!!D_RB!!C0!

echo   Последняя очистка     !LCDATE!

REM --- место ---
if not defined D_USE goto :skip_use
if !D_USE! GEQ 90 echo   Занято /data          !CR!!D_USE!%%!C0!
if !D_USE! LSS 90 if !D_USE! GEQ 75 echo   Занято /data          !CY!!D_USE!%%!C0!
if !D_USE! LSS 75 echo   Занято /data          !CG!!D_USE!%%!C0!
:skip_use

echo !CC!+--------------------------------------------------+!C0!
echo !DIM!  ДОСТУП!C0!
if "!D_TS!"=="0" echo   Порт 5555             !CG!закрыт!C0!
if "!D_TS!"=="" echo   Порт 5555             !CG!закрыт!C0!
if not "!D_TS!"=="0" if not "!D_TS!"=="" echo   Порт 5555             !CY!открыт [!D_TS!]!C0!
if "!D_WA!"=="1" echo   Wireless Debugging    !CY!включён!C0!
if not "!D_WA!"=="1" echo   Wireless Debugging    !DIM!выключен!C0!
if "!D_GP!"=="1" echo   Сторож порта          !CY!НА ПАУЗЕ!C0!
if not "!D_GP!"=="1" echo   Сторож порта          !CG!активен!C0!
if "!D_DBG!"=="1" echo   Watchdog пауза        !CR!ВКЛ - сети не следит!C0!
echo   SELinux               !DIM!!D_SE!!C0!

echo !CC!+--------------------------------------------------+!C0!
echo !DIM!  ПОСЛЕДНИЕ СОБЫТИЯ!C0!
"%ADB_EXE%" -s "%DEV%" shell "tail -3 %SDIR%/watchdog.log 2>/dev/null" > "%LOGF%" 2>nul
setlocal disabledelayedexpansion
for /f "usebackq delims=" %%L in ("%LOGF%") do echo   %%L
endlocal

:show_footer
echo !CC!+--------------------------------------------------+!C0!
echo !DIM!  R обновить сейчас    Q выход    авто: 10 сек!C0!
del "%TMPF%" >nul 2>&1
del "%LOGF%" >nul 2>&1
if "!NI!"=="1" goto :end
choice /c RQ /t 10 /d R /n >nul
if errorlevel 2 goto :end
goto :refresh

:clear_vars
set "D_SVC="
set "D_WDPID="
set "D_CLPID="
set "D_WDA="
set "D_CLA="
set "D_RB="
set "D_LC="
set "D_USE="
set "D_TP="
set "D_TS="
set "D_WA="
set "D_SE="
set "D_DBG="
set "D_GP="
goto :eof

:ts_date
set "TS=%~1"
echo %TS%| findstr /R "^[0-9][0-9]*$" >nul
if errorlevel 1 goto :eof
for /f "usebackq delims=" %%a in (`powershell -NoProfile -Command "[DateTimeOffset]::FromUnixTimeSeconds(%TS%).ToLocalTime().ToString('MM-dd HH:mm')"`) do set "LCDATE=%%a"
goto :eof

:fail
pause
exit /b 1
:end
del "%TMPF%" >nul 2>&1
del "%LOGF%" >nul 2>&1
cls
exit /b 0