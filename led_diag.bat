@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title LED Diagnostics

set "SELF=%~dp0"
set "GREPF=%TEMP%\led_grep.txt"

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

set "OUTDIR=%~2"
if not defined OUTDIR set "OUTDIR=diag_%RANDOM%"

cls
echo.
echo !CC!+--------------------------------------------------+!C0!
echo !CC!!CB!^|              LED DIAGNOSTICS                     ^|!C0!
echo !CC!+--------------------------------------------------+!C0!
echo   Устройство: !CY!!DEV!!C0!
echo   Папка:      !CY!!OUTDIR!!C0!
echo.
echo !DIM!Собираю полный снимок системы...!C0!
call "%SELF%full_logs\full_logger.bat" "!OUTDIR!" "!DEV!" --snapshot
if not exist "!OUTDIR!\" goto :no_data
if "!NI!"=="1" goto :all

:menu
if "!NI!"=="1" goto :end
cls
echo.
echo !CC!+--------------------------------------------------+!C0!
echo !CC!!CB!^|           АНАЛИЗ ПО СЦЕНАРИЯМ                    ^|!C0!
echo !CC!+--------------------------------------------------+!C0!
echo !DIM!  Данные: !OUTDIR!!C0!
echo !CC!+--------------------------------------------------+!C0!
echo !CG!   1!C0!  Потеря сети / Wi-Fi
echo !CG!   2!C0!  Зависание приложения / ANR / краши
echo !CG!   3!C0!  Самопроизвольные перезагрузки
echo !CG!   4!C0!  Нехватка памяти и места
echo !CG!   5!C0!  Перегрев и питание
echo !CG!   6!C0!  Проблемы с видео
echo !CY!   A!C0!  Все сценарии подряд
echo !CC!+--------------------------------------------------+!C0!
echo !DIM!   R  Пересобрать логи    Q  Выход!C0!
echo.
choice /c 123456ARQ /n /m "  Сценарий: "
set "K=!ERRORLEVEL!"
if "!K!"=="9" goto :end
if "!K!"=="8" goto :recollect
if "!K!"=="7" goto :all
if "!K!"=="6" goto :s6
if "!K!"=="5" goto :s5
if "!K!"=="4" goto :s4
if "!K!"=="3" goto :s3
if "!K!"=="2" goto :s2
if "!K!"=="1" goto :s1
goto :menu

:all
call :s1_body
call :s2_body
call :s3_body
call :s4_body
call :s5_body
call :s6_body
pause
if "!NI!"=="1" goto :end
goto :menu

:s1
call :s1_body
pause
goto :menu
:s2
call :s2_body
pause
goto :menu
:s3
call :s3_body
pause
goto :menu
:s4
call :s4_body
pause
goto :menu
:s5
call :s5_body
pause
goto :menu
:s6
call :s6_body
pause
goto :menu

REM ================= СЦЕНАРИИ =================

:s1_body
call :hdr "1. ПОТЕРЯ СЕТИ / WI-FI"
call :grep_show "!OUTDIR!\device_ring\ring_kernel.log" "cmd queue crashed" "Зависание Wi-Fi чипа"
call :grep_show "!OUTDIR!\device_ring\ring_kernel.log" "NL80211_CMD_TRIGGER_SCAN failed" "Драйвер не отвечает"
call :grep_show "!OUTDIR!\device_ring\ring_kernel.log" "meson-gx-mmc" "Ошибки eMMC на шине"
call :grep_show "!OUTDIR!\wifi_dumpsys.txt" "RSSI:" "Уровень сигнала [-85 и хуже = плохо]"
call :grep_show "!OUTDIR!\ip_stats.txt" "inet " "IP на wlan0 [нет строки = нет IP]"
call :grep_show "!OUTDIR!\dhcp.txt" "DHCPDISCOVER" "Повторы = DHCP не отвечает"
call :file_show "!OUTDIR!\iw_link.txt" "Текущий линк"
goto :eof

:s2_body
call :hdr "2. ЗАВИСАНИЕ ПРИЛОЖЕНИЯ / ANR"
call :grep_show "!OUTDIR!\log.txt" "ANR in" "ANR - главный поток заблокирован"
call :grep_show "!OUTDIR!\log.txt" "FATAL EXCEPTION" "Вылет Java-кода"
call :grep_show "!OUTDIR!\log.txt" "OutOfMemoryError" "Нехватка памяти в приложении"
call :grep_show "!OUTDIR!\log.txt" "lowmemorykiller" "Система убила процесс"
call :grep_show "!OUTDIR!\dropbox.txt" "system_server_watchdog" "Завис системный сервис"
call :file_show "!OUTDIR!\crash_list.txt" "Tombstones и ANR-трассы"
if exist "!OUTDIR!\incidents\" call :dir_show "!OUTDIR!\incidents" "Файлы инцидентов"
goto :eof

:s3_body
call :hdr "3. САМОПРОИЗВОЛЬНЫЕ ПЕРЕЗАГРУЗКИ"
call :file_show "!OUTDIR!\boot_reason.txt" "Причина загрузки [watchdog/kernel_panic/power_loss]"
call :grep_show "!OUTDIR!\dmesg.txt" "Kernel panic" "Паника ядра"
call :grep_show "!OUTDIR!\dmesg.txt" "Call trace" "Трассировка сбоя ядра"
call :grep_show "!OUTDIR!\dropbox.txt" "last_kmsg" "Последние сообщения перед крашем"
if exist "!OUTDIR!\pstore\" call :dir_show "!OUTDIR!\pstore" "pstore - консоль после краша"
goto :eof

:s4_body
call :hdr "4. НЕХВАТКА ПАМЯТИ И МЕСТА"
call :grep_show "!OUTDIR!\df.txt" "/data" "Заполненность [90%%%%+ = критично]"
call :grep_show "!OUTDIR!\memory.txt" "MemAvailable" "Доступно RAM [близко к 0 = плохо]"
call :file_show "!OUTDIR!\emmc_health.txt" "Износ eMMC [0x0A+ = износ]"
call :file_show "!OUTDIR!\ufs_health.txt" "Износ UFS"
call :grep_show "!OUTDIR!\top.txt" "%%%%wa" "I/O wait [10-20%%%%+ = диск не тянет]"
goto :eof

:s5_body
call :hdr "5. ПЕРЕГРЕВ И ПИТАНИЕ"
call :file_show "!OUTDIR!\thermal_snapshot.txt" "Температура [65000 = 65C, 85000+ = троттлинг]"
call :file_show "!OUTDIR!\power_ac.txt" "Питание"
call :grep_show "!OUTDIR!\dmesg.txt" "thermal" "События терморегуляции"
goto :eof

:s6_body
call :hdr "6. ПРОБЛЕМЫ С ВИДЕО"
call :grep_show "!OUTDIR!\log.txt" "MediaCodec" "Ошибки декодера"
call :grep_show "!OUTDIR!\log.txt" "OMX" "Ошибки OMX-компонентов"
call :grep_show "!OUTDIR!\dmesg.txt" "I/O error" "Ошибки чтения накопителя"
call :grep_show "!OUTDIR!\dmesg.txt" "mmc0" "Таймауты eMMC"
call :grep_show "!OUTDIR!\log.txt" "underrun" "Аудио-рассинхрон"
goto :eof

REM ================= ХЕЛПЕРЫ =================

:hdr
echo.
echo !CC!==================================================!C0!
echo !CB! %~1!C0!
echo !CC!==================================================!C0!
goto :eof

:grep_show
set "GF=%~1"
set "GP=%~2"
set "GL=%~3"
if not exist "!GF!" goto :gs_skip
findstr /I /C:"!GP!" "!GF!" > "%GREPF%" 2>nul
for %%F in ("%GREPF%") do if %%~zF EQU 0 goto :gs_none
echo.
echo !CY![^^!] !GL!!C0!
setlocal disabledelayedexpansion
for /f "tokens=1,* delims=:" %%a in ('findstr /n "^" "%GREPF%"') do if %%a LEQ 8 echo     %%b
endlocal
goto :eof
:gs_none
echo !CG![ok] !GL! - не найдено!C0!
goto :eof
:gs_skip
echo !DIM![--] !GL! - файл отсутствует!C0!
goto :eof

:file_show
if not exist "%~1" goto :fs_skip
echo.
echo !CY![i] %~2!C0!
setlocal disabledelayedexpansion
for /f "tokens=1,* delims=:" %%a in ('findstr /n "^" "%~1"') do if %%a LEQ 12 echo     %%b
endlocal
goto :eof
:fs_skip
echo !DIM![--] %~2 - файл отсутствует!C0!
goto :eof

:dir_show
echo.
echo !CY![i] %~2!C0!
dir /b "%~1" 2>nul
goto :eof

:recollect
echo.
echo !DIM!Пересбор логов...!C0!
call "%SELF%full_logs\full_logger.bat" "!OUTDIR!" "!DEV!" --snapshot
goto :menu

:no_data
echo !CR!Не удалось собрать данные.!C0!
pause
exit /b 1
:fail
pause
exit /b 1
:end
del "%GREPF%" >nul 2>&1
cls
exit /b 0