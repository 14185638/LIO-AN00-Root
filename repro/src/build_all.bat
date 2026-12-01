@echo off
REM lion-port / LIO-AN00 一键构建（错误可检测版）
setlocal
cd /d "%~dp0"
rem 需要 Android NDK（NDK r27+/r29）。可用环境变量 ANDROID_NDK_HOME 指定。
if not defined ANDROID_NDK_HOME set "ANDROID_NDK_HOME=C:\android-ndk"
set "NDK=%ANDROID_NDK_HOME%\toolchains\llvm\prebuilt\windows-x86_64"
set "CLANG=%NDK%\bin\clang.exe"
set "SYSROOT=%NDK%\sysroot"
set "RESDIR=%NDK%\lib\clang\21"
set TGT=aarch64-linux-android35
set OUT=build\LIO-AN00\bin
if not exist %OUT% mkdir %OUT%
if not exist build\embed mkdir build\embed
set COMMON=--target=%TGT% --sysroot=%SYSROOT% -resource-dir %RESDIR% --rtlib=compiler-rt --unwindlib=none -O2 -g0 -Isrc -Isrc/targets/LIO-AN00 -Wno-unused-parameter -Wno-sign-compare -Wno-unused-function -Wformat=2 -Wno-format-nonliteral -Werror=return-type -fuse-ld=lld -Wl,-rpath-link,%SYSROOT%/usr/lib/aarch64-linux-android/35 -L%SYSROOT%/usr/lib/aarch64-linux-android/35 -L%SYSROOT%/usr/lib/aarch64-linux-android

echo [1/3] exp64
%CLANG% %COMMON% -Wall -fno-pie -pthread src/targets/LIO-AN00/exp64/main.c src/targets/LIO-AN00/exp64/stack.c -static -pthread -o build/embed/cve_exp64_arm64 > build\exp64.log 2>&1
if errorlevel 1 ( echo FAILED ^(see build\exp64.log^) & type build\exp64.log & goto :fail )

echo [2/3] hu
%CLANG% %COMMON% -Wall -Wextra -fPIE -pie src/targets/LIO-AN00/hu.c -Wl,-dynamic-linker,/system/bin/linker64 -o build/embed/hu_arm64 > build\hu.log 2>&1
if errorlevel 1 ( echo FAILED ^(see build\hu.log^) & type build\hu.log & goto :fail )

echo [3/3] preload
%CLANG% %COMMON% -Wall -Wextra -fPIC src/targets/LIO-AN00/main.c src/targets/LIO-AN00/util.c src/targets/LIO-AN00/slide.c src/targets/LIO-AN00/fops.c src/targets/LIO-AN00/relay.c src/targets/LIO-AN00/hvc_rw.c src/targets/LIO-AN00/selinux_spoof.c src/vmemmap.c src/targets/LIO-AN00/api.c src/targets/LIO-AN00/exp64_blob.S src/targets/LIO-AN00/hu_blob.S src/targets/LIO-AN00/root.c src/targets/LIO-AN00/preload.c -shared -o %OUT%/cve-2026-43499 -pthread -ldl > build\preload.log 2>&1
if errorlevel 1 ( echo FAILED ^(see build\preload.log^) & type build\preload.log & goto :fail )

copy /Y build\embed\cve_exp64_arm64 %OUT%\cve-exp64 >nul
copy /Y build\embed\hu_arm64 %OUT%\hu >nul
echo.
echo ============ BUILD OK ============
dir %OUT% | findstr /E "cve-2026-43499 cve-exp64 hu"
goto :eof

:fail
echo ============ BUILD FAILED ============
exit /b 1
endlocal
