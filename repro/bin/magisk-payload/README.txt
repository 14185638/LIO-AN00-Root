Magisk live-install payload (Magisk v31.1, arm64-v8a only).

来源: C:\Users\Administrator\Desktop\xinran  (Magisk 官方 avd_setup.sh 的 43499 移植版)
上游: https://github.com/topjohnwu/Magisk/blob/v31.1/scripts/avd_setup.sh

arm64-v8a/ = magisk, magisk32, magiskboot, magiskinit, magiskpolicy, busybox
assets/    = boot_patch/util_functions/app_functions 等脚本(供模块安装用)

安装由 ../magisk-43499-device.sh up 完成(设备端执行，需要 root+permissive)。
管理器 APK 在 ../Magisk-31.1.apk。
