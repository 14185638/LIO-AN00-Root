#!/usr/bin/env bash
# backup_flash.sh — LIO-AN00（Mate 30 Pro 5G）字库备份：逐分区 dd，userdata 除外
#
# 用法:
#   bash repro/linux/backup_flash.sh [模式] [输出目录]
#
#   all        全部物理分区（默认，约 9.8 GiB，含 super）
#   critical   只备份 IMEI / 基带 / 设备身份 / 安全固件（约 0.5 GiB，1~2 分钟）
#   list       只列清单，不备份
#
# 环境变量:
#   ADB=adb                adb 路径
#   INCLUDE_USERDATA=1     连 userdata 一起备份（默认 0；它有 240+ GB，别手滑）
#   SKIP_BIG=1             跳过 super / preload / version（省 8.2 GiB）
#   VERIFY_ALL=1           所有分区都做设备侧 sha256 校验（默认只校验 <128MiB 的）
#
# 为什么这么分:
#   * 只备份 by-name 里的物理分区；system/vendor/cust/odm/hw_product 是
#     super 里的逻辑分区（dm-*），内容已经在 super.img 里，不重复备份。
#   * 整盘节点 sda/sdb/sdc/sdd 不备份（sdd 是 238 GB 的整块 UFS，含 userdata）。
#   * 顺序：先 IMEI/基带/身份（坏了最麻烦、体积最小），再 boot 链，最后大分区。
#     这样即使中途设备掉线，最要紧的东西已经落盘了。
#
# 恢复（逐分区）:
#   adb push <img> /data/local/tmp/ && adb shell su -c 'dd if=/data/local/tmp/<img> of=<dev> bs=1M'
#   或进 fastboot: fastboot flash <name> <img>
#   注意：modemnvm_* / nvme / oeminfo / secure_storage 写错会丢 IMEI，恢复前先确认镜像与机型一致。
set -u

MODE=${1:-all}
HERE=$(cd "$(dirname "$0")/../.." && pwd)
ADB=${ADB:-adb}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=${2:-$HERE/work/flash_backup/LIO-AN00_$STAMP}

say() { printf '%s\n' "$*"; }
die() { printf '!! %s\n' "$*" >&2; exit 1; }

human() { awk -v b="$1" 'BEGIN{split("B KiB MiB GiB TiB",u," ");i=1;while(b>=1024&&i<5){b/=1024;i++}printf "%.1f %s",b,u[i]}'; }

# IMEI / 基带 / 设备身份 / 安全固件 —— 体积小、最不可再生
CRITICAL="modem_fw modem_driver modem_patch_nv modem_secure \
modemnvm_factory modemnvm_backup modemnvm_img modemnvm_cust modemnvm_update nvme \
oeminfo secure_storage persist certification veritykey vrl vrl_backup frp misc \
bootfail_info rrecord metadata security_dtb trustfirmware teeos hdcp hieps \
hisee_encos hisee_img hisee_fs"

# boot / 恢复 / 校验链
BOOTCHAIN="boot ramdisk dtbo vbmeta vbmeta_system vbmeta_vendor vbmeta_odm \
vbmeta_cust vbmeta_hw_product recovery recovery_ramdisk recovery_vendor \
recovery_vbmeta erecovery erecovery_ramdisk erecovery_vendor erecovery_vbmeta \
eng_system eng_vendor fastboot patch kpatch preas preavs splash2 version bl2 \
fw_lpm3 fw_hifi npu isp_boot isp_firmware sensorhub vector hhee \
batt_tp_para ddr_para lowpower_para reserved1 reserved2 reserved3"

# 大块头（super 里含 system/vendor/product/odm/cust）
BIG="super preload"

# 运行中会被持续写入的分区：读一次要几秒，期间内容就变了，镜像必然是撕裂的。
# 实测 splash2（80 MiB）：设备侧 dd|sha256sum 连读三次一致，但主机侧 dd 每次
# 哈希都不同 —— 说明有个每秒级写入者。这类分区只做尽力快照，跳过哈希校验，
# 并在 manifest 里留空；需要一致镜像请从 recovery / fastboot 备。
VOLATILE="splash2"

list_parts() {
  $ADB shell 'su -c "for p in /dev/block/by-name/*; do n=\${p##*/}; t=\$(readlink -f \$p); s=\$(blockdev --getsize64 \$t 2>/dev/null); [ -n \"\$s\" ] && printf \"%s\t%s\t%s\n\" \$n \$t \$s; done"' 2>/dev/null | tr -d '\r'
}

in_list() { case " $2 " in *" $1 "*) return 0;; esac; return 1; }

say "============================================================"
say "  LIO-AN00 字库备份   模式=$MODE"
say "  输出: $OUT"
say "============================================================"

command -v "$ADB" >/dev/null 2>&1 || die "找不到 adb"
for _w in $(seq 1 20); do
  [ "$($ADB get-state 2>/dev/null | tr -d '\r')" = "device" ] && break
  [ "$_w" = "1" ] && say "[i] 等待 adb..."
  sleep 3
done
MODEL=$($ADB shell getprop ro.product.model 2>/dev/null | tr -d '\r')
[ -n "$MODEL" ] || die "adb 看不到设备"
say "[i] 设备: $MODEL"

RAW=$(list_parts)
[ -n "$RAW" ] || die "拿不到分区表（需要 root：先跑一键 root 脚本）"
$ADB shell 'su -c id' 2>/dev/null | grep -q 'uid=0' || die "su 不可用，需要 root"

# ---- 组装待备份清单（保持优先级顺序） ----
PLAN=""
add() { # name dev size
  local n=$1
  [ -z "$n" ] && return
  if [ -n "${ONLY:-}" ]; then
    in_list "$n" "$ONLY" || return
  fi
  case "$n" in
    sda|sdb|sdc|sdd) return ;;            # 整盘节点，太大会含 userdata
    userdata) [ "${INCLUDE_USERDATA:-0}" = "1" ] || return ;;
    cache) [ "${INCLUDE_CACHE:-0}" = "1" ] || return ;;
  esac
  case "$2" in /dev/block/dm-*) return ;; esac   # 逻辑分区，内容在 super 里
  PLAN="$PLAN$n|$2|$3
"
}

plan_all() {
  local name dev size
  # 1) 关键集（按 CRITICAL 顺序）
  for w in $CRITICAL; do
    while IFS='	' read -r name dev size; do
      [ "$name" = "$w" ] && add "$name" "$dev" "$size"
    done <<EOF
$RAW
EOF
  done
  # 2) boot 链
  for w in $BOOTCHAIN; do
    while IFS='	' read -r name dev size; do
      [ "$name" = "$w" ] && add "$name" "$dev" "$size"
    done <<EOF
$RAW
EOF
  done
  # 3) 其余（跳过已加入的）
  while IFS='	' read -r name dev size; do
    [ -z "$name" ] && continue
    in_list "$name" "$CRITICAL $BOOTCHAIN $BIG" && continue
    add "$name" "$dev" "$size"
  done <<EOF
$RAW
EOF
  # 4) 大块头
  for w in $BIG; do
    [ "${SKIP_BIG:-0}" = "1" ] && continue
    while IFS='	' read -r name dev size; do
      [ "$name" = "$w" ] && add "$name" "$dev" "$size"
    done <<EOF
$RAW
EOF
  done
}

plan_critical() {
  local name dev size
  for w in $CRITICAL; do
    while IFS='	' read -r name dev size; do
      [ "$name" = "$w" ] && add "$name" "$dev" "$size"
    done <<EOF
$RAW
EOF
  done
}

TOTAL=0
if [ "$MODE" = "critical" ]; then
  plan_critical
else
  plan_all
fi

# 去重（同一个 name 理论上只出现一次，保险）
PLAN=$(printf '%s' "$PLAN" | awk -F'|' 'NF>=3 && !seen[$1]++')

say "[i] 待备份分区: $(printf '%s' "$PLAN" | grep -c '|') 个"
say ""
printf '  %-22s %-16s %12s\n' "分区" "块设备" "大小"
while IFS='|' read -r n d s; do
  [ -z "$n" ] && continue
  TOTAL=$((TOTAL + s))
  printf '  %-22s %-16s %12s\n' "$n" "$d" "$(human "$s")"
done <<EOF
$PLAN
EOF
say ""
say "[i] 合计: $(human $TOTAL)"

if [ "$MODE" = "list" ]; then
  say ""
  say "注: system/vendor/cust/odm/hw_product 是 super 内的逻辑分区（dm-*），已在 super.img 里。"
  exit 0
fi

FREE_KB=$(df -Pk "$(dirname "$OUT")" 2>/dev/null | awk 'NR==2{print $4}')
if [ -n "$FREE_KB" ] && [ $((FREE_KB * 1024)) -lt $((TOTAL + 300*1024*1024)) ]; then
  die "目标分区空间不足：需要 $(human $TOTAL)，可用 $(human $((FREE_KB*1024)))"
fi

mkdir -p "$OUT" || die "无法创建 $OUT"
MAN="$OUT/manifest.tsv"
[ -f "$MAN" ] || printf 'name\tdevice\tsize\tsha256\tmd5\tfile\n' > "$MAN"

# 清单写到临时文件、用 fd 3 读：循环体里的 adb 调用会继承 stdin，
# 如果直接 <<EOF 喂循环，adb 会把剩下的清单吃掉（实测只备份 2 个就退出）。
PLANF=$(mktemp) || die "mktemp 失败"
printf '%s\n' "$PLAN" | sed '/^[[:space:]]*$/d' > "$PLANF"
trap 'rm -f "$PLANF"' EXIT

ok=0; bad=0; idx=0; t_start=$SECONDS
while IFS='|' read -r name dev size <&3; do
  [ -z "$name" ] && continue
  idx=$((idx + 1))
  f="$OUT/$(printf '%02d' "$idx")_${name}.img"
  tmp="$f.partial"
  if [ -f "$f" ] && [ "$(stat -c %s "$f" 2>/dev/null)" = "$size" ]; then
    say "[$idx] $name: 已存在且大小正确，跳过"
    ok=$((ok + 1)); continue
  fi
  say "[$idx] $name  ($(human "$size"))  <- $dev"
  t0=$SECONDS
  if ! $ADB exec-out "su -c 'dd if=$dev bs=4M 2>/dev/null'" < /dev/null > "$tmp" 2>/dev/null; then
    say "  [x] dd 失败（adb 断开或设备重启？）"
  fi
  got=$(stat -c %s "$tmp" 2>/dev/null || echo 0)
  if [ "$got" != "$size" ]; then
    say "  [x] 大小不符: 期望 $size，实际 $got —— 丢弃，重跑脚本可续传"
    rm -f "$tmp"; bad=$((bad + 1))
    if ! $ADB get-state < /dev/null >/dev/null 2>&1; then
      say ""
      say "!! adb 已断开，中止。已完成的镜像都保留，重跑本脚本会跳过它们。"
      break
    fi
    continue
  fi
  mv "$tmp" "$f"
  dt=$((SECONDS - t0)); [ "$dt" -le 0 ] && dt=1
  md5=$(md5sum "$f" | awk '{print $1}')
  sha=""
  if in_list "$name" "$VOLATILE"; then
    say "  ! 运行中被持续写入（易变分区），只保存快照、跳过哈希校验"
  elif [ $((size / 1048576)) -lt 128 ] || [ "${VERIFY_ALL:-0}" = "1" ]; then
    dsha=$($ADB shell "su -c 'sha256sum $dev'" < /dev/null 2>/dev/null | tr -d '\r' | awk '{print $1}')
    sha=$(sha256sum "$f" | awk '{print $1}')
    if [ -n "$dsha" ] && [ "$dsha" != "$sha" ]; then
      say "  [!] sha256 不一致（设备 $dsha != 本地 $sha），重读一次…"
      rm -f "$f"
      if ! $ADB exec-out "su -c 'dd if=$dev bs=4M 2>/dev/null'" < /dev/null > "$tmp" 2>/dev/null ||
         [ "$(stat -c %s "$tmp" 2>/dev/null || echo 0)" != "$size" ]; then
        rm -f "$tmp"; say "  [x] 重读失败"; bad=$((bad + 1)); continue
      fi
      mv "$tmp" "$f"
      dsha=$($ADB shell "su -c 'sha256sum $dev'" < /dev/null 2>/dev/null | tr -d '\r' | awk '{print $1}')
      sha=$(sha256sum "$f" | awk '{print $1}')
      if [ -n "$dsha" ] && [ "$dsha" != "$sha" ]; then
        say "  [x] 二次校验仍失败，删除该镜像（分区可能在运行中被写）"
        rm -f "$f"; bad=$((bad + 1)); continue
      fi
      md5=$(md5sum "$f" | awk '{print $1}')
      say "  重读后 sha256 OK"
    fi
    [ -n "$dsha" ] && say "  sha256 OK"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$dev" "$size" "$sha" "$md5" "$(basename "$f")" >> "$MAN"
  say "  OK  $(awk -v b=$size -v s=$dt 'BEGIN{printf "%.1f MiB/s", b/1048576/s}')  md5=${md5:0:12}…"
  ok=$((ok + 1))
done 3< "$PLANF"

cat > "$OUT/README-恢复说明.txt" <<'TXT'
LIO-AN00 字库备份（userdata 除外）
==================================
每个 .img 都是对应分区的原始镜像（dd 直读，未做稀疏/压缩）。
manifest.tsv 记录：分区名、块设备、字节数、sha256（小分区）、md5。

恢复单个分区（手机已 root / 已开 adb）:
  adb push 06_modem_fw.img /data/local/tmp/modem_fw.img
  adb shell su -c 'dd if=/data/local/tmp/modem_fw.img of=/dev/block/by-name/modem_fw bs=1M'
  adb shell su -c 'sync'

或者进 fastboot:
  fastboot flash modem_fw 06_modem_fw.img

注意事项:
  * modemnvm_* / nvme / oeminfo / secure_storage / persist 是 IMEI 与设备身份数据，
    写错或写入别的机型的镜像会直接丢 IMEI/变砖，恢复前务必核对机型与镜像来源。
  * [[部分分区名与 fastboot 分区名一致，但 super/preload 这类大分区建议用 dd。
  * 恢复后建议重启；若开机异常，可用 erecovery/boot 镜像回滚。
TXT

say ""
say "============================================================"
say "  完成: 成功 $ok 个，失败 $bad 个，用时 $((SECONDS - t_start))s"
say "  目录: $OUT"
say "  清单: $MAN"
say "============================================================"
[ "$bad" = "0" ] || exit 1
