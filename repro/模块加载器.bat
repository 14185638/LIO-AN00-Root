@echo off
chcp 65001 >nul 2>&1
title Magisk 模块加载器  LIO-AL00
cd /d "%~dp0"

set "ADB=C:\Users\Administrator\adb\adb.exe"
if not exist "%ADB%" set "ADB=adb"
set "RDIR=/data/local/tmp/repro_module_install"
set "TMPF=%TEMP%\repro_mod.txt"

:MAIN
cls
echo ============================================================
echo          Magisk 模块加载器   LIO-AL00 / CVE-2026-43499
echo ============================================================
echo.
echo  检查设备...
%ADB% shell getprop ro.serialno <nul > "%TMPF%" 2>nul
set "SERIAL="
set /p SERIAL=<"%TMPF%"
if "%SERIAL%"=="" goto NODEV
echo    设备   : %SERIAL%

%ADB% shell cat /proc/uptime <nul > "%TMPF%" 2>nul
set "UP="
set /p UP=<"%TMPF%"
echo    内核   : %UP%

%ADB% shell su -c id <nul > "%TMPF%" 2>nul
findstr /c:"uid=0" "%TMPF%" >nul 2>&1
if errorlevel 1 goto ROOT_HU
echo    root   : OK (su)
goto AFTER_ROOT
:ROOT_HU
%ADB% shell /data/local/tmp/hu -c id <nul > "%TMPF%" 2>nul
findstr /c:"uid=0" "%TMPF%" >nul 2>&1
if errorlevel 1 (echo    root   : 无 - 先跑 01_exploit.ps1) else (echo    root   : OK (hu))
:AFTER_ROOT

%ADB% shell su -c magisk -v <nul > "%TMPF%" 2>nul
set "MGV="
set /p MGV=<"%TMPF%"
if "%MGV%"=="" (echo    Magisk : 未加载 - 先跑 14_magisk.ps1) else (echo    Magisk : %MGV%)

%ADB% shell su -c ls /data/adb/modules <nul > "%TMPF%" 2>nul
set "MODS="
set /p MODS=<"%TMPF%"
if "%MODS%"=="" (echo    模块   : 无) else (echo    模块   : %MODS%)
echo ============================================================
echo.
echo   输入 1 进入模块加载模式，其他键退出
set "GO="
set /p "GO=请选择: "
if not "%GO%"=="1" goto END

rem ================== 模块加载模式 ==================
:LOAD
cls
echo ============================================================
echo                      模块加载模式
echo ============================================================
echo.
echo   把模块 zip 拖到这个窗口里，然后回车开始加载
echo   输入 0 = 退出加载并软重启（让模块生效）
echo.
set "ZIP="
set /p "ZIP=模块 zip: "
if "%ZIP%"=="" goto LOAD
if "%ZIP%"=="0" goto SOFTREBOOT

rem 拖拽带空格的路径会自动加引号：两种形态都试一下
if exist "%ZIP%" goto HAVEZIP
if exist %ZIP% goto HAVEZIP
echo.
echo   [X] 文件不存在: %ZIP%
echo.
pause
goto LOAD

:HAVEZIP
echo.
echo   推送中...
%ADB% shell mkdir -p %RDIR% <nul >nul 2>&1
%ADB% push "%ZIP%" %RDIR%/module.zip
if errorlevel 1 goto PUSHFAIL

echo.
echo   安装中...
echo.
%ADB% shell su -c magisk --install-module %RDIR%/module.zip <nul
echo.

%ADB% shell su -c ls /data/adb/modules <nul > "%TMPF%" 2>nul
set "MODS="
set /p MODS=<"%TMPF%"
echo   已装模块: %MODS%
%ADB% shell su -c ls /data/adb/modules_update <nul > "%TMPF%" 2>nul
set "UPD="
set /p UPD=<"%TMPF%"
if not "%UPD%"=="" echo   待生效  : %UPD%  （软重启后生效）

echo.
echo   --------------------------------------------
echo    [1] 继续加载模块
echo    [0] 退出加载并软重启（让模块生效）
echo   --------------------------------------------
set "AGAIN="
set /p "AGAIN=请选择: "
if "%AGAIN%"=="0" goto SOFTREBOOT
goto LOAD

:PUSHFAIL
echo   [X] 推送失败
pause
goto LOAD

rem ================== 软重启 ==================
:SOFTREBOOT
cls
echo ============================================================
echo   软重启中（只重启框架，Magisk 不会丢）
echo   屏幕会黑一下，大约 20-40 秒
echo ============================================================
echo.
if not exist "%~dp0soft_reboot.ps1" goto SR_MANUAL
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0soft_reboot.ps1"
goto SR_DONE
:SR_MANUAL
%ADB% shell su -c setprop sys.boot_completed 0 <nul >nul 2>&1
%ADB% shell su -c stop <nul >nul 2>&1
ping -n 2 127.0.0.1 >nul
%ADB% shell su -c magisk --post-fs-data <nul >nul 2>&1
%ADB% shell su -c start <nul >nul 2>&1
:SR_DONE
echo.
echo   软重启完成，进桌面后模块即可用。
goto END

:NODEV
echo    设备   : 未连接
echo.
echo  检查数据线 / 执行 adb devices 确认
goto END

:END
echo.
pause
exit /b 0
