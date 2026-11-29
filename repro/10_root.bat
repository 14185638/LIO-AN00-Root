@echo off
chcp 65001 >nul 2>&1
title root 命令 - LIO-AL00
cd /d "%~dp0"
set "ADB=C:\Users\Administrator\adb\adb.exe"
if not exist "%ADB%" set "ADB=adb"

if "%~1"=="" goto USAGE

rem 把参数拼成一条命令
set "CMD=%*"

rem 先确认有 root
%ADB% shell su -c id <nul > "%TEMP%\r10_id.txt" 2>nul
findstr /c:"uid=0" "%TEMP%\r10_id.txt" >nul 2>&1
if errorlevel 1 goto NO_ROOT

rem 含特殊字符（; | > ^& 等）时走脚本文件，否则直接执行
echo %CMD% | findstr /r /c:"[;|^&<>$`]" >nul 2>&1
if not errorlevel 1 goto VIP

%ADB% shell su -c %CMD% <nul 2>&1
goto END

:VIP
echo   [i] 命令含特殊字符，改用脚本文件执行
> "%TEMP%\r10.sh" echo #!/system/bin/sh
>> "%TEMP%\r10.sh" echo %CMD%
%ADB% push "%TEMP%\r10.sh" /data/local/tmp/r10.sh <nul >nul 2>&1
%ADB% shell su -c sh /data/local/tmp/r10.sh <nul 2>&1
goto END

:NO_ROOT
echo   [X] 没有 root，先跑 01_exploit.bat
goto END

:USAGE
echo 用法: 10_root.bat ^<命令...^>
echo   例: 10_root.bat id
echo       10_root.bat ls -la /data/adb
echo.
echo 提示: 含 ; ^| ^> 等特殊字符的多条命令，用 模块加载器.bat 或直接把脚本 push 上去跑

:END
echo.
pause
exit /b 0
