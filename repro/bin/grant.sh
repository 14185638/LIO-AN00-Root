#!/system/bin/sh
# grant.sh -- 给指定 uid 写入 Magisk 的 su 授权（policy=2 表示 Allow）
# 用法: sh grant.sh [uid...]   例: sh grant.sh 2000 10120
M=/debug_ramdisk/magisk

if [ ! -x "$M" ]; then
    echo "[-] $M 不存在"
    exit 1
fi

for u in "$@"; do
    case "$u" in
        ""|*[!0-9]*) continue ;;
    esac
    "$M" --sqlite "INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES($u,2,0,1,1)" >/dev/null 2>&1
    echo "grant uid=$u rc=$?"
done

echo "--- policies ---"
"$M" --sqlite "SELECT uid,policy FROM policies" 2>/dev/null
