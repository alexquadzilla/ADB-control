@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Exchange - selective update

set "PS1=%~dp0exchange_diff.ps1"
set "WORK=%TEMP%\led_exchange"
set "RBACKUP=/data/local/tmp/exchange_backup"
set "ASSUME_YES=0"
set "DRY_RUN=0"
set "NO_RESTART=0"
set "FORCE=0"
set "DIRECTION=push"
set "TARGET="
set "HAVE_SEL=0"
set "CUSTOM_STAGE=0"
set "CUSTOM_BITS="
set "MOUNT_TARGETS="
set "RO_LIST="
set "TOTAL=0"

set "SEL_1=0"
set "SEL_2=0"
set "SEL_3=0"
set "SEL_4=0"
set "SEL_5=0"
set "CH_1=0"
set "CH_2=0"
set "CH_3=0"
set "CH_4=0"
set "CH_5=0"

set "F1=network_watchdog.sh"
set "L1=%~dp0network_watchdog.sh"
set "P1=/data/local/tmp/scripts/network_watchdog.sh"
set "B1=755"
set "V1=0"
set "T1="
set "F2=cache_cleaner.sh"
set "L2=%~dp0cache_cleaner.sh"
set "P2=/data/local/tmp/scripts/cache_cleaner.sh"
set "B2=755"
set "V2=0"
set "T2="
set "F3=led_startup.sh"
set "L3=%~dp0led_startup.sh"
set "P3=/vendor/etc/init/led_startup.sh"
set "B3=755"
set "V3=1"
set "T3=/vendor"
set "F4=led_monitor.rc"
set "L4=%~dp0led_monitor.rc"
set "P4=/vendor/etc/init/led_monitor.rc"
set "B4=644"
set "V4=1"
set "T4=/vendor"
set "F5="
set "L5="
set "P5="
set "B5=644"
set "V5=0"
set "T5="

if not exist "%PS1%" goto :no_ps1
if not exist "%WORK%" mkdir "%WORK%" >nul 2>&1

for %%A in (%*) do call :parse_arg "%%~A"
if not "%CUSTOM_STAGE%"=="0" goto :custom_err

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail

for /f %%a in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%a"
set "SESS=%~dp0exchange_backup\!STAMP!"
if not exist "!SESS!" mkdir "!SESS!" >nul 2>&1

echo.
echo ========================================
echo  EXCHANGE - выборочный обмен файлами
echo ========================================
echo  Устройство: %DEV%
echo  Режим: %MODE%
if "%DIRECTION%"=="push" echo  Направление: ПК --^> экран
if "%DIRECTION%"=="pull" echo  Направление: экран --^> ПК
echo  Сессия: !STAMP!
echo  Dry-run: %DRY_RUN%
echo ========================================

echo.
echo [1/5] Получение root...
%ADB% root >nul 2>&1
timeout /t 3 /nobreak >nul
if "%MODE%"=="wifi" "%ADB_EXE%" connect "%DEV%" >nul 2>&1
%ADB% wait-for-device
%ADB% shell id | find "uid=0" >nul
if errorlevel 1 goto :no_root
echo   OK: root получен

if not "%SEL_5%"=="1" goto :custom_done
if not defined L5 goto :custom_err
if not defined P5 goto :custom_err
if exist "%L5%\" goto :custom_dir
for %%f in ("%L5%") do set "F5=%%~nxf"
goto :custom_bits
:custom_dir
"%ADB_EXE%" -s "%DEV%" shell "basename '!P5!'" > "%WORK%\rbase.txt" 2>nul
set "RBASE="
for /f "usebackq delims=" %%a in ("%WORK%\rbase.txt") do if not defined RBASE set "RBASE=%%a"
del "%WORK%\rbase.txt" >nul 2>&1
if not defined RBASE goto :custom_err
set "F5=!RBASE!"
set "L5=!L5!\!RBASE!"
:custom_bits
set "EXT=%F5:~-3%"
if /I "%EXT%"==".sh" set "B5=755"
if defined CUSTOM_BITS set "B5=%CUSTOM_BITS%"
set "V5=0"
set "T5="
echo "%P5%"| findstr /B /C:"/vendor/" >nul
if not errorlevel 1 goto :cp_vendor
echo "%P5%"| findstr /B /C:"/system/" >nul
if not errorlevel 1 goto :cp_system
echo "%P5%"| findstr /B /C:"/product/" >nul
if not errorlevel 1 goto :cp_product
echo "%P5%"| findstr /B /C:"/odm/" >nul
if not errorlevel 1 goto :cp_odm
goto :cp_done
:cp_vendor
set "V5=1"
set "T5=/vendor"
goto :cp_done
:cp_system
set "V5=1"
set "T5=/system"
goto :cp_done
:cp_product
set "V5=1"
set "T5=/product"
goto :cp_done
:cp_odm
set "V5=1"
set "T5=/odm"
:cp_done
echo "%P5%"| findstr /I /C:"init.amlogic" /C:"startdsp" /C:"/init.rc" >nul
if not errorlevel 1 goto :custom_blocked
echo   Custom: !F5!  --^>  !P5!  [chmod !B5!]
echo "%P5%"| findstr /C:"/data/local/tmp/" /C:"/vendor/etc/init/" /C:"/system/etc/init/" >nul
if not errorlevel 1 goto :custom_done
echo.
echo   ВНИМАНИЕ: нестандартный путь !P5!
if "%ASSUME_YES%"=="1" goto :custom_done
set "CW="
set /p CW=Работать с этим путём? (Y/N): 
if /I not "%CW%"=="Y" goto :cancelled
:custom_done

if "%HAVE_SEL%"=="1" goto :selected
echo.
echo Выберите файлы:
echo   1. network_watchdog.sh   -^> /data/local/tmp/scripts/
echo   2. cache_cleaner.sh      -^> /data/local/tmp/scripts/
echo   3. led_startup.sh        -^> /vendor/etc/init/
echo   4. led_monitor.rc        -^> /vendor/etc/init/  [нужен REBOOT]
echo   all - все четыре
echo.
set "PICK="
set /p PICK=Ваш выбор: 
if "!PICK!"=="" goto :fail
set "PICK=!PICK:,= !"
for %%N in (!PICK!) do call :add_sel %%N
:selected
if "%SEL_1%%SEL_2%%SEL_3%%SEL_4%%SEL_5%"=="00000" goto :nothing_selected

echo.
echo [2/5] Анализ изменений...
for %%N in (1 2 3 4 5) do call :analyze %%N
for %%N in (1 2 3 4 5) do call :count %%N
if "%TOTAL%"=="0" goto :all_same

echo.
echo ========================================
echo  К ОБМЕНУ: %TOTAL% файл(ов)
echo ========================================
if "%DRY_RUN%"=="1" goto :dry_end
if "%ASSUME_YES%"=="1" goto :do_apply
set "OK="
set /p OK=Продолжить? (Y/N): 
if /I not "%OK%"=="Y" goto :cancelled

:do_apply
echo.
echo [3/5] Подготовка разделов...
if "%DIRECTION%"=="pull" goto :mount_skip
if not defined MOUNT_TARGETS goto :mount_skip
for %%M in (%MOUNT_TARGETS%) do call :do_mount %%M
%ADB% shell "mkdir -p %RBACKUP%" >nul 2>&1
goto :mount_done
:mount_skip
echo   Не требуется
:mount_done

echo.
echo [4/5] Обмен и проверка...
for %%N in (1 2 3 4 5) do call :apply %%N

echo.
echo [5/5] Перезапуск сервисов...
if "%DIRECTION%"=="pull" goto :restart_pull
if "%NO_RESTART%"=="1" goto :restart_skip
if "%CH_1%"=="1" call :restart_one network_watchdog.sh watchdog.pid
if "%CH_2%"=="1" call :restart_one cache_cleaner.sh cache_cleaner.pid
if "%CH_3%"=="1" goto :warn_startup
if "%CH_4%"=="1" goto :warn_rc
if "%CH_5%"=="1" goto :warn_custom
goto :restart_done
:restart_pull
echo   Не требуется - на устройстве ничего не менялось
goto :restart_done
:restart_skip
echo   Пропущено (--no-restart)
goto :restart_done

:warn_startup
echo.
echo   ВНИМАНИЕ: заменён led_startup.sh.
echo   Запущенный led_monitor работает по старой копии.
echo   Без маркера .first_run_after_install перезапуск ОТКЛЮЧИТ сетевой ADB.
set "MK="
set /p MK=Создать маркер и перезапустить led_monitor? (Y/N): 
if /I not "%MK%"=="Y" goto :warn_rc
%ADB% shell "touch /data/local/tmp/scripts/.first_run_after_install"
%ADB% shell "setprop ctl.restart led_monitor"
echo   OK: маркер создан, сервис перезапущен. Скрипты поднимутся через 90 сек.

:warn_rc
if "%CH_4%"=="0" goto :warn_custom
echo.
echo   ВНИМАНИЕ: заменён led_monitor.rc.
echo   init читает .rc ТОЛЬКО при загрузке. Нужен adb reboot.
echo   Скрипт намеренно НЕ перезагружает устройство.

:warn_custom
if "%CH_5%"=="0" goto :restart_done
echo.
echo   Custom-файл обновлён. Перезапуск сервисов не выполнялся.

:restart_done
echo.
echo ========================================
echo  ГОТОВО
echo ========================================
echo  Бэкапы сессии: !SESS!
if "%DIRECTION%"=="push" echo  Бэкапы на устройстве: %RBACKUP%
if "%DIRECTION%"=="push" echo  Проверка: check.bat %DEV%
echo.
pause
exit /b 0

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="--yes" set "ASSUME_YES=1"
if /I "%A%"=="--yes" goto :eof
if /I "%A%"=="--dry-run" set "DRY_RUN=1"
if /I "%A%"=="--dry-run" goto :eof
if /I "%A%"=="--no-restart" set "NO_RESTART=1"
if /I "%A%"=="--no-restart" goto :eof
if /I "%A%"=="--force" set "FORCE=1"
if /I "%A%"=="--force" goto :eof
if /I "%A%"=="--from-screen" set "DIRECTION=pull"
if /I "%A%"=="--from-screen" goto :eof
if /I "%A%"=="--pull" set "DIRECTION=pull"
if /I "%A%"=="--pull" goto :eof
if /I "%A%"=="--custom" set "CUSTOM_STAGE=1"
if /I "%A%"=="--custom" goto :eof
echo "%A%"| findstr /I /C:"--mode=" >nul
if not errorlevel 1 goto :parse_mode
if "%CUSTOM_STAGE%"=="1" goto :custom_local
if "%CUSTOM_STAGE%"=="2" goto :custom_remote
if "%A%"=="1" call :add_sel 1
if "%A%"=="1" goto :eof
if "%A%"=="2" call :add_sel 2
if "%A%"=="2" goto :eof
if "%A%"=="3" call :add_sel 3
if "%A%"=="3" goto :eof
if "%A%"=="4" call :add_sel 4
if "%A%"=="4" goto :eof
if /I "%A%"=="all" call :add_sel all
if /I "%A%"=="all" goto :eof
set "TARGET=%A%"
goto :eof
:parse_mode
for /f "tokens=2 delims==" %%m in ("%A%") do set "CUSTOM_BITS=%%m"
goto :eof
:custom_local
set "L5=%A%"
set "CUSTOM_STAGE=2"
goto :eof
:custom_remote
set "P5=%A%"
set "CUSTOM_STAGE=0"
set "SEL_5=1"
set "HAVE_SEL=1"
goto :eof

:add_sel
if /I "%~1"=="all" goto :sel_all
set "SEL_%~1=1"
set "HAVE_SEL=1"
goto :eof
:sel_all
set "SEL_1=1"
set "SEL_2=1"
set "SEL_3=1"
set "SEL_4=1"
set "HAVE_SEL=1"
goto :eof

:count
set "IDX=%~1"
if "!CH_%IDX%!"=="1" set /a TOTAL+=1
goto :eof

:do_mount
set "MT=%~1"
%ADB% shell "mount -o rw,remount %MT%" >nul 2>&1
%ADB% shell "mount | grep ' %MT% '" | find "rw" >nul
if not errorlevel 1 goto :mount_ok
echo   [WARN] %MT% остался read-only - файлы там будут пропущены
set "RO_LIST=!RO_LIST! %MT%"
goto :eof
:mount_ok
echo   OK: %MT% доступен для записи
goto :eof

:analyze
set "IDX=%~1"
if not "!SEL_%IDX%!"=="1" goto :eof
set "NAME=!F%IDX%!"
set "RPATH=!P%IDX%!"
set "LOCAL=!L%IDX%!"
set "DEVF=%WORK%\dev_%IDX%"
set "NORMF=%WORK%\norm_%IDX%"
set "METAF=%WORK%\meta_%IDX%.txt"
if exist "!DEVF!" del "!DEVF!" >nul 2>&1
"%ADB_EXE%" -s %DEV% pull "!RPATH!" "!DEVF!" >nul 2>&1
if exist "!DEVF!" goto :an_have_dev
if "%DIRECTION%"=="pull" goto :an_no_dev
goto :an_check_local
:an_no_dev
echo   [SKIP] !NAME! - отсутствует на устройстве
goto :eof
:an_have_dev
if "%DIRECTION%"=="pull" goto :an_pull
if not exist "%SESS%\device" mkdir "%SESS%\device" >nul 2>&1
copy /y "!DEVF!" "%SESS%\device\!NAME!" >nul 2>&1
:an_check_local
if exist "!LOCAL!" goto :an_push
echo   [SKIP] !NAME! - локальный файл не найден: !LOCAL!
goto :eof
:an_push
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -New "!LOCAL!" -Old "!DEVF!" -PushFile "!NORMF!" -Meta "!METAF!" -Name "!NAME!" -Direction push
goto :an_read
:an_pull
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -New "!DEVF!" -Old "!LOCAL!" -PushFile "!NORMF!" -Meta "!METAF!" -Name "!NAME!" -Direction pull
:an_read
set "M_STATUS="
set "M_NEW_HASH="
set "M_NEW_SIZE="
set "M_RISK="
for /f "usebackq tokens=1,* delims==" %%a in ("!METAF!") do set "M_%%a=%%b"
if "!M_STATUS!"=="ERROR" goto :an_err
if "!M_STATUS!"=="SAME" goto :an_same
if not "!M_RISK!"=="0" goto :an_risk
goto :an_mark
:an_risk
if "%FORCE%"=="1" goto :an_mark
echo   [BLOCKED] !NAME! - опасные команды. Override: --force
goto :eof
:an_same
if "%FORCE%"=="1" goto :an_mark
echo   [SKIP] !NAME! - идентичен, обмен не нужен
goto :eof
:an_mark
set "CH_%IDX%=1"
set "NH%IDX%=!M_NEW_HASH!"
set "NS%IDX%=!M_NEW_SIZE!"
if "%DIRECTION%"=="pull" goto :eof
if "!V%IDX%!"=="1" set "MOUNT_TARGETS=!MOUNT_TARGETS! !T%IDX%!"
goto :eof
:an_err
echo   [ERROR] не удалось сравнить !NAME!
goto :eof

:apply
set "IDX=%~1"
if not "!CH_%IDX%!"=="1" goto :eof
set "NAME=!F%IDX%!"
set "RPATH=!P%IDX%!"
set "LOCAL=!L%IDX%!"
set "NORMF=%WORK%\norm_%IDX%"
echo.
echo   --- !NAME! ---
if "%DIRECTION%"=="pull" goto :ap_pull
if "!V%IDX%!"=="0" goto :ap_push
echo "!RO_LIST!"| findstr /C:"!T%IDX%!" >nul
if not errorlevel 1 goto :ap_ro
:ap_push
%ADB% shell "mkdir -p $(dirname '!RPATH!')" >nul 2>&1
%ADB% shell "test -f '!RPATH!' && cp '!RPATH!' '%RBACKUP%/!NAME!.%STAMP%' || true" >nul 2>&1
"%ADB_EXE%" -s %DEV% push "!NORMF!" "!RPATH!"
if errorlevel 1 goto :ap_fail
%ADB% shell "chmod !B%IDX%! '!RPATH!'"
set "DH="
"%ADB_EXE%" -s "%DEV%" shell "sha256sum '!RPATH!' 2>/dev/null" > "%WORK%\h_%IDX%.txt" 2>nul
for /f "tokens=1" %%a in ('type "%WORK%\h_%IDX%.txt"') do if not defined DH set "DH=%%a"
if "!DH!"=="" goto :ap_nohash
if /I "!DH!"=="!NH%IDX%!" goto :ap_push_ok
echo   [FAIL] ХЕШ НЕ СОВПАЛ
echo     ожидалось: !NH%IDX%!
echo     на экране: !DH!
echo     откат: adb shell "cp %RBACKUP%/!NAME!.%STAMP% '!RPATH!'"
set "CH_%IDX%=0"
goto :eof
:ap_push_ok
echo   [OK] sha256 совпадает: !DH!
echo   [OK] права !B%IDX%!
goto :eof
:ap_nohash
echo   [WARN] sha256sum недоступен - сверьте файл вручную
goto :eof
:ap_ro
echo   [SKIP] раздел !T%IDX%! только для чтения
set "CH_%IDX%=0"
goto :eof
:ap_pull
if not exist "!LOCAL!" goto :ap_pull_write
if not exist "%SESS%\local" mkdir "%SESS%\local" >nul 2>&1
copy /y "!LOCAL!" "%SESS%\local\!NAME!" >nul 2>&1
:ap_pull_write
for %%f in ("!LOCAL!") do if not exist "%%~dpf" mkdir "%%~dpf" >nul 2>&1
copy /y "!NORMF!" "!LOCAL!" >nul
if errorlevel 1 goto :ap_fail
set "LH="
for /f "usebackq delims=" %%a in (`powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '!LOCAL!').Hash.ToLower()"`) do set "LH=%%a"
if /I "!LH!"=="!NH%IDX%!" goto :ap_pull_ok
echo   [FAIL] хеш локального файла не совпал
set "CH_%IDX%=0"
goto :eof
:ap_pull_ok
echo   [OK] записан локально: !LOCAL!
echo   [OK] sha256: !LH!
goto :eof
:ap_fail
echo   [FAIL] операция не удалась: !NAME!
set "CH_%IDX%=0"
goto :eof

:restart_one
echo   Перезапуск %~1 ...
%ADB% shell "pkill -9 -f %~1" >nul 2>&1
%ADB% shell "rm -f /data/local/tmp/scripts/%~2" >nul 2>&1
timeout /t 1 /nobreak >nul
%ADB% shell "nohup /system/bin/sh /data/local/tmp/scripts/%~1 >/dev/null 2>&1 </dev/null &"
timeout /t 2 /nobreak >nul
%ADB% shell "echo -n '    новый PID: '; cat /data/local/tmp/scripts/%~2 2>/dev/null || echo 'не создан'"
goto :eof

REM ================= ВЫХОДЫ =================

:all_same
echo.
echo Все выбранные файлы идентичны. Ничего не сделано. Override: --force
goto :end_ok
:dry_end
echo.
echo DRY-RUN: изменения показаны, ничего не записано.
goto :end_ok
:cancelled
echo Отменено пользователем.
goto :end_ok
:nothing_selected
echo ОШИБКА: не выбран ни один файл.
goto :fail
:custom_err
echo ОШИБКА: --custom требует ДВА аргумента: локальный путь и удалённый путь.
echo Пример: exchange.bat usb --custom "C:\tmp\my.sh" /data/local/tmp/scripts/my.sh
goto :fail
:custom_blocked
echo.
echo ОШИБКА: путь !P5! относится к критичным загрузочным файлам.
echo Запись в init.amlogic.rc / startdsp.rc / init.rc заблокирована намеренно.
goto :fail
:no_ps1
echo ОШИБКА: не найден exchange_diff.ps1 рядом со скриптом.
goto :fail
:no_root
echo ОШИБКА: root не получен.
echo Если подключались по Wireless Debugging - порт мог смениться: adb mdns services
goto :fail
:end_ok
pause
exit /b 0
:fail
pause
exit /b 1