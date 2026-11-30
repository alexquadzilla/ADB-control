@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Check - диагностика экрана

set "SDIR=/data/local/tmp/scripts"
set "VDIR=/vendor/etc/init"
set "TMPF=%TEMP%\led_ck.txt"
set "WARN=0"

call "%~dp0_adb_target.bat" "%~1"
if errorlevel 1 goto :fail_target

echo.
echo ========================================
echo  Диагностика LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo ========================================

echo.
echo [0] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" shell id > "%TMPF%" 2>nul
findstr /C:"uid=0" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :root_ok
echo   ВНИМАНИЕ: root не получен. Часть данных будет недоступна.
echo   Если подключались по Wireless Debugging - порт мог смениться.
echo   Узнайте новый: adb mdns services
set /a WARN+=1
goto :root_done
:root_ok
echo   OK: root получен
:root_done
del "%TMPF%" >nul 2>&1

echo.
echo [1] Файлы скриптов на устройстве:
%ADB% shell "ls -l %SDIR%/network_watchdog.sh %SDIR%/cache_cleaner.sh 2>/dev/null || echo '  файлы в /data отсутствуют'"
%ADB% shell "ls -l %VDIR%/led_startup.sh %VDIR%/led_monitor.rc 2>/dev/null || echo '  файлы в /vendor отсутствуют'"

echo.
echo [2] Формат файлов - должен быть LF, без CR:
"%ADB_EXE%" -s "%DEV%" shell "for f in %SDIR%/network_watchdog.sh %SDIR%/cache_cleaner.sh %VDIR%/led_startup.sh %VDIR%/led_monitor.rc; do if [ -f $f ]; then if grep -q $'\r' $f 2>/dev/null; then echo CRLF:$f; else echo LF:$f; fi; else echo MISSING:$f; fi; done" > "%TMPF%" 2>nul
call :fmt_one %SDIR%/network_watchdog.sh network_watchdog.sh
call :fmt_one %SDIR%/cache_cleaner.sh cache_cleaner.sh
call :fmt_one %VDIR%/led_startup.sh led_startup.sh
call :fmt_one %VDIR%/led_monitor.rc led_monitor.rc
del "%TMPF%" >nul 2>&1

echo.
echo [3] Проверка версий - ключевые маркеры эталонных файлов:
"%ADB_EXE%" -s "%DEV%" shell "echo WD_PIDFILE:$(grep -c PIDFILE %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_SYNC:$(grep -c sync %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_ROTATE:$(grep -c rotate_log %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_ETH:$(grep -c eth0 %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_DEBUG:$(grep -c debug_pause %SDIR%/network_watchdog.sh 2>/dev/null); echo CL_SHC:$(grep -c 'sh -c' %SDIR%/cache_cleaner.sh 2>/dev/null); echo CL_ROTATE:$(grep -c rotate_log %SDIR%/cache_cleaner.sh 2>/dev/null); echo ST_GUARD:$(grep -c GUARD_PAUSE %VDIR%/led_startup.sh 2>/dev/null); echo ST_WIFI:$(grep -c adb_wifi_enabled %VDIR%/led_startup.sh 2>/dev/null); echo RC_ONESHOT:$(grep -c oneshot %VDIR%/led_monitor.rc 2>/dev/null)" > "%TMPF%" 2>nul
call :mark WD_PIDFILE 1 "watchdog: PID-контроль"
call :mark WD_SYNC 1 "watchdog: sync перед reboot"
call :mark WD_ROTATE 3 "watchdog: ротация лога в цикле"
call :mark WD_ETH 1 "watchdog: поддержка Ethernet"
call :mark WD_DEBUG 1 "watchdog: флаг обслуживания"
call :mark CL_SHC 3 "cleaner: рабочий find -exec sh -c"
call :mark CL_ROTATE 3 "cleaner: ротация лога в цикле"
call :mark ST_GUARD 1 "startup: сторож порта 5555"
call :mark_zero ST_WIFI "startup: не трогает Wireless Debugging"
call :mark_zero RC_ONESHOT "rc: без oneshot"
del "%TMPF%" >nul 2>&1

echo.
echo [4] PID-файлы и живость процессов:
call :pid_one watchdog.pid Watchdog WD
call :pid_one cache_cleaner.pid Cleaner CL
if "!WD_STATE!"=="ALIVE" goto :wd_alive
echo   ВНИМАНИЕ: watchdog не работает. Перезапуск:
echo     adb shell "setprop ctl.restart led_monitor"
set /a WARN+=1
:wd_alive
if "!CL_STATE!"=="ALIVE" goto :cl_alive
echo   ВНИМАНИЕ: cleaner не работает. Перезапуск:
echo     adb shell "setprop ctl.restart led_monitor"
set /a WARN+=1
:cl_alive

echo.
echo [5] Флаги обслуживания:
"%ADB_EXE%" -s "%DEV%" shell "if [ -f %SDIR%/.adb_guard_pause ]; then echo GUARD:ON; else echo GUARD:OFF; fi; if [ -f %SDIR%/.debug_pause ]; then echo DBGFILE:ON; else echo DBGFILE:OFF; fi; if [ -f %SDIR%/.first_run_after_install ]; then echo FIRSTRUN:ON; else echo FIRSTRUN:OFF; fi; echo DBGPROP:$(getprop persist.led.debug)" > "%TMPF%" 2>nul
call :flag GUARD "Сторож порта 5555 на паузе"
call :flag DBGFILE "Watchdog на паузе - файл"
call :flag FIRSTRUN "Маркер первого запуска"
set "DP="
for /f "usebackq tokens=1,2 delims=:" %%a in ("%TMPF%") do if "%%a"=="DBGPROP" set "DP=%%b"
del "%TMPF%" >nul 2>&1
if "!DP!"=="1" goto :dbg_on
echo   Watchdog на паузе - свойство: нет
goto :dbg_done
:dbg_on
echo   Watchdog на паузе - свойство: ДА [persist.led.debug=1]
echo   ВНИМАНИЕ: watchdog не следит за сетью. Снять:
echo     adb shell "setprop persist.led.debug 0"
set /a WARN+=1
:dbg_done

echo.
echo [6] Watchdog log - последние 10 строк:
%ADB% shell "tail -n 10 %SDIR%/watchdog.log 2>/dev/null || echo '  лог отсутствует'"

echo.
echo [7] Cleaner log - последние 6 строк:
%ADB% shell "tail -n 6 %SDIR%/cache_cleaner.log 2>/dev/null || echo '  лог отсутствует'"

echo.
echo [8] ADB guard log - последние 5 строк:
%ADB% shell "tail -n 5 %SDIR%/adb_guard.log 2>/dev/null || echo '  лог отсутствует - сторож ещё не срабатывал'"

echo.
echo [9] Счётчик перезагрузок:
%ADB% shell "cat %SDIR%/reboot_counter.txt 2>/dev/null || echo '  0 - сбоев сети не было'"

echo.
echo [10] Маркеры времени:
call :show_ts %SDIR%/last_clean_timestamp.txt "Последняя очистка кэша"
call :show_ts %SDIR%/last_storage_check.txt "Последняя проверка места"

echo.
echo [11] Статус сервиса init:
%ADB% shell "echo -n '  init.svc.led_monitor: '; getprop init.svc.led_monitor"

echo.
echo [12] Сетевой ADB:
%ADB% shell "echo -n '  persist.adb.tcp.port: '; getprop persist.adb.tcp.port"
%ADB% shell "echo -n '  service.adb.tcp.port: '; getprop service.adb.tcp.port"
%ADB% shell "echo -n '  adb_wifi_enabled:     '; settings get global adb_wifi_enabled"

echo.
echo [13] SELinux:
%ADB% shell "getenforce"

echo.
echo [14] Свободное место на /data:
%ADB% shell "df -h | grep -E ' /data$' || df -h /data | tail -1"

echo.
echo ========================================
if "!WARN!"=="0" goto :sum_ok
echo  ИТОГ: предупреждений - !WARN!
echo ========================================
echo.
echo  Смотрите пункты с пометкой ВНИМАНИЕ выше.
echo  Если маркеры версий не совпали - обновите файлы:
echo    exchange.bat %DEV% 1,2,3,4
echo.
goto :end
:sum_ok
echo  ИТОГ: все проверки пройдены
echo ========================================
echo.
goto :end

REM ================= ПОДПРОГРАММЫ =================

:fmt_one
set "FP=%~1"
set "FN=%~2"
findstr /B /C:"LF:%FP%" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :fmt_lf
findstr /B /C:"CRLF:%FP%" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :fmt_crlf
echo   %FN%: ОТСУТСТВУЕТ
set /a WARN+=1
goto :eof
:fmt_crlf
echo   %FN%: CRLF - требуется конвертация в LF
set /a WARN+=1
goto :eof
:fmt_lf
echo   %FN%: LF - ок
goto :eof

:mark
set "MK=%~1"
set "MMIN=%~2"
set "MLBL=%~3"
set "MV="
for /f "usebackq tokens=1,2 delims=:" %%a in ("%TMPF%") do if "%%a"=="%MK%" set "MV=%%b"
if not defined MV set "MV=0"
echo %MV%| findstr /R "^[0-9][0-9]*$" >nul 2>&1
if errorlevel 1 set "MV=0"
if %MV% GEQ %MMIN% goto :mark_ok
echo   [!!] %MLBL% - не найдено [%MV%]
set /a WARN+=1
goto :eof
:mark_ok
echo   [OK] %MLBL% [%MV%]
goto :eof

:mark_zero
set "MK=%~1"
set "MLBL=%~2"
set "MV="
for /f "usebackq tokens=1,2 delims=:" %%a in ("%TMPF%") do if "%%a"=="%MK%" set "MV=%%b"
if not defined MV set "MV=0"
echo %MV%| findstr /R "^[0-9][0-9]*$" >nul 2>&1
if errorlevel 1 set "MV=0"
if %MV% EQU 0 goto :mz_ok
echo   [!!] %MLBL% - найдено %MV% вхождений, должно быть 0
set /a WARN+=1
goto :eof
:mz_ok
echo   [OK] %MLBL%
goto :eof

:pid_one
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
if "!PS!"=="ALIVE" echo   %PL%: жив - PID !PP!
if "!PS!"=="DEAD" echo   %PL%: процесс мёртв - PID !PP!
if "!PS!"=="MISSING" echo   %PL%: PID-файл отсутствует
if "!PS!"=="UNKNOWN" echo   %PL%: не удалось прочитать статус
goto :eof

:flag
set "FK=%~1"
set "FL=%~2"
findstr /B /C:"%FK%:ON" "%TMPF%" >nul 2>&1
if not errorlevel 1 goto :flag_on
echo   %FL%: нет
goto :eof
:flag_on
echo   %FL%: ДА
goto :eof

:show_ts
set "TF=%~1"
set "TL=%~2"
set "TV="
"%ADB_EXE%" -s "%DEV%" shell "cat %TF% 2>/dev/null" > "%TMPF%" 2>nul
for /f "usebackq tokens=1" %%a in ("%TMPF%") do if not defined TV set "TV=%%a"
del "%TMPF%" >nul 2>&1
if not defined TV goto :ts_none
echo %TV%| findstr /R "^[0-9][0-9]*$" >nul 2>&1
if errorlevel 1 goto :ts_bad
set "TD="
for /f "usebackq delims=" %%a in (`powershell -NoProfile -Command "[DateTimeOffset]::FromUnixTimeSeconds(%TV%).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss')"`) do set "TD=%%a"
if not defined TD goto :ts_bad
echo   %TL%: !TD!
goto :eof
:ts_bad
echo   %TL%: %TV% - не удалось конвертировать
goto :eof
:ts_none
echo   %TL%: нет данных
goto :eof

REM ================= ВЫХОДЫ =================

:fail_target
echo ОШИБКА: не удалось выбрать устройство.
pause
exit /b 1
:end
pause
exit /b 0