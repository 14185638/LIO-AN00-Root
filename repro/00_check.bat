@echo off
chcp 65001 >nul 2>&1
title 环境检查 - LIO-AL00
cd /d "%~dp0"
set "ADB=C:\Users\Administrator\adb\adb.exe"
if not exist "%ADB%" set "ADB=adb"

echo ============================================================
echo        环境检查   LIO-AL00 / CVE-2026-43499
echo ============================================================
echo.
echo   adb: %ADB%

rem payload
echo   --- payload ---
if exist "%~dp0bin\cve-2026-43499" (echo       cve-2026-43499  OK) else (echo       cve-2026-43499  缺失!)
if exist "%~dp0bin\hu" (echo       hu              OK) else (echo       hu              缺失!)
if exist "%~dp0bin\magisk-payload\arm64-v8a\magisk" (echo       magisk payload  OK) else (echo       magisk payload  缺失!)
if exist "%~dp0bin\Magisk-31.1.apk" (echo       Magisk APK      OK) else (echo       Magisk APK      缺失!)
echo.

rem 设备
echo   --- 设备 ---
%ADB% shell getprop ro.serialno <nul > "%TEMP%\r_s.txt" 2>nul
set "SERIAL="
set /p SERIAL=<"%TEMP%\r_s.txt"
if "%SERIAL%"=="" (
  echo       设备: 未连接
  echo.
  echo   检查: 数据线 / adb devices
  pause
  exit /b 1
)
echo       设备: %SERIAL%
%ADB% shell cat /proc/uptime <nul > "%TEMP%\r_u.txt" 2>nul
set "UP="
set /p UP=<"%TEMP%\r_u.txt"
echo       内核: %UP%
%ADB% shell getprop sys.boot_completed <nul > "%TEMP%\r_bc.txt" 2>nul
set "BC="
set /p BC=<"%TEMP%\r_bc.txt"
echo       启动: %BC%

echo.
echo   --- 权限 ---
%ADB% shell su -c id <nul > "%TEMP%\r_id.txt" 2>nul
findstr /c:"uid=0" "%TEMP%\r_id.txt" >nul 2>&1
if not errorlevel 1 (
  echo       root  : OK ^(su^)
  goto CHK_MAGISK
)
%ADB% shell /data/local/tmp/hu -c id <nul > "%TEMP%\r_id.txt" 2>nul
findstr /c:"uid=0" "%TEMP%\r_id.txt" >nul 2>&1
if not errorlevel 1 (echo       root  : OK ^(hu^)) else (echo       root  : 无 -^> 01_exploit.bat)

:CHK_MAGISK
%ADB% shell su -c magisk -v <nul > "%TEMP%\r_mv.txt" 2>nul
set "MV="
set /p MV=<"%TEMP%\r_mv.txt"
if "%MV%"=="" (
  echo       Magisk: 未加载 -^> 14_magisk.bat
) else (
  echo       Magisk: %MV%
  %ADB% shell su -c magisk --sqlite "SELECT * FROM settings" <nul > "%TEMP%\r_st.txt" 2>nul
  findstr /c:"zygisk|value=1" "%TEMP%\r_st.txt" >nul 2>&1
  if errorlevel 1 (echo       Zygisk: 未启用) else (echo       Zygisk: 已启用)
  %ADB% shell su -c ls /data/adb/modules <nul > "%TEMP%\r_mod.txt" 2>nul
  set "MODS="
  set /p MODS=<"%TEMP%\r_mod.txt"
  if "%MODS%"=="" (echo       模块  : 无) else (echo       模块  : %MODS%)
)

echo.
echo   --- 进程 ---
%ADB% shell ps -A <nul > "%TEMP%\r_ps.txt" 2>nul
findstr /c:"magiskd" "%TEMP%\r_ps.txt" >nul 2>&1
if errorlevel 1 (echo       magiskd: 未运行) else (echo       magiskd: 运行中)
findstr /c:"lspd" "%TEMP%\r_ps.txt" >nul 2>&1
if errorlevel 1 (echo       lspd   : 未运行) else (echo       lspd   : 运行中)
echo ============================================================
pause
exit /b 0
