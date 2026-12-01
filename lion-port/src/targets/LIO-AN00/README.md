# LIO-AN00 (Mate 30 Pro 5G) target

**状态：偏移已从本机内核镜像推导并交叉验证；已真机跑通（2026-12-02）。**

真机结果：`slide-kaslr-ok` → `redirect live (nprim=3816)` → `hu -c id` = `uid=0(root)`
→ `mount -t tmpfs` MOUNT_OK → Magisk `31.1:MAGISK:R` → `su -c id` = uid=0。

## 偏移来源

```
update_full_base.zip (4.2.0.136, 5.33 GiB)
  └─ UPDATE.APP → BOOT.img (ANDROID!, kernel_addr=0x80000)
       └─ kernel (gzip) → arm64 Image (73,217,300 B, text_offset=0)
            └─ vmlinux-to-elf → 206,417 个符号
```

镜像归属证据（三重）：

1. `uname -v` 串逐字匹配：`Linux 5.10.43 (HarmonyOS@localhost) ... clang 12.0.7
   (7485623, based on r416183b1)`；
2. `worker_thread = 0x1028b0`、`rcu_gp_kthread = 0x1e2940` —— 与真机 3373 条
   `sched_blocked_reason` trace 反解值**完全一致**（`docs/AN00-适配分析.md` §3）；
3. `init_task.comm="swapper"`、`init_task.cred=init_cred`、`init_cred.user_ns=init_user_ns`、
   `ashmem_fops` 表 7 个 CFI 桩与 `*.cfi_jt` 符号逐位相同。

## 与 LIO-AL00 的差异（为什么不能直接用 4G 的 binary）

| 项 | LIO-AL00 | **LIO-AN00** |
|---|---|---|
| `ashmem_misc.fops` | 0x3b02ac8 | **0x3b03108** (+0x640) |
| `ashmem_fops` | 0x2ed1e10 | **0x2ed2bd0** |
| `selinux_state` | 0x3e13ac8 | **0x3e13ae8** (+0x20) |
| `init_cred` | 0x34a46a0 | **0x34a46a8** (+0x8) |
| `worker_thread` | 0x1028e0 | **0x1028b0** (−0x30) |
| `rcu_gp_kthread` | 0x1e2944 | **0x1e2940** (−0x04) |
| `P0_PHYS_OFFSET` | 0x40000000 | **0x0**（DRAM 起于 0，`memory@0`） |
| `P0_KERNEL_PHYS_LOAD` | 0x40200000 | **0x80000**（`boot.img` kernel_addr） |
| `struct rt_mutex_waiter` | prio 0x40 / deadline 0x48 | **prio 0x48 / deadline 0x50**（厂商在 +0x40 加了 qos/flag） |

`init_task` / `security_hook_heads` / `root_task_group` / `mem_section` / `max_pfn` /
`__per_cpu_offset` / `kmalloc_caches` 等与 AL00 相同 —— 但它们只是"碰巧相同"，不是可推断的。

## 构建

```bash
make -C lion-port PROJECT=LIO-AN00 NDK_ROOT=/path/to/android-ndk-r29
# 产物: lion-port/build/LIO-AN00/bin/{cve-2026-43499, cve-exp64, hu}
```

> 需要 Android NDK（`aarch64-linux-android35-clang`）。exp64 必须用 `-static`
> （`EXP_NOSTATICPIE`，Kirin 990/HarmonyOS-4 的 bionic loader 对 `-static-pie` 会在 main 前 SIGSEGV）。

## 上机

```bash
bash repro/linux/oneclick_an00.sh 3      # 提权 + Magisk（失败自动重启重试）
```

单轮成功率 30~50%（与 4G 同源瓶颈）；失败模式见 `docs/lion-port踩坑总记录.md` §8.2。
