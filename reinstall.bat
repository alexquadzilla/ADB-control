@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Reinstall - полная переустановка

set "SKIP_HARDEN=0"
set "ASSUME_YES=0"
set "DO_BACKUP=1"
set "TARGET="
set "LASTFILE=%TEMP%\led_setup_last_target.txt"
set "RC=0"

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail_target

echo.
echo ========================================
echo  Полная переустановка LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo  Бэкап:      %DO_BACKUP%
echo  Skip harden: %SKIP_HARDEN%
echo ========================================
echo.
echo  Этапы:
echo    1/4  uninstall.bat  - удаление + бэкап логов
echo    2/4  install.bat    - установка и перезагрузка
echo    3/4  check.bat      - диагностика
echo    4/4  harden.bat     - закрытие порта 5555
echo.
echo  ВНИМАНИЕ: текущие скрипты, логи и маркеры будут удалены.
if "%DO_BACKUP%"=="1" echo  Предварительно будет сделан бэкап на ПК.
if "%DO_BACKUP%"=="0" echo  Бэкап ОТКЛЮЧЕН - логи будут потеряны.
echo.
if "%ASSUME_YES%"=="1" goto :do_work
set "OK="
set /p OK=Продолжить переустановку? [Y/N]: 
if /I not "%OK%"=="Y" goto :cancelled

:do_work
REM === Удаляем stale-файл адреса от предыдущих запусков ===
if exist "%LASTFILE%" del "%LASTFILE%" >nul 2>&1

echo.
echo ========================================
echo  ЭТАП 1/4: удаление
echo ========================================
if "%DO_BACKUP%"=="1" goto :un_backup
call "%~dp0uninstall.bat" "%DEV%" --reset-adb --yes
set "RC=%ERRORLEVEL%"
goto :un_check
:un_backup
call "%~dp0uninstall.bat" "%DEV%" --reset-adb --yes --backup
set "RC=%ERRORLEVEL%"
:un_check
if not "%RC%"=="0" goto :fail_uninstall
echo.
echo   OK: удаление завершено
echo.
echo Ожидание восстановления ADB 30 секунд...
timeout /t 30 /nobreak >nul

echo.
echo ========================================
echo  ЭТАП 2/4: установка
echo ========================================
call "%~dp0install.bat" "%DEV%"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" goto :fail_install

REM === Читаем актуальный адрес, который сохранил install.bat ===
set "NEW_TARGET="
if not exist "%LASTFILE%" goto :keep_target
for /f "usebackq delims=" %%a in ("%LASTFILE%") do if not defined NEW_TARGET set "NEW_TARGET=%%a"
if not defined NEW_TARGET goto :keep_target
echo.
echo   Адрес после установки: !NEW_TARGET!
set "DEV=!NEW_TARGET!"
set ADB="%ADB_EXE%" -s "!DEV!"
goto :stage3
:keep_target
echo.
echo   Новый адрес не сохранён, используем исходный: !DEV!

:stage3
echo.
echo ========================================
echo  ЭТАП 3/4: диагностика
echo ========================================
call "%~dp0check.bat" "!DEV!"
echo.
echo   Диагностика завершена. Смотрите предупреждения выше.
echo.

if "%SKIP_HARDEN%"=="1" goto :skip_harden
echo ========================================
echo  ЭТАП 4/4: завершение обслуживания
echo ========================================
echo.
echo  harden.bat закроет классический порт 5555 и снимет
echo  временные флаги обслуживания.
echo  Wireless Debugging НЕ затрагивается.
echo.
if "%ASSUME_YES%"=="1" goto :do_harden
set "HK="
set /p HK=Закрыть порт 5555 сейчас? [Y/N]: 
if /I not "%HK%"=="Y" goto :skip_harden

:do_harden
echo.
if "%ASSUME_YES%"=="1" goto :harden_force
call "%~dp0harden.bat" "!DEV!"
goto :harden_done
:harden_force
call "%~dp0harden.bat" "!DEV!" --force
:harden_done
echo.
echo ========================================
echo  ПЕРЕУСТАНОВКА ЗАВЕРШЕНА
echo ========================================
echo.
echo  Устройство: !DEV!
echo  Порт 5555 закрыт, сторож и watchdog активны.
echo.
echo  Для нового сеанса обслуживания:
echo    enable_network_adb.bat usb
echo.
if "%DO_BACKUP%"=="1" echo  Бэкап прежних логов: uninstall_backup\
echo.
pause
exit /b 0

:skip_harden
echo.
echo ========================================
echo  ПЕРЕУСТАНОВКА ЗАВЕРШЕНА БЕЗ HARDEN
echo ========================================
echo.
echo  Устройство: !DEV!
echo  Порт 5555 остаётся ОТКРЫТЫМ.
echo.
echo  Он закроется автоматически при следующей перезагрузке
echo  либо вручную:
echo    harden.bat !DEV!
echo.
if "%DO_BACKUP%"=="1" echo  Бэкап прежних логов: uninstall_backup\
echo.
pause
exit /b 0

REM ================= ПОДПРОГРАММЫ =================

:parse_arg
set "A=%~1"
if /I "%A%"=="--skip-harden" set "SKIP_HARDEN=1"
if /I "%A%"=="--skip-harden" goto :eof
if /I "%A%"=="--yes" set "ASSUME_YES=1"
if /I "%A%"=="--yes" goto :eof
if /I "%A%"=="--no-backup" set "DO_BACKUP=0"
if /I "%A%"=="--no-backup" goto :eof
set "TARGET=%A%"
goto :eof

REM ================= ВЫХОДЫ =================

:cancelled
echo.
echo Отменено пользователем. Ничего не изменено.
echo.
pause
exit /b 0
:fail_target
echo ОШИБКА: не удалось выбрать устройство.
pause
exit /b 1
:fail_uninstall
echo.
echo ОШИБКА: uninstall.bat завершился с кодом %RC%.
echo Переустановка прервана, установка НЕ выполнялась.
echo.
echo Проверьте устройство: check.bat %DEV%
pause
exit /b 1
:fail_install
echo.
echo ОШИБКА: install.bat завершился с кодом %RC%.
echo Старые скрипты удалены, новые могли не установиться.
echo.
echo Проверьте состояние: check.bat %DEV%
echo При необходимости повторите: install.bat %DEV%
echo.
pause
exit /b 1