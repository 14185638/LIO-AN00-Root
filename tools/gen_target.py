#!/usr/bin/env python3
"""
gen_target.py — 从内核符号表生成 target.h 的符号偏移。

用途：给尚未适配的华为机型（或换固件后）重新生成 `*_OFF` 宏。
输入任意一份「地址 类型 符号名」的符号表（`/proc/kallsyms` 原文或 `nm -n` 输出），
输出按模板 patch 好的 target.h。

符号地址怎么来（三选一）：
  1. 已 root 的同版本设备：  adb shell su -c 'cat /proc/kallsyms' > kallsyms.txt
  2. 固件里的 kernel Image： vmlinux-to-elf kernel.img vmlinux.elf
                             && nm -n vmlinux.elf > kallsyms.txt
  3. 厂商发布的开源 vmlinux： nm -n vmlinux > kallsyms.txt

用法：
  python3 tools/gen_target.py \\
      --symbols kallsyms.txt \\
      --template lion-port/src/targets/LIO-AN00/target.h \\
      --out lion-port/src/targets/LIO-XXX/target.h \\
      --label lio_xxx_kirin990_v5.10-43 \\
      --fingerprint "VENDOR/LIO-XXX/HWLIO:12/.../104.2.0.136C00:user/release-keys"

校验：
  - 会打印 _text 与每个符号的偏移；
  - 若传入 --image（raw arm64 Image），会额外校验 ashmem_fops 表里的
    .ioctl/.open/.read 等槽位确实等于对应 `*.cfi_jt` 符号；
  - 与真机 trace 的交叉验证用 tools/trace_probe.py。
"""

import argparse
import os
import re
import struct
import sys

# 宏名 -> (符号名, 额外偏移, 说明)
SYMBOLS = [
    ("ASHMEM_MISC_OFF", "ashmem_misc", 0x0, "struct miscdevice"),
    ("ASHMEM_MISC_FOPS_OFF", "ashmem_misc", 0x10, "&ashmem_misc.fops"),
    ("ASHMEM_FOPS_OFF", "ashmem_fops", 0x0, "&ashmem_fops"),
    ("ASHMEM_IOCTL_OFF", "ashmem_ioctl", 0x0, "ashmem_ioctl"),
    ("ASHMEM_COMPAT_IOCTL_OFF", "compat_ashmem_ioctl", 0x0, ""),
    ("ASHMEM_MMAP_OFF", "ashmem_mmap", 0x0, ""),
    ("ASHMEM_OPEN_OFF", "ashmem_open", 0x0, ""),
    ("ASHMEM_RELEASE_OFF", "ashmem_release", 0x0, ""),
    ("ASHMEM_SHOW_FDINFO_OFF", "ashmem_show_fdinfo", 0x0, ""),
    ("CONFIGFS_READ_ITER_OFF", "configfs_read_file", 0x0, ""),
    ("CONFIGFS_BIN_WRITE_ITER_OFF", "configfs_write_bin_file", 0x0, ""),
    ("COPY_SPLICE_READ_OFF", "generic_file_splice_read", 0x0, ""),
    ("NOOP_LLSEEK_OFF", "noop_llseek", 0x0, ""),
    ("INIT_TASK_OFF", "init_task", 0x0, ""),
    ("ROOT_TASK_GROUP_OFF", "root_task_group", 0x0, ""),
    ("INIT_CRED_OFF", "init_cred", 0x0, ""),
    ("MEMSTART_ADDR_OFF", "memstart_addr", 0x0, ""),
    ("MEM_SECTION_OFF", "mem_section", 0x0, ""),
    ("MAX_PFN_OFF", "max_pfn", 0x0, ""),
    ("MEMBLOCK_OFF", "memblock", 0x0, ""),
    ("SECURITY_HOOK_HEADS_OFF", "security_hook_heads", 0x0, ""),
    ("TASK_STRUCT_CACHEP_OFF", "task_struct_cachep", 0x0, ""),
    ("CRED_JAR_SYM_OFF", "cred_jar", 0x0, ""),
    ("MM_CACHEP_OFF", "mm_cachep", 0x0, ""),
    ("SLAB_CACHES_OFF", "slab_caches", 0x0, ""),
    ("CORE_PATTERN_OFF", "core_pattern", 0x0, ""),
    ("RUNQUEUES_OFF", "runqueues", 0x0, ""),
    ("PER_CPU_OFFSET_OFF", "__per_cpu_offset", 0x0, ""),
    ("SELINUX_STATE_OFF", "selinux_state", 0x0, ""),
    ("SELINUX_ENFORCING_OFF", "selinux_state", 0x0, ""),
    ("SELINUX_AVC_OFF", "selinux_avc", 0x0, ""),
    ("AUDIT_INITIALIZED_OFF", "audit_initialized", 0x0, ""),
    ("AUDIT_ENABLED_OFF", "audit_enabled", 0x0, ""),
    ("KMALLOC_CACHES_OFF", "kmalloc_caches", 0x0, ""),
    ("ANON_PIPE_BUF_OPS_OFF", "anon_pipe_buf_ops", 0x0, ""),
    ("CPU_POSSIBLE_MASK_OFF", "__cpu_possible_mask", 0x0, ""),
    ("PANIC_ON_WARN_OFF", "panic_on_warn", 0x0, ""),
    ("DATA_DUMP_LO", "_sdata", 0x0, ""),
    ("DATA_DUMP_HI", "__bss_stop", 0x0, ""),
    ("SLIDE_NFULNL_LOGGER_OFF", "nfulnl_logger", 0x0, ""),
    ("SLIDE_LOGGERS_0_1_OFF", "loggers", 0x0, "&loggers[0][0]"),
    ("SLIDE_RANDOM_BOOT_ID_DATA_OFF", "sysctl_bootid", 0x0, "boot_id data"),
    ("SLIDE_SYSCTL_BOOTID_OFF", "random_table", 4 * 0x40, "random_table[4]"),
    # CFI 跳转桩：kCFI 要求填 canonical .cfi_jt，不是函数体
    ("ASHMEM_IOCTL_JT_OFF", "ashmem_ioctl.cfi_jt", 0x0, ""),
    ("ASHMEM_COMPAT_IOCTL_JT_OFF", "compat_ashmem_ioctl.cfi_jt", 0x0, ""),
    ("ASHMEM_MMAP_JT_OFF", "ashmem_mmap.cfi_jt", 0x0, ""),
    ("ASHMEM_OPEN_JT_OFF", "ashmem_open.cfi_jt", 0x0, ""),
    ("ASHMEM_RELEASE_JT_OFF", "ashmem_release.cfi_jt", 0x0, ""),
    ("ASHMEM_SHOW_FDINFO_JT_OFF", "ashmem_show_fdinfo.cfi_jt", 0x0, ""),
    ("ASHMEM_LLSEEK_JT_OFF", "ashmem_llseek.cfi_jt", 0x0, ""),
    ("CONFIGFS_READ_FILE_JT_OFF", "configfs_read_file.cfi_jt", 0x0, ""),
    ("CONFIGFS_WRITE_BIN_FILE_JT_OFF", "configfs_write_bin_file.cfi_jt", 0x0, ""),
    ("NOOP_LLSEEK_JT_OFF", "noop_llseek.cfi_jt", 0x0, ""),
]

# ashmem_fops 槽位 -> 应等于哪个 JT 宏（可选用 --image 校验）
FOPS_CHECK = [
    (0x08, "ASHMEM_LLSEEK_JT_OFF"),
    (0x50, "ASHMEM_IOCTL_JT_OFF"),
    (0x58, "ASHMEM_COMPAT_IOCTL_JT_OFF"),
    (0x60, "ASHMEM_MMAP_JT_OFF"),
    (0x70, "ASHMEM_OPEN_JT_OFF"),
    (0x80, "ASHMEM_RELEASE_JT_OFF"),
    (0xE0, "ASHMEM_SHOW_FDINFO_JT_OFF"),
]


def load_symbols(path):
    syms = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.split()
            if len(parts) < 3:
                continue
            try:
                addr = int(parts[0], 16)
            except ValueError:
                continue
            syms[parts[2]] = addr
    return syms


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--symbols", required=True, help="nm -n 输出或 /proc/kallsyms")
    ap.add_argument("--template", required=True, help="被 patch 的 target.h 模板")
    ap.add_argument("--out", required=True, help="输出 target.h")
    ap.add_argument("--text-base", default="0xffffffc010000000",
                    help="_text 的链接地址（默认 KIMAGE_TEXT_BASE）")
    ap.add_argument("--label", help="BUILD_VARIANT_LABEL")
    ap.add_argument("--fingerprint", help="BUILD_FINGERPRINT")
    ap.add_argument("--image", help="（可选）raw arm64 Image，用于 CFI 槽位交叉校验")
    args = ap.parse_args()

    base = int(args.text_base, 0)
    syms = load_symbols(args.symbols)
    if "_text" in syms:
        base = syms["_text"]
    print(f"[*] 符号表 {len(syms)} 项, _text = {base:#018x}")

    vals = {}
    missing = []
    for macro, sym, adj, note in SYMBOLS:
        addr = syms.get(sym)
        if addr is None:
            missing.append(f"{macro} <- {sym}")
            continue
        vals[macro] = addr - base + adj
    if missing:
        print("[!] 缺失符号（这些宏不会被改写）：")
        for m in missing:
            print("   ", m)

    # 可选：用镜像里的真实 ashmem_fops 表校验 JT 偏移
    if args.image:
        img = open(args.image, "rb").read()
        fops = syms.get("ashmem_fops")
        if fops:
            ok = bad = 0
            for slot, macro in FOPS_CHECK:
                off = fops - base + slot
                val = struct.unpack_from("<Q", img, off)[0]
                want = base + vals[macro]
                if val == want:
                    ok += 1
                else:
                    bad += 1
                    print(f"[!] fops+{slot:#04x}: 镜像 {val:#x} != {macro} {want:#x}")
            print(f"[*] ashmem_fops 表交叉校验: {ok} 通过 / {bad} 失败")
            if bad:
                print("[!] 有槽位不匹配 —— 符号表可能不是这份镜像的")

    txt = open(args.template, encoding="utf-8").read()
    if args.label:
        txt = re.sub(r'^#define BUILD_VARIANT_LABEL\s+".*"',
                     f'#define BUILD_VARIANT_LABEL "{args.label}"', txt, flags=re.M)
    if args.fingerprint:
        txt = re.sub(r'"(?:[A-Za-z0-9_.-]+/){1,}[^"]*:user/[^"]*"',
                     f'"{args.fingerprint}"', txt, count=1)

    patched = 0
    for macro, val in vals.items():
        pat = re.compile(r"^(#define\s+" + macro + r")\s+0x[0-9a-fA-F]+(ULL)?", re.M)
        txt, n = pat.subn(r"\g<1> 0x%016xULL" % val, txt, count=1)
        patched += n
        if n == 0:
            print(f"[!] 模板里没有 {macro}")
    print(f"[*] 已改写 {patched}/{len(vals)} 个宏")

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    open(args.out, "w", encoding="utf-8").write(txt)
    print(f"[+] 写出 {args.out}")
    print("\n下一步：用 tools/trace_probe.py validate 与真机 trace 交叉验证，"
          "并逐项核对结构体偏移（task_struct/cred/rt_mutex_waiter/configfs_buffer）。")
    return 0 if not missing else 1


if __name__ == "__main__":
    sys.exit(main())
