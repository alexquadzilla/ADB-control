@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Collect Logs

set "SDIR=/data/local/tmp/scripts"
set "VDIR=/vendor/etc/init"
set "FOLDER="
set "TARGET="

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail_target

if defined FOLDER goto :folder_ok
for /f %%a in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%a"
set "FOLDER=logs_!STAMP!"
:folder_ok

mkdir "%FOLDER%" >nul 2>&1
if not exist "%FOLDER%\" goto :fail_mkdir
mkdir "%FOLDER%\device_scripts" >nul 2>&1

echo.
echo ========================================
echo  Сбор логов LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo  Папка:      %CD%\%FOLDER%
echo ========================================

echo.
echo [1/8] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
%ADB% wait-for-device
"%ADB_EXE%" -s "%DEV%" shell id > "%TEMP%\led_cl_id.txt" 2>nul
findstr /C:"uid=0" "%TEMP%\led_cl_id.txt" >nul 2>&1
if not errorlevel 1 goto :root_ok
echo   ВНИМАНИЕ: root не получен. Логи могут быть недоступны.
echo   Если подключались по Wireless Debugging - порт мог смениться.
goto :root_done
:root_ok
echo   OK: root получен
:root_done
del "%TEMP%\led_cl_id.txt" >nul 2>&1

echo.
echo [2/8] Логи скриптов...
call :pull_file %SDIR%/watchdog.log watchdog.log
call :pull_file %SDIR%/cache_cleaner.log cache_cleaner.log
call :pull_file %SDIR%/adb_guard.log adb_guard.log

echo.
echo [3/8] Маркеры состояния...
call :pull_file %SDIR%/reboot_counter.txt reboot_counter.txt
call :pull_file %SDIR%/last_clean_timestamp.txt last_clean_timestamp.txt
call :pull_file %SDIR%/last_storage_check.txt last_storage_check.txt

echo.
echo [4/8] PID-файлы...
call :pull_file %SDIR%/watchdog.pid watchdog.pid
call :pull_file %SDIR%/cache_cleaner.pid cache_cleaner.pid

echo.
echo [5/8] Копии скриптов с устройства...
call :pull_script %SDIR%/network_watchdog.sh network_watchdog.sh
call :pull_script %SDIR%/cache_cleaner.sh cache_cleaner.sh
call :pull_script %VDIR%/led_startup.sh led_startup.sh
call :pull_script %VDIR%/led_monitor.rc led_monitor.rc

echo.
echo [6/8] Проверка версий и флагов...
"%ADB_EXE%" -s "%DEV%" shell "echo WD_PIDFILE:$(grep -c PIDFILE %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_SYNC:$(grep -c sync %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_ROTATE:$(grep -c rotate_log %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_ETH:$(grep -c eth0 %SDIR%/network_watchdog.sh 2>/dev/null); echo WD_DEBUG:$(grep -c debug_pause %SDIR%/network_watchdog.sh 2>/dev/null); echo CL_SHC:$(grep -c 'sh -c' %SDIR%/cache_cleaner.sh 2>/dev/null); echo CL_ROTATE:$(grep -c rotate_log %SDIR%/cache_cleaner.sh 2>/dev/null); echo CL_STORAGE:$(grep -c STORAGE_MARKER %SDIR%/cache_cleaner.sh 2>/dev/null); echo ST_GUARD:$(grep -c GUARD_PAUSE %VDIR%/led_startup.sh 2>/dev/null); echo ST_WIFI:$(grep -c adb_wifi_enabled %VDIR%/led_startup.sh 2>/dev/null); echo RC_ONESHOT:$(grep -c oneshot %VDIR%/led_monitor.rc 2>/dev/null)" > "%FOLDER%\version_check.txt" 2>nul
echo   OK: version_check.txt

"%ADB_EXE%" -s "%DEV%" shell "if [ -f %SDIR%/.adb_guard_pause ]; then echo GUARD_PAUSE:ON; else echo GUARD_PAUSE:OFF; fi; if [ -f %SDIR%/.debug_pause ]; then echo DEBUG_FILE:ON; else echo DEBUG_FILE:OFF; fi; if [ -f %SDIR%/.first_run_after_install ]; then echo FIRST_RUN:ON; else echo FIRST_RUN:OFF; fi; echo DEBUG_PROP:$(getprop persist.led.debug)" > "%FOLDER%\flags_state.txt" 2>nul
echo   OK: flags_state.txt

echo.
echo [7/8] Системный logcat...
"%ADB_EXE%" -s "%DEV%" logcat -d -b main,system,crash,events,kernel -v threadtime > "%FOLDER%\logcat.txt" 2>nul
if exist "%FOLDER%\logcat.txt" goto :logcat_size
echo   [нет] logcat.txt не создан
goto :logcat_done
:logcat_size
for %%F in ("%FOLDER%\logcat.txt") do if %%~zF GTR 0 goto :logcat_ok
echo   [пусто] logcat.txt - 0 байт. Возможно logd отключён в прошивке.
goto :logcat_done
:logcat_ok
for %%F in ("%FOLDER%\logcat.txt") do echo   [OK] logcat.txt - %%~zF байт
:logcat_done

echo.
echo [8/8] Информация об устройстве...
set "INFO=%FOLDER%\device_info.txt"
echo === Сбор логов LED-экрана === > "%INFO%"
echo Дата сбора: %date% %time% >> "%INFO%"
echo Устройство: %DEV% >> "%INFO%"
echo Режим: %MODE% >> "%INFO%"
echo. >> "%INFO%"
echo === Свойства === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "getprop ro.product.model; getprop ro.build.type; getprop ro.build.version.release; getprop ro.build.display.id; getprop ro.serialno" >> "%INFO%" 2>nul
echo. >> "%INFO%"
echo === Статус сервисов === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "echo -n 'init.svc.led_monitor: '; getprop init.svc.led_monitor; echo -n 'init.svc.adbd: '; getprop init.svc.adbd" >> "%INFO%" 2>nul
echo. >> "%INFO%"
echo === Сетевой ADB === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "echo -n 'persist.adb.tcp.port: '; getprop persist.adb.tcp.port; echo -n 'service.adb.tcp.port: '; getprop service.adb.tcp.port; echo -n 'adb_wifi_enabled: '; settings get global adb_wifi_enabled" >> "%INFO%" 2>nul
echo. >> "%INFO%"
echo === SELinux === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "getenforce" >> "%INFO%" 2>nul
echo. >> "%INFO%"
echo === Свободное место === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "df -h | grep -E ' /data$' || df -h /data | tail -1" >> "%INFO%" 2>nul
echo. >> "%INFO%"
echo === Файлы на устройстве === >> "%INFO%"
"%ADB_EXE%" -s "%DEV%" shell "ls -l %SDIR%/ %VDIR%/led_startup.sh %VDIR%/led_monitor.rc 2>/dev/null" >> "%INFO%" 2>nul
echo   OK: device_info.txt

echo.
echo ========================================
echo  СБОР ЗАВЕРШЁН
echo ========================================
echo.
echo Папка: %CD%\%FOLDER%
echo.
dir /b "%FOLDER%" 2>nul
echo.

call :show_tail "%FOLDER%\watchdog.log" "watchdog.log" 10
call :show_tail "%FOLDER%\cache_cleaner.log" "cache_cleaner.log" 6
call :show_tail "%FOLDER%\adb_guard.log" "adb_guard.log" 5

echo.
echo ========================================
echo  Маркеры времени
echo ========================================
call :ts_date "%FOLDER%\last_clean_timestamp.txt" "Последняя очистка кэша"
call :ts_date "%FOLDER%\last_storage_check.txt" "Последняя проверка места"
echo.
goto :end

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="usb" set "TARGET=usb"
if /I "%A%"=="usb" goto :eof
echo "%A%"| find ":" >nul
if not errorlevel 1 set "TARGET=%A%"
if not errorlevel 1 goto :eof
echo "%A%"| findstr /R /C:"^[0-9][0-9]*\.[0-9]" >nul
if not errorlevel 1 set "TARGET=%A%"
if not errorlevel 1 goto :eof
if not defined FOLDER set "FOLDER=%A%"
if not defined FOLDER goto :eof
if not defined TARGET set "TARGET=%A%"
goto :eof

:pull_file
set "RP=%~1"
set "LN=%~2"
if exist "%FOLDER%\%LN%" del "%FOLDER%\%LN%" >nul 2>&1
"%ADB_EXE%" -s "%DEV%" pull "%RP%" "%FOLDER%\%LN%" >nul 2>&1
if exist "%FOLDER%\%LN%" goto :pf_ok
echo   [нет] %LN%
goto :eof
:pf_ok
for %%F in ("%FOLDER%\%LN%") do echo   [OK] %LN% - %%~zF байт
goto :eof

:pull_script
set "RP=%~1"
set "LN=%~2"
"%ADB_EXE%" -s "%DEV%" pull "%RP%" "%FOLDER%\device_scripts\%LN%" >nul 2>&1
if exist "%FOLDER%\device_scripts\%LN%" goto :ps_ok
echo   [нет] %LN%
goto :eof
:ps_ok
for %%F in ("%FOLDER%\device_scripts\%LN%") do echo   [OK] device_scripts\%LN% - %%~zF байт
goto :eof

:show_tail
if not exist "%~1" goto :eof
for %%F in ("%~1") do if %%~zF EQU 0 goto :eof
echo.
echo ========================================
echo  %~2 - последние %~3 строк
echo ========================================
powershell -NoProfile -Command "[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-Content -LiteralPath '%~1' -Encoding UTF8 -Tail %~3"
goto :eof

:ts_date
set "TF=%~1"
set "TL=%~2"
set "TV="
if not exist "%TF%" goto :ts_none
for /f "usebackq tokens=1" %%a in ("%TF%") do if not defined TV set "TV=%%a"
if not defined TV goto :ts_none
echo %TV%| findstr /R "^[0-9][0-9]*$" >nul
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
:fail_mkdir
echo ОШИБКА: не удалось создать папку %FOLDER%
pause
exit /b 1
:end
pause
exit /b 0