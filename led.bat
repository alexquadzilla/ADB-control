@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Control Center

set "SELF=%~dp0"
set "TFILE=%TEMP%\led_tui_target.txt"

REM === Детект неинтерактивного stdin: timeout ломается при редиректе ===
set "NI=0"
timeout /t 1 /nobreak >nul 2>&1
if errorlevel 1 set "NI=1"

REM === Последнее устройство ===
set "DEVARG="
if exist "%TFILE%" set /p DEVARG=<"%TFILE%"
if not defined DEVARG goto :pick_device
call "%SELF%_adb_target.bat" "!DEVARG!"
if errorlevel 1 goto :pick_device
goto :menu

:pick_device
echo.
echo ========================================
echo  LED - выбор устройства
echo ========================================
call "%SELF%_adb_target.bat" ""
if errorlevel 1 goto :fail
set "DEVARG=!DEV!"
>"%TFILE%" echo !DEVARG!
goto :menu

:menu
if "!NI!"=="1" goto :end
echo.
echo ========================================
echo  LED CONTROL CENTER
echo ========================================
echo  Устройство: !DEVARG!
echo ----------------------------------------
echo  ОБСЛУЖИВАНИЕ
echo   1  Проверка статуса        check.bat
echo   2  Сбор логов              collect_logs.bat
echo   3  Обновить файлы          exchange.bat
echo ----------------------------------------
echo  РАЗВЁРТЫВАНИЕ
echo   4  Установка               install.bat
echo   5  Развёртывание           deploy.bat
echo   6  Переустановка           reinstall.bat
echo   7  Удаление                uninstall.bat
echo ----------------------------------------
echo  ДОСТУП
echo   8  Войти в обслуживание    enable_network_adb
echo   9  Выйти из обслуживания   harden
echo   0  Пульт ДУ                remote.bat
echo ----------------------------------------
echo  ИНСТРУМЕНТЫ
echo   D  Живой дашборд           led_dash.bat
echo   L  Диагностика             led_diag.bat
echo ----------------------------------------
echo   S  Сменить устройство
echo   Q  Выход
echo ========================================
set "K="
set /p K=Выбор: 
if not defined K goto :menu

if /I "%K%"=="Q" goto :end
if /I "%K%"=="S" goto :pick_device
if /I "%K%"=="D" goto :run_dash
if /I "%K%"=="L" goto :run_diag
if "%K%"=="1" goto :run_check
if "%K%"=="2" goto :run_logs
if "%K%"=="3" goto :run_exchange
if "%K%"=="4" goto :run_install
if "%K%"=="5" goto :run_deploy
if "%K%"=="6" goto :run_reinstall
if "%K%"=="7" goto :run_uninstall
if "%K%"=="8" goto :run_enable
if "%K%"=="9" goto :run_harden
if "%K%"=="0" goto :run_remote
echo Неверный выбор.
goto :menu

:run_check
call "%SELF%check.bat" "!DEVARG!"
goto :menu

:run_logs
call "%SELF%collect_logs.bat" "" "!DEVARG!"
goto :menu

:run_exchange
call "%SELF%exchange.bat" "!DEVARG!"
goto :menu

:run_install
call "%SELF%install.bat" "!DEVARG!"
goto :after_install

:run_deploy
call "%SELF%deploy.bat" "!DEVARG!"
goto :after_install

:run_reinstall
call "%SELF%reinstall.bat" "!DEVARG!"
goto :after_install

:run_uninstall
call "%SELF%uninstall.bat" "!DEVARG!"
goto :menu

:run_enable
call "%SELF%enable_network_adb.bat" "!DEVARG!"
goto :menu

:run_harden
call "%SELF%harden.bat" "!DEVARG!"
goto :menu

:run_remote
call "%SELF%remote.bat" "!DEVARG!"
goto :menu

:run_dash
call "%SELF%led_dash.bat" "!DEVARG!"
goto :menu

:run_diag
call "%SELF%led_diag.bat" "!DEVARG!"
goto :menu

:after_install
REM install мог сменить адрес - подхватываем свежий
set "NEWDEV="
if exist "%TEMP%\led_setup_last_target.txt" set /p NEWDEV=<"%TEMP%\led_setup_last_target.txt"
if not defined NEWDEV goto :menu
set "DEVARG=!NEWDEV!"
>"%TFILE%" echo !DEVARG!
goto :menu

:fail
echo.
echo Устройство не выбрано.
pause
exit /b 1

:end
exit /b 0