@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Setup - install

call "%~dp0_adb_target.bat" "%~1"
if errorlevel 1 goto :fail_target

echo.
echo ========================================
echo  Установка скриптов на LED-экран
echo ========================================
echo  adb:        %ADB_EXE%
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo ========================================
echo.

echo [1/7] Подключение...
if "%MODE%"=="wifi" goto :conn_wifi
%ADB% wait-for-device
echo   OK: подключено
goto :conn_done
:conn_wifi
call :connect_retry "%DEV%" 5
if errorlevel 1 goto :fail_conn
:conn_done

echo.
echo [2/7] Получение root...
%ADB% root
call :wait 3
if "%MODE%"=="wifi" goto :root_wifi
%ADB% wait-for-device
goto :root_check
:root_wifi
call :connect_retry "%DEV%" 5
if errorlevel 1 goto :fail_root
:root_check
%ADB% shell id | find "uid=0" >nul
if errorlevel 1 goto :fail_root
echo   OK: uid=0 root

echo.
echo [3/7] Монтирование /vendor в режим записи...
%ADB% shell "mount -o rw,remount /vendor" >nul 2>&1
call :vendor_write_test
if not errorlevel 1 goto :mount_ok
echo   Прямой remount не дал записи (вероятно dm-verity).
echo   Пробую adb remount - overlayfs без отключения verity...
"%ADB_EXE%" -s "%DEV%" remount > "%TEMP%\led_remount.txt" 2>&1
type "%TEMP%\led_remount.txt"
findstr /I /C:"reboot" "%TEMP%\led_remount.txt" >nul 2>&1
if not errorlevel 1 goto :remount_reboot
findstr /I /C:"succeeded" "%TEMP%\led_remount.txt" >nul 2>&1
if errorlevel 1 goto :mount_failed
call :vendor_write_test
if not errorlevel 1 goto :mount_ok
goto :mount_failed
:remount_reboot
echo.
echo   overlayfs настроен, для применения нужна перезагрузка...
%ADB% reboot
call :wait 5
if "%MODE%"=="wifi" goto :rr_wifi
"%ADB_EXE%" -s "%DEV%" wait-for-device
goto :rr_boot
:rr_wifi
call :connect_retry "%DEV%" 5
:rr_boot
call :wait_boot 180
call :ensure_root
%ADB% shell "mount -o rw,remount /vendor" >nul 2>&1
call :vendor_write_test
if not errorlevel 1 goto :mount_ok
goto :mount_failed
:mount_ok
del "%TEMP%\led_remount.txt" >nul 2>&1
echo   OK: /vendor доступен для записи (проверено тестовой записью)
goto :upload

:mount_failed
echo.
echo   ВНИМАНИЕ: /vendor недоступен для записи (remount и overlayfs не помогли).
echo.
echo   Команда disable-verity включает overlayfs и требует перезагрузки.
echo   На части экранов она нарушает включение подсветки после загрузки.
echo   Поэтому по умолчанию она НЕ выполняется.
echo.
echo   Сначала попробуйте установку по USB - часто /vendor
echo   монтируется сразу и verity отключать не нужно.
echo.
set "DV="
set /p DV=Всё же выполнить disable-verity и перезагрузить? (Y/N): 
if /I not "!DV!"=="Y" goto :fail_vendor_ro
"%ADB_EXE%" -s "%DEV%" disable-verity
call :wait 3
echo.
echo Перезагрузка устройства...
%ADB% reboot
echo Ожидание 120 секунд...
call :wait 120
if "%MODE%"=="wifi" goto :verity_new_ip
"%ADB_EXE%" wait-for-device
goto :verity_remount
:verity_new_ip
echo.
echo ПОСЛЕ перезагрузки IP-адрес мог измениться.
echo Узнайте его на экране или в списке клиентов роутера.
echo.
set "NEW_IP="
set /p NEW_IP=Новый адрес IP[:PORT]: 
if "!NEW_IP!"=="" goto :fail_conn
echo !NEW_IP!| find ":" >nul
if errorlevel 1 set "NEW_IP=!NEW_IP!:5555"
set "DEV=!NEW_IP!"
set ADB="%ADB_EXE%" -s "!DEV!"
call :connect_retry "!DEV!" 10
if errorlevel 1 goto :fail_conn
:verity_remount
call :wait 30
%ADB% root
call :wait 3
if "%MODE%"=="wifi" call :connect_retry "!DEV!" 5
%ADB% shell "mount -o rw,remount /vendor" >nul 2>&1
%ADB% shell "mount | grep ' /vendor '" | find "rw" >nul
if errorlevel 1 goto :fail_vendor_ro
echo   OK: /vendor доступен для записи

:upload
echo.
echo [4/7] Загрузка скриптов...
%ADB% shell "mkdir -p /data/local/tmp/scripts"
"%ADB_EXE%" -s "%DEV%" push "%~dp0network_watchdog.sh" /data/local/tmp/scripts/
if errorlevel 1 goto :fail_push
"%ADB_EXE%" -s "%DEV%" push "%~dp0cache_cleaner.sh" /data/local/tmp/scripts/
if errorlevel 1 goto :fail_push
"%ADB_EXE%" -s "%DEV%" push "%~dp0led_startup.sh" /vendor/etc/init/
if errorlevel 1 goto :fail_push
"%ADB_EXE%" -s "%DEV%" push "%~dp0led_monitor.rc" /vendor/etc/init/
if errorlevel 1 goto :fail_push

echo.
echo   Проверка формата и конвертация при необходимости:
call :fix_lf /data/local/tmp/scripts/network_watchdog.sh
call :fix_lf /data/local/tmp/scripts/cache_cleaner.sh
call :fix_lf /vendor/etc/init/led_startup.sh
call :fix_lf /vendor/etc/init/led_monitor.rc

%ADB% shell "chmod 755 /data/local/tmp/scripts/*.sh /vendor/etc/init/led_startup.sh"
%ADB% shell "chmod 644 /vendor/etc/init/led_monitor.rc"
%ADB% shell "touch /data/local/tmp/scripts/.first_run_after_install"
echo   OK: маркер первого запуска создан

echo.
echo [5/7] Проверка файлов на устройстве...
%ADB% shell "ls -l /vendor/etc/init/led_monitor.rc /vendor/etc/init/led_startup.sh"
%ADB% shell "ls -l /data/local/tmp/scripts/*.sh"
echo.
echo   Первые байты (должны быть LF, без \r):
%ADB% shell "od -c /vendor/etc/init/led_startup.sh | head -2"
%ADB% shell "od -c /data/local/tmp/scripts/network_watchdog.sh | head -2"

echo.
echo [6/7] Перезагрузка для регистрации сервиса...
echo   init читает .rc только при загрузке системы.
%ADB% reboot
echo   OK: устройство перезагружается

echo.
echo [7/7] Ожидание загрузки устройства
echo   Ждём boot_completed, затем реальный запуск сервисов
echo   (led_startup.sh стартует их через 90 сек после загрузки)
echo.
if "%MODE%"=="wifi" goto :final_wifi
"%ADB_EXE%" -s "%DEV%" wait-for-device
echo   OK: USB-устройство подключено
goto :final_root

:final_wifi
call :connect_retry "%DEV%" 3
if not errorlevel 1 goto :final_root
set "IPONLY="
for /f "tokens=1 delims=:" %%a in ("%DEV%") do set "IPONLY=%%a"
if "%DEV%"=="%IPONLY%:5555" goto :ask_new_ip
call :connect_retry "%IPONLY%:5555" 3
if errorlevel 1 goto :ask_new_ip
set "DEV=%IPONLY%:5555"
set ADB="%ADB_EXE%" -s "%IPONLY%:5555"
echo   Адрес изменился, используем !DEV!
goto :final_root

:ask_new_ip
echo.
echo Не удалось подключиться к !DEV!
echo После перезагрузки IP или порт мог измениться.
echo Узнайте адрес на экране или в списке клиентов роутера.
echo.
set "NEW_IP="
set /p NEW_IP=Новый адрес IP[:PORT] или Enter чтобы пропустить проверку: 
if "!NEW_IP!"=="" goto :skip_verify
echo !NEW_IP!| find ":" >nul
if errorlevel 1 set "NEW_IP=!NEW_IP!:5555"
set "DEV=!NEW_IP!"
set ADB="%ADB_EXE%" -s "!DEV!"
call :connect_retry "!DEV!" 5
if errorlevel 1 goto :skip_verify
goto :final_root

:final_root
REM Сначала полная загрузка, затем root: сразу после ребута adbd по TCP
REM может быть ещё не готов повыситьcя (проверено на устройстве).
call :wait_boot 180
call :ensure_root
if errorlevel 1 goto :fail_root
echo   OK: uid=0 root
echo.
echo   Ожидание запуска фоновых сервисов...
call :wait_pid watchdog.pid Watchdog 150
call :wait_pid cache_cleaner.pid Cleaner 60
goto :final_check

:final_check
echo.
echo ========================================
echo  Готово: !DEV!
echo ========================================
echo.
echo Статус сервиса init:
%ADB% shell "echo -n '  init.svc.led_monitor: '; getprop init.svc.led_monitor"
echo.
echo Проверка PID-файлов:
call :pid_status watchdog.pid Watchdog
call :pid_status cache_cleaner.pid Cleaner
echo.
echo Лог watchdog:
%ADB% shell "tail -5 /data/local/tmp/scripts/watchdog.log 2>/dev/null || echo '  лог отсутствует'"
echo.
echo Лог cache_cleaner:
%ADB% shell "tail -3 /data/local/tmp/scripts/cache_cleaner.log 2>/dev/null || echo '  лог отсутствует'"
echo.
echo Сетевой ADB:
%ADB% shell "echo -n '  persist.adb.tcp.port: '; getprop persist.adb.tcp.port"
%ADB% shell "echo -n '  service.adb.tcp.port: '; getprop service.adb.tcp.port"
%ADB% shell "echo -n '  adb_wifi_enabled: '; settings get global adb_wifi_enabled"
echo.
>"%TEMP%\led_setup_last_target.txt" echo !DEV!
if "%MODE%"=="wifi" goto :tip_static
goto :done
:tip_static
echo ========================================
echo  РЕКОМЕНДАЦИЯ: статический IP
echo ========================================
echo Чтобы адрес не менялся после перезагрузки, задайте
echo статический IP в настройках Wi-Fi на экране или
echo привяжите MAC к IP на роутере.
echo.
goto :done

:skip_verify
echo.
echo Проверка пропущена. Устройство установлено, но статус не подтверждён.
echo Проверьте вручную, когда узнаете адрес:
echo   check.bat IP:PORT
echo.
goto :done

REM ================= ПОДПРОГРАММЫ =================

:connect_retry
set "TARGET=%~1"
set "MAX=%~2"
set "ATTEMPT=0"
:retry_loop
set /a ATTEMPT+=1
echo   Попытка подключения !ATTEMPT!/%MAX%...
"%ADB_EXE%" connect %TARGET% >nul 2>&1
call :wait 2
"%ADB_EXE%" -s %TARGET% shell id >nul 2>&1
if not errorlevel 1 goto :retry_ok
if !ATTEMPT! LSS %MAX% goto :retry_loop
exit /b 1
:retry_ok
echo   OK: подключено
exit /b 0

:wait
REM Пауза %1 секунд. ping вместо timeout: timeout завершается
REM сразу при перенаправленном stdin (неинтерактивный запуск).
set /a "WN=%~1+1"
ping -n %WN% 127.0.0.1 >nul
goto :eof

:ensure_root
REM Root с повторными попытками. Сразу после ребута adbd (особенно по TCP)
REM может быть ещё не готов повыситьcя - шлём root: повторно, а не один раз.
set "ER_TRY=0"
:er_loop
"%ADB_EXE%" -s "%DEV%" shell id > "%TEMP%\led_id.txt" 2>nul
findstr /C:"uid=0" "%TEMP%\led_id.txt" >nul 2>&1
if not errorlevel 1 goto :er_ok
set /a ER_TRY+=1
if !ER_TRY! GTR 12 goto :er_fail
%ADB% root >nul 2>&1
call :wait 3
if "%MODE%"=="wifi" goto :er_reconn_wifi
"%ADB_EXE%" -s "%DEV%" wait-for-device
goto :er_loop
:er_reconn_wifi
call :connect_retry "%DEV%" 3
goto :er_loop
:er_ok
del "%TEMP%\led_id.txt" >nul 2>&1
exit /b 0
:er_fail
del "%TEMP%\led_id.txt" >nul 2>&1
exit /b 1

:vendor_write_test
REM Решающая проверка записи в /vendor (флаги mount могут обманывать)
"%ADB_EXE%" -s "%DEV%" shell "touch /vendor/etc/init/.wtest && rm /vendor/etc/init/.wtest && echo WRITE_OK" > "%TEMP%\led_wtest.txt" 2>nul
findstr /B /C:"WRITE_OK" "%TEMP%\led_wtest.txt" >nul 2>&1
if errorlevel 1 goto :vwt_fail
del "%TEMP%\led_wtest.txt" >nul 2>&1
exit /b 0
:vwt_fail
del "%TEMP%\led_wtest.txt" >nul 2>&1
exit /b 1

:wait_boot
REM %1 = максимум секунд; ждёт sys.boot_completed=1
set "WB_MAX=%~1"
set /a WB_DONE=0
:wb_loop
"%ADB_EXE%" -s "%DEV%" shell getprop sys.boot_completed > "%TEMP%\led_boot.txt" 2>nul
findstr /B /C:"1" "%TEMP%\led_boot.txt" >nul 2>&1
if not errorlevel 1 goto :wb_ok
if !WB_DONE! GEQ %WB_MAX% goto :wb_timeout
call :wait 5
set /a WB_DONE+=5
goto :wb_loop
:wb_ok
del "%TEMP%\led_boot.txt" >nul 2>&1
echo   OK: система загружена (boot_completed=1)
exit /b 0
:wb_timeout
del "%TEMP%\led_boot.txt" >nul 2>&1
echo   ВНИМАНИЕ: boot_completed не получен за %WB_MAX% сек
exit /b 1

:wait_pid
REM %1=PID-файл %2=метка %3=макс секунд; ждёт живой процесс
set "WP_FILE=%~1"
set "WP_LBL=%~2"
set "WP_MAX=%~3"
set /a WP_DONE=0
:wp_loop
set "WP_STATE="
"%ADB_EXE%" -s "%DEV%" shell "P=$(cat /data/local/tmp/scripts/%WP_FILE% 2>/dev/null); P=${P:-0}; if [ $P -eq 0 ] 2>/dev/null; then echo MISSING; elif kill -0 $P 2>/dev/null; then echo ALIVE:$P; else echo DEAD:$P; fi" > "%TEMP%\led_wp.txt" 2>nul
for /f "usebackq tokens=1 delims=:" %%a in ("%TEMP%\led_wp.txt") do set "WP_STATE=%%a"
if "!WP_STATE!"=="ALIVE" goto :wp_ok
if !WP_DONE! GEQ %WP_MAX% goto :wp_timeout
call :wait 5
set /a WP_DONE+=5
goto :wp_loop
:wp_ok
set "WP_PID="
for /f "usebackq tokens=2 delims=:" %%a in ("%TEMP%\led_wp.txt") do set "WP_PID=%%a"
del "%TEMP%\led_wp.txt" >nul 2>&1
echo   OK: %WP_LBL% жив - PID !WP_PID!
exit /b 0
:wp_timeout
del "%TEMP%\led_wp.txt" >nul 2>&1
echo   ВНИМАНИЕ: %WP_LBL% не поднялся за %WP_MAX% сек
exit /b 1

:fix_lf
set "RP=%~1"
"%ADB_EXE%" -s "%DEV%" shell "if grep -q $'\r' '%RP%' 2>/dev/null; then echo CRLF; else echo LF; fi" > "%TEMP%\led_lf.txt" 2>nul
findstr /C:"CRLF" "%TEMP%\led_lf.txt" >nul 2>&1
if errorlevel 1 goto :lf_ok
echo     %RP%: CRLF - конвертирую в LF
%ADB% shell "sed -i 's/\r$//' '%RP%'"
goto :lf_done
:lf_ok
echo     %RP%: LF - конвертация не требуется
:lf_done
del "%TEMP%\led_lf.txt" >nul 2>&1
goto :eof

:pid_status
set "PF=%~1"
set "LBL=%~2"
set "PS_STATE="
set "PS_PID="
REM Без case *[!0-9]*: символ ! съедается delayed expansion (правило README).
"%ADB_EXE%" -s "%DEV%" shell "P=$(cat /data/local/tmp/scripts/%PF% 2>/dev/null); P=${P:-0}; if [ $P -eq 0 ] 2>/dev/null; then echo MISSING; elif kill -0 $P 2>/dev/null; then echo ALIVE:$P; else echo DEAD:$P; fi" > "%TEMP%\led_pid.txt" 2>nul
for /f "usebackq tokens=1 delims=:" %%a in ("%TEMP%\led_pid.txt") do set "PS_STATE=%%a"
for /f "usebackq tokens=2 delims=:" %%a in ("%TEMP%\led_pid.txt") do set "PS_PID=%%a"
del "%TEMP%\led_pid.txt" >nul 2>&1
if "!PS_STATE!"=="ALIVE" echo   %LBL%: жив, PID !PS_PID!
if "!PS_STATE!"=="DEAD" echo   %LBL%: PID-файл есть, процесс мёртв ^(!PS_PID!^)
if "!PS_STATE!"=="MISSING" echo   %LBL%: PID-файл отсутствует
if "!PS_STATE!"=="" echo   %LBL%: не удалось прочитать статус
if "!PS_STATE!"=="ALIVE" goto :eof
echo     Если статус не ALIVE - перезапустите сервис и проверьте через 120 сек:
echo       adb shell "setprop ctl.restart led_monitor"
echo       check.bat %DEV%
goto :eof

REM ================= ВЫХОДЫ =================

:fail_target
echo ОШИБКА: не удалось выбрать устройство.
pause
exit /b 1
:fail_conn
echo ОШИБКА: не удалось подключиться к устройству.
pause
exit /b 1
:fail_root
echo ОШИБКА: root не получен.
echo Если подключались по Wireless Debugging - порт мог смениться.
echo Узнайте новый: adb mdns services
pause
exit /b 1
:fail_push
echo ОШИБКА: не удалось загрузить файлы.
echo Проверьте: устройство в adb devices, /vendor в rw,
echo и что все 4 файла лежат рядом с install.bat
pause
exit /b 1
:fail_vendor_ro
echo.
echo ОШИБКА: /vendor недоступен для записи. Установка прервана.
echo Рекомендуется подключить экран по USB и повторить:
echo   install.bat usb
pause
exit /b 1
:done
pause
exit /b 0