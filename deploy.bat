@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Deploy - развёртывание экрана

set "SKIP_HARDEN=0"
set "ASSUME_YES=0"
set "TARGET="
set "LASTFILE=%TEMP%\led_setup_last_target.txt"
set "RC=0"

for %%A in (%*) do call :parse_arg "%%~A"

call "%~dp0_adb_target.bat" "%TARGET%"
if errorlevel 1 goto :fail_target

echo.
echo ========================================
echo  Развёртывание LED-экрана
echo ========================================
echo  Устройство: %DEV%
echo  Режим:      %MODE%
echo  Skip harden: %SKIP_HARDEN%
echo ========================================
echo.
echo  Этапы:
echo    1/3  install.bat  - установка скриптов и перезагрузка
echo    2/3  check.bat    - диагностика
echo    3/3  harden.bat   - закрытие порта 5555
echo.
echo  Старые файлы НЕ удаляются.
echo  Если нужна чистая переустановка - используйте reinstall.bat
echo.
if "%ASSUME_YES%"=="1" goto :do_work
set "OK="
set /p OK=Начать развёртывание? [Y/N]: 
if /I not "%OK%"=="Y" goto :cancelled

:do_work
REM === Удаляем stale-файл адреса от предыдущих запусков ===
if exist "%LASTFILE%" del "%LASTFILE%" >nul 2>&1

echo.
echo ========================================
echo  ЭТАП 1/3: установка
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
goto :stage2
:keep_target
echo.
echo   Новый адрес не сохранён, используем исходный: !DEV!

:stage2
echo.
echo ========================================
echo  ЭТАП 2/3: диагностика
echo ========================================
call "%~dp0check.bat" "!DEV!"
echo.
echo   Диагностика завершена. Смотрите предупреждения выше.
echo   Если есть пометки [!!] - сначала устраните их,
echo   закрывать доступ к нерабочему устройству не стоит.
echo.

if "%SKIP_HARDEN%"=="1" goto :skip_harden
echo ========================================
echo  ЭТАП 3/3: завершение обслуживания
echo ========================================
echo.
echo  harden.bat закроет классический порт 5555 и снимет
echo  временные флаги обслуживания.
echo  Wireless Debugging НЕ затрагивается.
echo.
if "%MODE%"=="wifi" echo  ВНИМАНИЕ: сетевая сессия будет разорвана.
echo.
if "%ASSUME_YES%"=="1" goto :do_harden
set "HK="
set /p HK=Закрыть порт 5555 сейчас? [Y/N]: 
if /I not "%HK%"=="Y" goto :skip_harden

:do_harden
echo.
if "%ASSUME_YES%"=="1" goto :harden_force
call "%~dp0harden.bat" "!DEV!"
set "RC=%ERRORLEVEL%"
goto :harden_check
:harden_force
call "%~dp0harden.bat" "!DEV!" --force
set "RC=%ERRORLEVEL%"
:harden_check
if not "%RC%"=="0" goto :harden_warn
echo.
echo ========================================
echo  РАЗВЁРТЫВАНИЕ ЗАВЕРШЕНО
echo ========================================
echo.
echo  Устройство: !DEV!
echo  Порт 5555 закрыт, сторож и watchdog активны.
echo  Wireless Debugging не изменялся.
echo.
echo  Для нового сеанса обслуживания:
echo    enable_network_adb.bat usb
echo.
pause
exit /b 0

:harden_warn
echo.
echo ========================================
echo  РАЗВЁРТЫВАНИЕ ЗАВЕРШЕНО С ЗАМЕЧАНИЕМ
echo ========================================
echo.
echo  Скрипты установлены, но harden.bat вернул код %RC%.
echo  Порт 5555 мог остаться открытым.
echo.
echo  Проверьте: check.bat !DEV!
echo  Закройте вручную: harden.bat !DEV!
echo.
pause
exit /b 0

:skip_harden
echo.
echo ========================================
echo  РАЗВЁРТЫВАНИЕ ЗАВЕРШЕНО БЕЗ HARDEN
echo ========================================
echo.
echo  Устройство: !DEV!
echo  Порт 5555 остаётся ОТКРЫТЫМ.
echo.
echo  Он закроется автоматически при следующей перезагрузке
echo  либо вручную:
echo    harden.bat !DEV!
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
:fail_install
echo.
echo ОШИБКА: install.bat завершился с кодом %RC%.
echo Развёртывание прервано, этапы 2 и 3 НЕ выполнялись.
echo.
echo Проверьте состояние: check.bat %DEV%
echo При необходимости: reinstall.bat %DEV%
echo.
pause
exit /b 1