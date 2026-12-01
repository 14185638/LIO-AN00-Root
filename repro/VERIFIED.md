# 验证记录 (VERIFIED)

## 0. LIO-AN00（Mate 30 Pro 5G）— 2026-12-02 ✅

> 设备：LIO-AN00（序列号已脱敏）· HarmonyOS 4.2.0.136 · Linux 5.10.43（构建 `Tue Sep 30 15:31:36 CST 2025`）
> 偏移来源：4.2.0.136 固件 `update_full_base.zip` → `BOOT.img` → arm64 Image →
> vmlinux-to-elf（206,417 符号），并用真机 trace 交叉验证（见 `../docs/AN00-适配分析.md`）

| 功能 | 判据 | 结果 |
|---|---|---|
| KASLR 泄漏 | `slide-kaslr-ok base=0x…` | ✅ |
| 内核提权 uid=0 | `hvc3: redirect live (nprim=3816)` + `root=1` + `exploit completed` | ✅ |
| SELinux 行为层 permissive | `mount -t tmpfs` = `MOUNT_OK` | ✅ |
| root shell（relay） | `hu -c id` → `uid=0(root)`、`CapEff=000001ffffffffff` | ✅ |
| Magisk 31.1 live 安装 | `magisk -v` = `31.1:MAGISK:R`、`magiskd` 运行 | ✅ |
| Magisk `su` | `su -c id` → `uid=0(root)` | ✅ |
| 短期稳定性 | 45s 浸泡：uptime 正常增长、`system_server` PID 不变、`su` 持续可用 | ✅ |
| Zygisk | 开启后 magiskd 注入 zygote 会卡死整机 | ❌ 保持关闭 |
| Magisk 管理器 | 曾因 `zygisk=1` 残留卡死；残留已清，未复测 | ⚠️ 未复测 |

**5G 专属注意事项**

- `magisk.db` 里 `zygisk` 必须为 0（残留 1 会导致 magiskd 启动时卡死整机，实测两次）；
- 安装脚本会把 `sys.boot_completed` 置 0 来模拟开机，已补 `setprop sys.boot_completed 1`；
- `magisk --stop` 会卸载 `/debug_ramdisk` 的 tmpfs，直接把 live 安装毁掉，别用它来重启 daemon。

---

## 一、LIO-AL00（Mate 30 Pro 4G）— 2026-11-29 历史记录

> ⚠️ 以下是 **4G 机型（LIO-AL00）** 的历史验证记录：偏移与 5G **不通用**，
> 仅作为移植方法与排障经验保留。

> 记录时间：2026-11-29 13:00　设备：LIO-AL00（序列号已脱敏）
> 说明：本文件区分「真机实测通过」与「仅静态/逻辑校验」，避免误信。

## 一、真机实测通过 ✅

| 项 | 命令 | 结果 |
|---|---|---|
| 提权本体 | `01_exploit.ps1` 的同一环境串（历史多轮） | `hvc3: redirect live` + `root=1` + `exploit completed` |
| root shell | `hu -c id` | `uid=0(root) gid=0(root)`；`CapEff=000001ffffffffff` |
| permissive | `hu mount -t tmpfs tmpfs /data/local/tmp/m` | 成功（`/proc/mounts` 可见） |
| 长期稳定 | 设备连续运行 | **6.8 小时**：root shell + kernelsu 全程在线，无崩溃 |
| KSU 加载（首次） | `hu /data/local/tmp/load_ko_lio ... 0x<slide>` | `[+] module loaded OK` / `/proc/modules` 出现 kernelsu / `initstate=live` |
| KSU 加载链路（复检） | 同上（模块已在时） | `UND=205 patched=205 missing=0 (table=205)` → `errno=17 File exists` + `已加载` |
| `00_check.ps1` | `powershell -File .\00_check.ps1` | 正常输出 adb/设备/载荷/root/KSU 状态 |
| `02_verify.ps1` | 同上 | id / 5 项 caps / mount 生效 / relay holder 全部正确 |
| `03_load_ksu.ps1` | 同上（模块已加载） | 正确短路：`[OK] already loaded` + `initstate: live` |
| `10_root.ps1 id` | 同上 | `uid=0(root) ...` |
| `10_root.ps1 ls -la /data/adb` | 同上 | 正常列目录（root 权限） |
| `10_root.ps1 "id; getenforce; ..."` | 同上（含元字符 → 走 `-f` 路径） | 3 条命令全部执行，输出正确 |
| `hu -f <script>` | 设备上执行多行脚本 | 3 行全部执行 |
| **SE 关闭（显示层）** | `mount -o bind /data/local/tmp/.se_permissive /sys/fs/selinux/enforce` | `getenforce` → **Permissive**，`cat enforce` → **0** |
| **SE 关闭（作用域）** | 对比 `/proc/1/ns/mnt` 与 relay 的 ns | inode 相同 `mnt:[4026533429]` → **全局生效（app 也可见）** |
| **SE 关闭（行为层）** | 关闭后 `mount -t tmpfs` | 成功（`/proc/mounts` 可见），说明内核真的不拦 |
| **SE 恢复** | `REPRO_SE_RESTORE=1 .\04_se_off.ps1` | `umount` 后 `getenforce` 回 **Enforcing**（可逆） |
| `04_se_off.ps1` | 幂等重复执行 | 先 umount 再 mount，重复跑不叠挂载 |
| **Magisk live 安装** | `magisk-43499-device.sh up` | `magiskd 运行中`、`magisk -v` -> `31.1:MAGISK:R` |
| **Magisk su** | 授权后 `su -c id` | `uid=0(root) gid=0(root) groups=0(root),1000(system),2000(shell)` |
| **Magisk 管理器** | 安装 APK + uiautomator dump | UI 显示 `Magisk 31.1 (31100)` / `Ramdisk 是` / `主页 模块 超级用户 日志 设置` |
| **管理器授权** | `magisk --sqlite INSERT policies` | `uid=2000|policy=2`、`uid=10120|policy=2`（policy 2 = Allow） |

## 二、仅静态校验（未在真机跑到，需你自行确认）

| 项 | 校验方式 | 说明 |
|---|---|---|
| `01_exploit.ps1` 的**完整重启重试循环** | PowerShell 语法解析通过 | 未跑，因为要重启设备，会中断当前 6.8 小时稳定状态 |
| `01_exploit.sh` / `03_load_ksu.sh` / `10_root.sh` | `bash -n` 语法通过 | 逻辑与 ps1 版一一对应 |
| `11_all_in_one.ps1` | 语法通过 | 会调用 01 → 需设备重启 |
| `HU_PROTOCOL.md` 里的 Python/Node 最小客户端 | 代码审阅 | 与 hu.c/relay.c 协议逐字段核对过；未实跑 |

## 三、环境事实（供复现时对照）

```
设备       : LIO-AL00 / HarmonyOS 4.2.0.136 / Linux 5.10.43 / aarch64
adb serial : <redacted>
稳定 boot  : uptime 24481s -> 24668s（6.8h）期间 root+KSU 全程可用
当轮 slide : 0x2596c80000（已写入 logs/last_slide.txt）
boot_id    : <redacted>

hu socket  : abstract unix "wlz_hu_v3"
ko         : kernelsu 196608 0 - Live (OE)
```

## 四、复现成功率参考

- 单轮（一次 boot 内一次尝试）：约 **30~50%**（瓶颈：KernelSnitch 侧信道 + exp64 页保持）
- 3 轮重启重试（`01_exploit.p1` 默认）：约 **70~85%**
- 刚冷却 + 刚重启时最高；设备连续 panic 后成功率显著下降（冷却 10~15 分钟可恢复）

## 五、已知无害噪音

| 输出 | 是否影响 | 说明 |
|---|---|---|
| `[!] sig_enforce 未清 0；...EKEYREJECTED`（loader） | 不影响 | 该 sysfs 写被 SELinux 拒；实际 sig_enforce 已由 exploit 清零，加载成功 |
| `[!] setresuid/gid errno=1`（loader） | 不影响 | loader 自身降权尝试失败，euid/caps 已足够 |
| `getenforce` 显示 `Enforcing` | 不影响 | fake policydb 的 permissive 不改这个显示 |
| `boot_id` 显示含 `e5ff-ffff` | 不影响 | oracle 调试残留 |
| `hu -c <多词命令>` 只取第一个词 | **会影响** | 已改：所有脚本用 `hu <多词>` 拼接形式或 `hu -f` |

## 六、SE "关闭"的两层结构（重要，避免误解）

| 层 | 状态 | 由什么实现 | 判据 |
|---|---|---|---|
| 行为层（拦不拦） | **已开（全放行）** | exploit 的 `SVC_PERM=1`：hvc3 把 `selinux_state.policy` 指向伪造 policydb，`permissive_map` 全 1 → `security_compute_av` 恒返回 `allowed=0xffffffff` | `mount -t tmpfs` 成功 / 写系统路径成功 / 无 avc denied |
| 显示层（报什么） | **已伪造为 Permissive** | bind mount `/data/local/tmp/.se_permissive` 覆盖 `/sys/fs/selinux/enforce` | `getenforce` = Permissive，`cat enforce` = 0 |

**为什么显示层不能改内核变量**：`get_selinux_enforcing()` 被华为编译成 `mov w0,#1; ret`（全 .text 无 BL 调用者，死代码），
`sel_read_enforce()` 里也是立即数 `mov w3,#1`。即没有"运行时 enforcing 变量"这个概念，
唯一内核级办法是 patch .text（只读 + 需要 EL2 代写，风险高），详见 `../15_se_off/README.md`。
bind mount 是零内核风险方案。

## 七、Magisk 路线（最终选用的管理器方案）

### 为什么选 Magisk 而不是 KernelSU

KernelSU 已完整验证不可直接用（详见 README 5D）：手上的 kernelsu_lio.ko 是 KSUN/supercall 分支，
与任何可用 ksud 的 uapi 协议都不匹配（内核返回 KernelSU version: 0，feature 全为 NOT_SUPPORTED）；
而 SukiSU-Ultra 官方 LKM 依赖 **CONFIG_KPROBES**，LIO 内核没有该配置（register_kprobe 等 10 个符号完全缺失）。
要在华为上用 KSU 只能拿源码改成 LSM hook 模式自行编译 —— 那是独立的大工程。

### 实测结论（Magisk 31.1 live 安装）

```
Magisk    : 31.1:MAGISK:R (31100)
magiskd   : 运行中 (pid 稳定)
MAGISKTMP : /debug_ramdisk
su -c id  : uid=0(root) gid=0(root) groups=0(root),1000(system),2000(shell)
管理器 UI : Magisk 31.1 (31100) / Ramdisk 是 / 主页|模块|超级用户|日志|设置
```

### 必须注意的坑（已全部修复进脚本）

| 坑 | 现象 | 根因 | 修复 |
|---|---|---|---|
| magiskpolicy --live 把系统写死 | 安装看似成功，随后 init SIGSEGV、zygote stopped、system_server 消失、pm 服务全无（系统半死） | 本方案把 selinux_state.policy 指向伪造 policydb（只有头部副本+permissive_map），magiskpolicy --live 往里写真实规则 -> 内核遍历不存在的结构 -> init 崩 | 设备脚本默认**跳过**该步（FORCE_MAGISKPOLICY=1 才启用）；magiskd/su/管理器都不依赖它 |
| grant 脚本 CRLF | /debug_ramdisk/magisk + 回车 + inaccessible or not found | PowerShell Set-Content 写 CRLF，设备 sh 把 \r 当命令的一部分 | 改用 [IO.File]::WriteAllText 写 **LF** |
| stop/start zygote 后立刻装 APK | cmd: Can not find service: package | zygote 重启后 package 服务需要几秒恢复 | 安装前轮询 pm list packages 直到可用 |
| 管理器重复安装 | 每次都 adb install 浪费时间 | APK 在 /data 分区，重启不丢 | 脚本先检查，已装则跳过 |

### 依赖与寿命

- **依赖**：root + permissive（mount tmpfs 与 stop/start zygote 都要）+ zygote 正常运行
- **寿命**：RAM-only（tmpfs 在 /debug_ramdisk），**重启即失效**；重跑 14_magisk.ps1 即可
- **持久部分**：管理器 APK（/data）、/data/adb/magisk/*、模块 zip（如装过）
- **Zygisk**：显示禁用（因为跳过 magiskpolicy），普通 su / 模块用法不受影响

### 模块安装实测（LSPosed v2.2.1）

| 项 | 结果 | 证据 |
|---|---|---|
| 模块安装（用 xinran 脚本自带的 `up <zip>`） | ✅ 成功 | `- Welcome to LSPosed!` / `- Done` / 解压出 `zygisk/arm64-v8a.so`、`lib/libpreload64.so`、`lspd`、`manager.apk` 等 |
| 落盘位置 | ✅ `/data/adb/modules/zygisk_lsposed` | 软重启的 `magisk --post-fs-data` 把它从 `modules_update` 升级到 `modules` |
| module.prop | ✅ v2.2.1 (7912) | `description=... Requires Zygisk enabled.` |
| **激活（LSPosed 真正工作）** | ❌ **失败** | 无 `lspd` 进程、`/data/adb/lspd` 为空、无 `org.lsposed.manager` APK |

**根因（第一版结论，已被推翻）：当时以为 Zygisk 在 live 安装下根本不可用。实际情况是「配置时机」问题。**

真正的根因链（第二版，已验证）：

1. `magiskd` **只在第一次启动时读一次** `settings` 表里的 `zygisk` 开关；
2. 第一轮我们是在 magiskd 已经跑起来之后才写 `zygisk=1`，它永远不会重建 zygisk 引擎，
   所以 `/debug_ramdisk/.magisk/zygisk/` 一直不存在、管理器显示「禁用」；
3. LSPosed 的 `post-fs-data` 阶段因此被 `ignore`，Zygisk 库从不加载。

**修复（关键：预置时机）**：在 `magisk-43499-device.sh` 的 `[4/7]` 之前，也就是 **magiskd 首次启动之前** 写入：

```sh
"$MAGISKTMP/magisk" --sqlite \
    "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',1)"
```

然后正常启动 magiskd（它会读到 zygisk=1）→ 软重启 → Zygisk 注入 zygote。

**验证结果（✅ 全部通过）**：

| 判据 | 结果 |
|---|---|
| `/cache/magisk.log` | `zygisk_lsposed: exec [service.sh]`（此前是 `ignore`） |
| `lspd` 进程 | 运行中（root，pid 11253） |
| `/data/adb/lspd/` | `config/ log/ log.old/ lock monitor` 结构完整 |
| LSPosed 管理器 | `org.lsposed.manager` 安装成功，UI 完整：概览 / 模块 / 仓库 / 设置，**无「未激活」警告** |
| 管理器版本 | `2.2.1 (7912)` |
| 界面风格 | **Miuix**（LSPosed 2.x 内置，已选中） |

**额外踩到的坑**：`magisk --stop` 会**卸载 `/debug_ramdisk` 的 tmpfs**，直接把 live 安装毁掉
（不是只停 daemon）。要重启 magiskd 只能在重新安装时做，不能事后 `--stop`。

**结论（修正）**：
- Magisk live 安装下 **Zygisk 可用**，前提是 zygisk 配置必须在 **magiskd 首次启动前**写好
- LSPosed 因此可以正常激活，并且自带 Miuix 主题
- 完整一键流程：`REPRO_MODULE=<lsposed.zip> 14_magisk.ps1` → `soft_reboot.ps1`
