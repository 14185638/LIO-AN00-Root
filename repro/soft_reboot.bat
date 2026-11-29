@echo off
chcp 65001 >nul 2>&1
title 软重启 - LIO-AL00
cd /d "%~dp0"

set "ADB=C:\Users\Administrator\adb\adb.exe"
if not exist "%ADB%" set "ADB=adb"

echo ============================================================
echo   软重启（只重启框架，Magisk 不会丢）
echo   屏幕会黑一下，大约 20-40 秒
echo ============================================================
echo.

rem 记录内核 uptime（判据：软重启前后不归零）
%ADB% shell cat /proc/uptime <nul > "%TEMP%\repro_up1.txt" 2>nul
set "UP1="
set /p UP1=<"%TEMP%\repro_up1.txt"
echo   重启前内核运行: %UP1%
echo.

if not exist "%~dp0bin\soft-reboot.sh" goto MANUAL
%ADB% push "%~dp0bin\soft-reboot.sh" /data/local/tmp/soft-reboot.sh <nul >nul 2>&1
%ADB% shell chmod 755 /data/local/tmp/soft-reboot.sh <nul >nul 2>&1
%ADB% shell su -c sh /data/local/tmp/soft-reboot.sh <nul
goto CHECK

:MANUAL
echo   [!] 找不到 bin\soft-reboot.sh，使用等价命令
%ADB% shell su -c setprop sys.boot_completed 0 <nul >nul 2>&1
%ADB% shell su -c stop <nul >nul 2>&1
ping -n 2 127.0.0.1 >nul
%ADB% shell su -c magisk --post-fs-data <nul >nul 2>&1
%ADB% shell su -c start <nul >nul 2>&1

:CHECK
echo.
echo ============================================================
echo   检查结果
echo ============================================================
%ADB% shell cat /proc/uptime <nul > "%TEMP%\repro_up2.txt" 2>nul
set "UP2="
set /p UP2=<"%TEMP%\repro_up2.txt"
echo   重启后内核运行: %UP2%
echo   （数值不归零 = 确实是软重启，内核没重启）
echo.
%ADB% shell su -c magisk -v <nul > "%TEMP%\repro_mv.txt" 2>nul
set "MV="
set /p MV=<"%TEMP%\repro_mv.txt"
if "%MV%"=="" (echo   Magisk : 未加载) else (echo   Magisk : %MV%)
%ADB% shell ps -A <nul > "%TEMP%\repro_ps.txt" 2>nul
findstr /c:"magiskd" "%TEMP%\repro_ps.txt" >nul 2>&1
if errorlevel 1 (echo   magiskd: 未运行) else (echo   magiskd: 运行中)
findstr /c:"lspd" "%TEMP%\repro_ps.txt" >nul 2>&1
if errorlevel 1 (echo   lspd   : 未运行) else (echo   lspd   : 运行中)
echo.
%ADB% shell su -c id <nul 2>&1 | findstr /c:"uid=0"
echo.
echo   完成。
pause
exit /b 0
