#!/system/bin/sh
#####################################################################
# soft-reboot.sh —— 只重启 Android 框架，不重启内核
#
# 用途：Magisk 装完模块后需要「重启」才生效，但硬重启会丢掉 Magisk 的
#       live 安装（/debug_ramdisk 上的 tmpfs + magiskd 全没了）。
#       软重启只停/起 zygote + system_server，内核不动 => tmpfs 还在
#       => Magisk 保留，模块通过 --post-fs-data 重新挂载生效。
#
# 判据：执行前后 `cat /proc/uptime` 的第一列（内核运行秒数）必须持续增长；
#       若归零说明设备真重启了，那就是没走软重启。
#####################################################################

MAGISK=/debug_ramdisk/magisk

ui()   { echo "$*"; }
warn() { echo "!  $*" >&2; }

ui "== soft reboot (framework only) =="
_up0=$(cut -d" " -f1 /proc/uptime | cut -d. -f1)
ui "kernel uptime before: ${_up0}s"

# 1) 标记「正在启动」，避免各服务以为已就绪
setprop sys.boot_completed 0 2>/dev/null
setprop dev.bootcomplete 0 2>/dev/null

# 2) 停框架（zygote + system_server 及所有 app 进程）
ui "stopping zygote/framework..."
stop
sleep 2

# 3) 重新执行 Magisk 的 post-fs-data 阶段 = 重新挂载所有已装模块
if [ -x "$MAGISK" ]; then
    ui "running magisk --post-fs-data (remount modules)..."
    "$MAGISK" --post-fs-data || warn "post-fs-data 报告错误（模块可能不全）"
else
    warn "未找到 $MAGISK，跳过模块挂载"
fi

# 4) 起框架
ui "starting zygote/framework..."
start

# 5) 等框架真正就绪
_i=0
while [ "$_i" -lt 45 ]; do
    sleep 2
    if [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
        break
    fi
    _i=$((_i + 1))
done

_up1=$(cut -d" " -f1 /proc/uptime | cut -d. -f1)
ui ""
ui "kernel uptime after : ${_up1}s  (增量 $(( _up1 - _up0 ))s，不归零 = 未硬重启)"
if [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
    ui "framework: ready"
else
    warn "framework 仍在启动中，稍等再看 sys.boot_completed"
fi

if [ -x "$MAGISK" ]; then
    ui "magisk: $("$MAGISK" -v 2>/dev/null || echo unknown)"
    _md=$(pidof magiskd 2>/dev/null)
    if [ -n "$_md" ]; then ui "magiskd: running (pid $_md)"; else warn "magiskd 不在运行"; fi
else
    warn "Magisk 未加载（可能本来就没装）"
fi

if pidof system_server >/dev/null 2>&1; then
    ui "system_server: running"
else
    warn "system_server 尚未起来"
fi
ui "== soft reboot done =="
