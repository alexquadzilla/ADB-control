@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Full Logger

REM ============================================================
REM  full_logger.bat - сбор диагностики с LED-экрана
REM
REM  full_logger.bat [папка] [usb^|IP[:PORT]] [--snapshot^|--ring^|--menu]
REM  full_logger.bat --out=logs --dev=192.168.1.2:5555 --snapshot
REM ============================================================

set "ADB="
set "RINGDIR=/data/local/tmp/diag"
set "STAGEDIR=/data/local/tmp/diag_stage"
set "CONNTYPE="
set "SERIAL="
set "SHPREFIX="
set "RUN_MODE=menu"
set "KEEP_DAYS=14"
set "FOLDER_ARG="
set "CONN_ARG="
set "OUT="
set "PID_MAIN=%TEMP%\fl_ring_main.pid"
set "PID_KERNEL=%TEMP%\fl_ring_kernel.pid"
set "PID_TRIG=%TEMP%\fl_trig.pid"

REM ================= ПОИСК adb.exe =================
if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%~dp0..\adb.exe" set "ADB=%~dp0..\adb.exe"
if not defined ADB if exist "%~dp0..\..\adb.exe" set "ADB=%~dp0..\..\adb.exe"
if not defined ADB goto :adb_path_try
goto :adb_ok
:adb_path_try
where adb >nul 2>&1
if not errorlevel 1 set "ADB=adb"
if not defined ADB goto :fail_adb
:adb_ok

REM ================= РАЗБОР АРГУМЕНТОВ =================
for %%A in (%*) do call :parse_arg "%%~A"

REM ================= ИМЯ ПАПКИ =================
if defined FOLDER_ARG goto :out_named
for /f %%a in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%a"
set "OUT=logs_!STAMP!"
goto :out_done
:out_named
set "OUT=%FOLDER_ARG%"
:out_done

mkdir "%OUT%" 2>nul
mkdir "%OUT%\incidents" 2>nul
if not exist "%OUT%\" goto :fail_mkdir

echo.
echo =====================================================
echo  LED FULL LOGGER
echo =====================================================
echo  adb    : %ADB%
echo  Папка  : %CD%\%OUT%
echo  Режим  : %RUN_MODE%
echo =====================================================

REM ================= ОЧИСТКА СТАРЫХ ПАПОК =================
echo.
echo [CLEANUP] Удаление папок logs_* старше %KEEP_DAYS% дней...
set "FL_BASE=%CD%"
set "FL_OUT=%OUT%"
set "FL_KEEP=%KEEP_DAYS%"
powershell -NoProfile -Command "Get-ChildItem -LiteralPath $env:FL_BASE -Directory -Filter 'logs_*' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-[int]$env:FL_KEEP) -and $_.Name -ne $env:FL_OUT } | ForEach-Object { Write-Host ('  removed: ' + $_.Name); Remove-Item -LiteralPath $_.FullName -Recurse -Force }"
echo [OK] Очистка завершена.

REM ================= ПОДКЛЮЧЕНИЕ =================
if not defined CONN_ARG goto :conn_menu
if /I "%CONN_ARG%"=="usb" goto :usb_try
echo "%CONN_ARG%"| findstr /C:":" >nul
if not errorlevel 1 goto :net_set
echo "%CONN_ARG%"| findstr /C:"." >nul
if not errorlevel 1 goto :net_set
set "CONNTYPE=usb"
set "SERIAL=%CONN_ARG%"
goto :usb_verify

:conn_menu
echo.
echo Способ подключения:
echo   1. USB
echo   2. Сеть IP[:PORT]
set "CC="
set /p CC=Выбор: 
if "%CC%"=="1" goto :usb_try
if "%CC%"=="2" goto :ask_ip
echo Неверный выбор.
goto :conn_menu

:usb_try
echo.
echo Поиск USB-устройств...
"%ADB%" devices
set "SERIAL="
"%ADB%" devices > "%TEMP%\fl_dev.txt" 2>&1
for /f "tokens=1,2" %%A in ('type "%TEMP%\fl_dev.txt"') do call :pick_usb "%%A" "%%B"
del "%TEMP%\fl_dev.txt" >nul 2>&1
if defined SERIAL goto :usb_verify
echo [FAIL] USB-устройство не найдено.
if /I "%RUN_MODE%"=="menu" goto :conn_menu
goto :fail_conn

:pick_usb
if /I not "%~2"=="device" goto :eof
echo "%~1"| findstr /C:":" >nul
if not errorlevel 1 goto :eof
if not defined SERIAL set "SERIAL=%~1"
goto :eof

:usb_verify
set "CONNTYPE=usb"
echo [OK] USB: %SERIAL%
"%ADB%" -s "%SERIAL%" wait-for-device
goto :connected

:ask_ip
set "IPIN="
set /p IPIN=IP или IP:PORT: 
if "!IPIN!"=="" goto :fail_conn
set "CONN_ARG=!IPIN!"
:net_set
echo "%CONN_ARG%"| findstr /C:":" >nul
if not errorlevel 1 goto :net_full
set "SERIAL=%CONN_ARG%:5555"
goto :net_try
:net_full
set "SERIAL=%CONN_ARG%"
:net_try
set "CONNTYPE=net"
echo.
echo Подключение к %SERIAL% ...
"%ADB%" connect "%SERIAL%"
"%ADB%" -s "%SERIAL%" shell id >nul 2>&1
if not errorlevel 1 goto :connected
echo [FAIL] Не удалось подключиться к %SERIAL%
if /I "%RUN_MODE%"=="menu" goto :ask_ip
goto :fail_conn

:connected
"%ADB%" devices > "%OUT%\devices.txt" 2>&1
echo [OK] Подключено: %SERIAL% ^(%CONNTYPE%^)

REM ================= ROOT =================
echo.
echo Получение root...
"%ADB%" -s "%SERIAL%" root > "%OUT%\adb_root.txt" 2>&1
type "%OUT%\adb_root.txt"
timeout /t 3 /nobreak >nul
if /I "%CONNTYPE%"=="net" "%ADB%" connect "%SERIAL%" >nul 2>&1
set /a TRY=0
:root_wait
set /a TRY+=1
"%ADB%" -s "%SERIAL%" shell id > "%OUT%\id_plain.txt" 2>&1
findstr /C:"uid=" "%OUT%\id_plain.txt" >nul 2>&1
if not errorlevel 1 goto :root_check
if !TRY! GEQ 10 goto :fail_root
timeout /t 2 /nobreak >nul
goto :root_wait
:root_check
type "%OUT%\id_plain.txt"
findstr /C:"uid=0" "%OUT%\id_plain.txt" >nul 2>&1
if not errorlevel 1 goto :root_ok
echo [INFO] adb root не дал uid=0. Пробуем su...
set "SU="
"%ADB%" -s "%SERIAL%" shell "su 0 id" > "%OUT%\su_test.txt" 2>&1
findstr /C:"uid=0" "%OUT%\su_test.txt" >nul 2>&1
if not errorlevel 1 set "SU=su 0"
if defined SU goto :su_done
"%ADB%" -s "%SERIAL%" shell "su root id" > "%OUT%\su_test.txt" 2>&1
findstr /C:"uid=0" "%OUT%\su_test.txt" >nul 2>&1
if not errorlevel 1 set "SU=su root"
:su_done
if not defined SU goto :no_root
set "SHPREFIX=%SU%"
echo [INFO] Root через: %SU%
goto :root_ok
:no_root
echo [WARN] Root недоступен. Часть данных не соберётся.
:root_ok

"%ADB%" -s "%SERIAL%" shell "getprop ro.product.model; getprop ro.build.type; getprop ro.build.version.release; getprop ro.build.display.id; getprop ro.serialno; getenforce" > "%OUT%\devinfo.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /proc/uptime; date" > "%OUT%\uptime.txt" 2>&1

if /I "%RUN_MODE%"=="snapshot" goto :opt6
if /I "%RUN_MODE%"=="ring" goto :ring_auto

REM ================= МЕНЮ =================
:menu
echo.
echo =====================================================
echo  1. dmesg
echo  2. START ring + trigger monitor
echo  3. STOP ring + pull
echo  4. logcat dump
echo  5. Thermal snapshot
echo  6. FULL SNAPSHOT
echo  7. Выход
echo =====================================================
set "CHOICE="
set /p CHOICE=Выбор: 
if "%CHOICE%"=="1" goto :opt1
if "%CHOICE%"=="2" goto :opt2
if "%CHOICE%"=="3" goto :opt3
if "%CHOICE%"=="4" goto :opt4
if "%CHOICE%"=="5" goto :opt5
if "%CHOICE%"=="6" goto :opt6
if "%CHOICE%"=="7" goto :quit
echo Неверный выбор.
goto :menu

:opt1
echo.
echo Сбор dmesg...
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% dmesg" > "%OUT%\dmesg.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% dmesg -T" > "%OUT%\dmesg_time.txt" 2>&1
findstr /I /C:"Unknown option" /C:"invalid" "%OUT%\dmesg_time.txt" >nul 2>&1
if not errorlevel 1 del "%OUT%\dmesg_time.txt" >nul 2>&1
echo [OK] dmesg.txt
goto :menu

:opt2
call :start_rings
goto :menu

:ring_auto
call :start_rings
echo.
echo [RING] Мониторинг активен. Нажмите любую клавишу для остановки и выгрузки.
pause >nul
call :stop_rings
call :pull_rings
goto :quit

:opt3
call :stop_rings
call :pull_rings
goto :menu

:opt4
echo.
echo logcat dump...
"%ADB%" -s "%SERIAL%" logcat -d -b main,system,crash,events,kernel -v threadtime > "%OUT%\log.txt" 2>&1
call :check_empty "%OUT%\log.txt" "log.txt"
goto :menu

:opt5
echo.
echo Thermal snapshot...
"%ADB%" -s "%SERIAL%" shell "for z in /sys/class/thermal/thermal_zone*; do if [ -d $z ]; then echo === $z ===; cat $z/type 2>/dev/null; cat $z/temp 2>/dev/null; fi; done" > "%OUT%\thermal_snapshot.txt" 2>&1
echo [OK] thermal_snapshot.txt
goto :menu

REM ================= FULL SNAPSHOT =================
:opt6
echo.
echo [SNAPSHOT] Начало: %TIME%

echo   [1/5] Сеть...
"%ADB%" -s "%SERIAL%" shell "cmd wifi status" > "%OUT%\wifi_status.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cmd wifi list-scan-results" > "%OUT%\wifi_scan.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys wifi" > "%OUT%\wifi_dumpsys.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys connectivity" > "%OUT%\connectivity.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys dhcp" > "%OUT%\dhcp.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "iw dev wlan0 link" > "%OUT%\iw_link.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /proc/net/wireless; echo ---; cat /proc/net/dev" > "%OUT%\net_dev.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "ip -s link show wlan0; ip addr show wlan0; ip route" > "%OUT%\ip_stats.txt" 2>&1
call :wifi_driver_probe

echo   [2/5] Краши и перезагрузки...
"%ADB%" -s "%SERIAL%" shell "getprop ro.boot.bootreason; getprop sys.boot.reason; cat /proc/uptime" > "%OUT%\boot_reason.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% dmesg" > "%OUT%\dmesg.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys dropbox --print data_app_crash,system_app_crash,system_server_crash,system_server_watchdog,last_kmsg" > "%OUT%\dropbox.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'ls -l /data/tombstones /data/anr 2>/dev/null'" > "%OUT%\crash_list.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'rm -rf %STAGEDIR%; mkdir -p %STAGEDIR%/pstore; cp /sys/fs/pstore/* %STAGEDIR%/pstore/ 2>/dev/null'" >nul 2>&1
"%ADB%" -s "%SERIAL%" pull %STAGEDIR%/pstore "%OUT%\pstore" >nul 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% rm -rf %STAGEDIR%" >nul 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% ls /data/tombstones" > "%TEMP%\fl_tomb.txt" 2>&1
for /f "delims=" %%f in ('type "%TEMP%\fl_tomb.txt" ^| findstr /I "tombstone"') do "%ADB%" -s "%SERIAL%" pull "/data/tombstones/%%f" "%OUT%\tombstones\" >nul 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% ls /data/anr" > "%TEMP%\fl_anr.txt" 2>&1
for /f "delims=" %%f in ('type "%TEMP%\fl_anr.txt" ^| findstr /I /V "Permission"') do "%ADB%" -s "%SERIAL%" pull "/data/anr/%%f" "%OUT%\anr\" >nul 2>&1
del "%TEMP%\fl_tomb.txt" "%TEMP%\fl_anr.txt" >nul 2>&1

echo   [3/5] Накопители и память...
"%ADB%" -s "%SERIAL%" shell "df -h; echo ---; df" > "%OUT%\df.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /proc/diskstats" > "%OUT%\diskstats.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /sys/class/mmc_host/mmc0/mmc0:0001/life_time /sys/class/mmc_host/mmc0/mmc0:0001/pre_eol_info 2>/dev/null" > "%OUT%\emmc_health.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'cat /sys/kernel/debug/ufs/*/health_descriptor/* 2>/dev/null'" > "%OUT%\ufs_health.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /proc/loadavg; echo ---; cat /proc/meminfo" > "%OUT%\memory.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "top -b -n 1" > "%OUT%\top.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "ps -A -T" > "%OUT%\threads.txt" 2>&1

echo   [4/5] Система, тепло, питание...
"%ADB%" -s "%SERIAL%" shell "getprop" > "%OUT%\getprop.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "for z in /sys/class/thermal/thermal_zone*; do if [ -d $z ]; then echo === $z ===; cat $z/type 2>/dev/null; cat $z/temp 2>/dev/null; fi; done" > "%OUT%\thermal_snapshot.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys battery" > "%OUT%\power_ac.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'cat /sys/kernel/mm/ksm/run /sys/kernel/mm/ksm/full_scans 2>/dev/null'" > "%OUT%\ksm.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'cat /sys/kernel/debug/usb/devices 2>/dev/null'" > "%OUT%\usb_devices.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "dumpsys media.player" > "%OUT%\media_player.txt" 2>&1

echo   [5/5] logcat и логи наших скриптов...
"%ADB%" -s "%SERIAL%" logcat -d -b main,system,crash,events,kernel -v threadtime > "%OUT%\log.txt" 2>&1
call :check_empty "%OUT%\log.txt" "log.txt"
"%ADB%" -s "%SERIAL%" shell "tail -n 200 /data/local/tmp/scripts/watchdog.log 2>/dev/null" > "%OUT%\watchdog.log" 2>&1
"%ADB%" -s "%SERIAL%" shell "tail -n 100 /data/local/tmp/scripts/cache_cleaner.log 2>/dev/null" > "%OUT%\cache_cleaner.log" 2>&1
"%ADB%" -s "%SERIAL%" shell "tail -n 50 /data/local/tmp/scripts/adb_guard.log 2>/dev/null" > "%OUT%\adb_guard.log" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /data/local/tmp/scripts/reboot_counter.txt 2>/dev/null" > "%OUT%\reboot_counter.txt" 2>&1
"%ADB%" -s "%SERIAL%" shell "cat /data/local/tmp/scripts/last_clean_timestamp.txt 2>/dev/null" > "%OUT%\last_clean_timestamp.txt" 2>&1

echo   [6/6] Kernel ring для сценария 1...
mkdir "%OUT%\device_ring" 2>nul
"%ADB%" -s "%SERIAL%" shell "ls %RINGDIR% 2>/dev/null" > "%TEMP%\fl_ring_ls.txt" 2>nul
for /f "delims=" %%f in ('type "%TEMP%\fl_ring_ls.txt"') do "%ADB%" -s "%SERIAL%" pull "%RINGDIR%/%%f" "%OUT%\device_ring\%%f" >nul 2>&1
del "%TEMP%\fl_ring_ls.txt" >nul 2>&1
if exist "%OUT%\device_ring\ring_kernel.log" goto :snap_ring_ok
"%ADB%" -s "%SERIAL%" shell "logcat -d -b kernel -v threadtime" > "%OUT%\device_ring\ring_kernel.log" 2>&1
:snap_ring_ok

echo.
echo [SNAPSHOT] Готово: %OUT%  (финиш %TIME%)
if /I "%RUN_MODE%"=="snapshot" goto :quit
goto :menu

REM ================= ФУНКЦИИ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="--snapshot" set "RUN_MODE=snapshot"
if /I "%A%"=="--snapshot" goto :eof
if /I "%A%"=="--ring" set "RUN_MODE=ring"
if /I "%A%"=="--ring" goto :eof
if /I "%A%"=="--menu" set "RUN_MODE=menu"
if /I "%A%"=="--menu" goto :eof
echo "%A%"| findstr /I /C:"--out=" >nul
if not errorlevel 1 goto :pa_out
echo "%A%"| findstr /I /C:"--dev=" >nul
if not errorlevel 1 goto :pa_dev
echo "%A%"| findstr /I /C:"--keep=" >nul
if not errorlevel 1 goto :pa_keep
if /I "%A%"=="usb" set "CONN_ARG=usb"
if /I "%A%"=="usb" goto :eof
echo "%A%"| findstr /C:":" >nul
if not errorlevel 1 set "CONN_ARG=%A%"
if not errorlevel 1 goto :eof
echo "%A%"| findstr /R /C:"^[0-9][0-9]*\.[0-9]" >nul
if not errorlevel 1 set "CONN_ARG=%A%"
if not errorlevel 1 goto :eof
if not defined FOLDER_ARG set "FOLDER_ARG=%A%"
if not defined FOLDER_ARG goto :eof
if not defined CONN_ARG set "CONN_ARG=%A%"
goto :eof
:pa_out
for /f "tokens=1,* delims==" %%m in ("%A%") do set "FOLDER_ARG=%%n"
goto :eof
:pa_dev
for /f "tokens=1,* delims==" %%m in ("%A%") do set "CONN_ARG=%%n"
goto :eof
:pa_keep
for /f "tokens=1,* delims==" %%m in ("%A%") do set "KEEP_DAYS=%%n"
goto :eof

:check_empty
if not exist "%~1" goto :ce_missing
for %%F in ("%~1") do if %%~zF GTR 0 goto :ce_ok
echo   [WARN] %~2 пуст. Возможно logd отключён в прошивке.
goto :eof
:ce_ok
echo   [OK] %~2
goto :eof
:ce_missing
echo   [WARN] %~2 не создан.
goto :eof

:wifi_driver_probe
echo     Проверка driver-specific путей...
echo === WiFi driver debug === > "%OUT%\wifi_driver_dbg.txt"
"%ADB%" -s "%SERIAL%" shell "for d in /proc/net/rwnx /sys/kernel/debug/aicwf /sys/kernel/debug/cnss /sys/kernel/debug/mtk_wifi /sys/kernel/debug/ieee80211; do if [ -d $d ]; then echo FOUND:$d; else echo MISSING:$d; fi; done" > "%TEMP%\fl_wifi_paths.txt" 2>nul
for /f "tokens=1,* delims=:" %%s in ('type "%TEMP%\fl_wifi_paths.txt"') do call :wifi_path_note "%%s" "%%t"
for /f "tokens=1,* delims=:" %%s in ('findstr /B /C:"FOUND:" "%TEMP%\fl_wifi_paths.txt"') do call :wifi_path_dump "%%t"
del "%TEMP%\fl_wifi_paths.txt" >nul 2>&1
goto :eof

:wifi_path_note
echo   %~2 : %~1
echo [%~1] %~2 >> "%OUT%\wifi_driver_dbg.txt"
goto :eof

:wifi_path_dump
echo === %~1 === >> "%OUT%\wifi_driver_dbg.txt"
"%ADB%" -s "%SERIAL%" shell "%SHPREFIX% sh -c 'cat %~1/* 2>/dev/null'" >> "%OUT%\wifi_driver_dbg.txt" 2>&1
goto :eof

:start_rings
echo.
echo Запуск ring-буферов и триггер-монитора...
"%ADB%" -s "%SERIAL%" shell "mkdir -p %RINGDIR%" >nul 2>&1
del "%PID_MAIN%" "%PID_KERNEL%" "%PID_TRIG%" >nul 2>&1
set "FL_ADB=%ADB%"
set "FL_SERIAL=%SERIAL%"
set "FL_PID=%PID_MAIN%"
set "FL_CMD=logcat -b main,system,crash,events -v threadtime -f %RINGDIR%/ring_main.log -r 4096 -n 8"
powershell -NoProfile -Command "$p = Start-Process -FilePath $env:FL_ADB -ArgumentList @('-s',$env:FL_SERIAL,'shell',$env:FL_CMD) -WindowStyle Minimized -PassThru; $p.Id | Set-Content -LiteralPath $env:FL_PID"
set "FL_PID=%PID_KERNEL%"
set "FL_CMD=logcat -b kernel -v threadtime -f %RINGDIR%/ring_kernel.log -r 2048 -n 6"
powershell -NoProfile -Command "$p = Start-Process -FilePath $env:FL_ADB -ArgumentList @('-s',$env:FL_SERIAL,'shell',$env:FL_CMD) -WindowStyle Minimized -PassThru; $p.Id | Set-Content -LiteralPath $env:FL_PID"
set "TRIG=%~dp0trig_monitor.ps1"
if not exist "%TRIG%" goto :no_trig
set "FL_PID=%PID_TRIG%"
set "FL_TRIG=%TRIG%"
set "FL_OUTDIR=%CD%\%OUT%\incidents"
powershell -NoProfile -Command "$p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',$env:FL_TRIG,'-AdbPath',$env:FL_ADB,'-Serial',$env:FL_SERIAL,'-OutputDir',$env:FL_OUTDIR) -WindowStyle Minimized -PassThru; $p.Id | Set-Content -LiteralPath $env:FL_PID"
echo   [OK] Триггер-монитор запущен.
goto :rings_done
:no_trig
echo   [WARN] trig_monitor.ps1 не найден. Монитор отключён.
:rings_done
echo [OK] Ring-буферы запущены. PID сохранены.
goto :eof

:stop_rings
echo.
echo Остановка фоновых процессов...
call :kill_pid "%PID_MAIN%"
call :kill_pid "%PID_KERNEL%"
call :kill_pid "%PID_TRIG%"
taskkill /f /fi "WINDOWTITLE eq RING_MAIN" >nul 2>&1
taskkill /f /fi "WINDOWTITLE eq RING_KERNEL" >nul 2>&1
taskkill /f /fi "WINDOWTITLE eq TRIG_MONITOR" >nul 2>&1
"%ADB%" -s "%SERIAL%" shell "pkill -f 'logcat -b.*-f %RINGDIR%' 2>/dev/null" >nul 2>&1
echo [OK] Остановлено.
goto :eof

:kill_pid
if not exist "%~1" goto :eof
for /f %%P in ('type "%~1"') do taskkill /f /t /pid %%P >nul 2>&1
del "%~1" >nul 2>&1
goto :eof

:pull_rings
echo.
echo Выгрузка ring-буферов...
"%ADB%" -s "%SERIAL%" pull %RINGDIR% "%OUT%\device_ring" >nul 2>&1
"%ADB%" -s "%SERIAL%" shell "rm -rf %RINGDIR% 2>/dev/null" >nul 2>&1
echo [OK] %OUT%\device_ring
goto :eof

REM ================= ВЫХОДЫ =================

:quit
call :stop_rings
if /I "%CONNTYPE%"=="net" "%ADB%" disconnect "%SERIAL%" >nul 2>&1
echo.
echo =====================================================
echo  Логи: %CD%\%OUT%
echo =====================================================
dir /b "%OUT%" 2>nul
echo.
pause
exit /b 0

:fail_adb
echo [ERROR] adb.exe не найден. Проверьте platform-tools.
pause
exit /b 1
:fail_mkdir
echo [ERROR] Не удалось создать папку: %OUT%
pause
exit /b 1
:fail_conn
echo [ERROR] Подключение не установлено.
pause
exit /b 1
:fail_root
echo [ERROR] Устройство не отвечает после adb root.
echo Если подключались по Wireless Debugging - порт сменился.
echo Узнайте новый: adb mdns services
pause
exit /b 1