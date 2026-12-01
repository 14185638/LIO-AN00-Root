# lion-port 移植 & LIO-AL00 提权踩坑总记录

> ⚠️ 本文主体是 **LIO-AL00（4G）阶段**的踩坑记录；5G（LIO-AN00）的适配与证据见 [`AN00-适配分析.md`](AN00-适配分析.md)。

> 记录范围：2026-11-28 ~ 11-29，IonStack-HW（WLZ-AN00）→ LIO-AL00 移植全过程
> 目标设备：HUAWEI LIO-AL00（Mate30 Pro，麒麟 990 5G），HarmonyOS 4.2.0.136，内核 5.10.43
> 参照工程：IonStack-HW（作者 qwe28256，WLZ-AN00 同芯片），配套管理器 Hagisk
> 最终结果：**uid=0 root shell + SELinux permissive + KSU 模块加载成功且不卡死**

**本文档定位**：只看"哪里会翻车、为什么、怎么修"。想按时间线看过程请读 [工程经历.md](工程经历.md)；
想直接动手复现请看第 10 节的稳定流程。

**关联文档**
| 文档 | 内容 |
|---|---|
| [lion-port踩坑总记录.md](lion-port踩坑总记录.md) | **本文** —— 全部坑的分类、根因、修复、方法论 |
| [工程经历.md](工程经历.md) | 早期（13_uid0_reliable 时代）的时间线工程记录 |
| [任务卡.md](任务卡.md) | 目标/状态/上机执行清单 |
| [lion-port进展.md](lion-port进展.md) | lion-port 移植阶段性记录 |
| `../lion-port/` | 源码工程（含 build_all.bat / retry_loop.ps1 / fk3_test.ps1） |
| `../14_ksu_load/` | KSU 加载器与符号表 |
| `../21_hagisk_deploy/` | Hagisk APK 与部署脚本 |

---

## 0. 先看结论：这轮踩坑的统计学

| 类别 | 坑数 | 致命坑 | 备注 |
|---|---|---|---|
| 构建 / 脚本环境 | 9 | 3 | 全是"看起来编译成功其实是旧产物"类 |
| 偏移 / 数据结构布局 | 7 | 4 | WLZ 与 LIO 的隐性差异 |
| fake policydb / hvc3 | 6 | 3 | **本轮的终极根因都在这里** |
| HKIP（华为内核级校验） | 5 | 2 | 反汇编才能看穿 |
| 并发 / 时序 | 4 | 2 | 高负载设备放大的问题 |
| 诊断工具 | 6 | 2 | 华为把常规诊断通道全关了 |
| KernelSU 加载 | 7 | 1 | 两个符号表 + slide |
| 设备 / 流程 | 6 | 2 | 概率性失败与设备疲劳 |

**一句话教训**：
> 所有"随机点崩溃"最后都归结为一个**确定性的布局/指针错误**（`redirect 写 fake+8`）；
> 在找到它之前，每一轮 panic 的崩溃点都不一样，会让人误以为是并发或设备不稳。

---

## 1. 构建 / 脚本环境坑

### 1.1 `build_all.bat` 的 `if errorlevel` 逻辑反转 —— 编译失败却"BUILD OK"
- **现象**：改了源码，跑 `build_all.bat` 显示 `BUILD OK`，但产物字节数/time 都不变，真机行为还是旧的。
- **根因**：`if errorlevel 1` 写在 `if not exist` 之后被吞；以及 clang 的 stderr 没进 errorlevel 判断。
- **修复**：每步编译后立刻 `if errorlevel 1 goto :fail`，结尾用 `dir` 打印三个产物的大小 + 时间戳核对。
- **教训**：**Windows 批处理里"BUILD OK"三个字毫无意义，只看产物时间戳和字节数**。

### 1.2 `-DTARGET_CONFIG_H="..."` 的引号被 cmd 吃掉
- **现象**：想用编译宏切换 target 配置，引号消失 → `#include` 展开成含斜杠的路径 → 编译报找不到。
- **修复**：放弃宏，`src/offset.h` 里直接 `#include "targets/LIO-AL00/target.h"` 硬编码。
- **教训**：Windows cmd → clang 的引号传递是三层转义地狱，能不用宏就不用。

### 1.3 PowerShell 5.1 解析 `param(...)` 失败
- **现象**：`param([string]$Tag = "fk3", ..., [int]$WaitAfter = 15])` 报
  `Missing ')' in function parameter list`，错误位置指向 char 68（正好是 `]`）。
- **修复**：不用 `param()`，改 `$args` 位置参数：
  ```powershell
  $Tag = if ($args.Count -gt 0) { $args[0] } else { 'fk3' }
  ```
- **教训**：这个环境里 `powershell.exe -File` 对 param 默认值解析有坑，**能用 `$args` 就别用 `param`**。

### 1.4 脚本里写中文 → PowerShell 解析失败
- **现象**：同样的脚本，加了中文注释后报 `Missing ')'`；去掉中文又好了。
- **根因**：文件是 UTF-8 **无 BOM**，PowerShell 5.1 按本地代码页解析中文 → 字节错位。
- **修复**：`.ps1` 一律**纯 ASCII + CRLF**（注释也用英文）。
- **教训**：给 PowerShell 5.1 写脚本 = 纯 ASCII + CRLF，无例外。

### 1.5 NDK 里没有 `aarch64-linux-android31-clang.exe`
- **现象**：照抄别的工程 → `is not recognized`
- **实际**：`<NDK>` 的 prebuilt bin 下**只有 `clang.exe`**（新版 NDK 的 wrapper 被移除）。
- **修复**：`clang.exe --target=aarch64-linux-android31 ...`

### 1.6 PowerShell 调 clang：参数丢失、静默无输出
- **现象**：`& $clang --target=...` 返回 rc 空，产物没生成，也没报错。
- **修复**：`cmd /c "E:\...\clang.exe --target=... -o out src.c 2>&1"`。
- **教训**：Windows 上跑外部编译器，**用 cmd /c 包一层**最稳。

### 1.7 两个 `common.h` —— 声明加到了错的那份
- **现象**：在 `src/common.h` 里加了函数声明，`fops.c` 仍报 `call to undeclared function`。
- **根因**：工程里同时存在 `src/common.h` 和 `src/targets/LIO-AL00/common.h`；
  `fops.c` 的 `#include "common.h"` **同目录优先** → 命中的是 target 目录那份。
- **修复**：声明加到 `src/targets/LIO-AL00/common.h`；并把 `exp64/payload.h` include 进 fops.c。
- **教训**：多份同名头文件时，grep 找到的内容不等于编译器看到的内容。

### 1.8 `adb shell` 的引号在 PowerShell 里被双重剥离
- **现象**：`adb shell 'cmd "grep Cap /proc/self/status"'` → 远端收到 `grep` 无参数 → `grep: no REGEX`；
  `mkdir -p A && mount ...` → `mkdir: Needs 1 argument`。
- **根因**：PowerShell 先吃一层，Windows adb 拼参数时再吃一层，远端 sh 看不到引号。
- **修复**：**用 Node 的 `spawnSync` 精确传参**（不经过任何 shell）：
  ```ts
  spawnSync(ADB, ['shell', '/data/local/tmp/hu -c "grep Cap /proc/self/status"'])
  ```
- **教训**：复杂命令别走 PowerShell 字符串，走 `spawnSync(可执行, 参数数组)`。

### 1.9 `hkip_safe_fork()` 里的 `fork()` 子串
- **现象**：替换完 5 处 fork 后 grep `fork()` 仍然全中，误以为没替换成功。
- **根因**：新名字 `hkip_safe_fork()` 自身包含 `fork()` 子串。
- **教训**：grep 校验替换结果时用词边界或直接看行内容。

---

## 2. 偏移 / 数据结构布局坑（WLZ → LIO）

### 2.1 ★ `svc_sid` 硬编码 810（WLZ 的 vold）—— 第一个致命坑
- **现象**：fk3 走到 `rootsvc: arm=1` 之后必 `kernel_panic,bug`，`worker r1 commit ok` 永不出来。
- **根因链**：
  1. IonStack 把 `svc_sid` 写死 `810`（WLZ 上 = `u:r:vold:s0`，有 setuid/setgid）。
  2. **LIO 的 sid 是运行时分配的**（`shell=1907/1911/1921/1932` 每次 boot 都变），810 在 LIO 上没有对应权限。
  3. `setresgid(0,0,0)` → `ns_capable_setid` → `selinux_capable` 用 sid 810 → **无 CAP_SETUID/CAP_SETGID** → 拒绝（EPERM）。
  4. 失败路径 → `abort_creds(new_fobj)` → `put_cred` → usage 归 0 → `__put_cred` → `security_cred_free` → **`kfree(fobj)`**。
  5. fobj 是 **buddy order-3 页里的中间地址（非 slab 对象）** → `kfree` 走 `!PageSlab` 分支 → `BUG_ON(!PageCompound)` → panic。
- **修复**：`svc_sid` 默认改用 `scan_sidtab` 扫出的真实 shell sid（`SVC_SID` 环境变量仍优先，Hagisk App 传 73=init 静态 sid）。
- **证据**：`rootsvc: sidtab scan: shell=1991 ... init_type=823` + 拒绝后接 `kernel_panic,bug`。
- **教训**：**跨机型移植里，凡是"SID 数字""PID 数字""地址"一律不能硬编码**；sidtab 扫描是必须的第一步。

### 2.2 sidtab 扫描跨 16MB configfs 块边界 → oops
- **现象**：sidtab 扫到某个 leaf 时 oops。
- **根因**：configfs 任意读按 **16MB 块**寻址（`page = va & ~0xffffff`，`pos = va & 0xffffff`），一次读 4096B 若跨块尾就越界。
- **修复**：`want = min(4096, 0x1000000 - pos)`。

### 2.3 ★ LIO 的 ashmem SET_NAME **不加** `dev/ashmem/` 前缀 —— 第二个致命坑
- **现象**：所有 configfs blob 读写都返回 0 字节（EOF），`cfi misc_fops mismatch ret=0`；单测 ioctl 却成功。
- **根因**：WLZ 的 ashmem 会在 name 前加 11 字节前缀，IonStack 的 configfs 代码按"count = name[0] 起的 8 字节"取长度；LIO **不加前缀**，且 `ASHMEM_NAME_PREFIX_LEN` 被当作 11 → 取到 0 → `*ppos=0` → EOF。
- **修复**：
  - `ASHMEM_NAME_PREFIX_LEN 0`
  - `configfs_read_once` 里**显式把 count 写成 `0x2020202020202020`**（count@+0 与 ashmem name[0..7] 同址重叠）
- **自证工具**：`ashmem_selftest.c`（编译成 .so）单独验 `ioctl(0x41007701)=0`、`GET_NAME(0x81007702)` 回读 "ZZ" 原样。
- **教训**：**IonStack 里所有 "WLZ 特化" 的常量都要逐个证伪**，哪怕看起来是 ASHMEM 通用行为。

### 2.4 ashmem 设备节点名带 boot_id 后缀，label 每 boot 变
- **现象**：`open("/dev/ashmem")` 失败 / 打开错设备。
- **实际**：节点名是 `/dev/ashmem<boot_id>`，且 SELinux label 随 boot 变化。
- **修复**：`init_ashmem_path` 改为**扫 /dev 按 `rdev == (10,117)` 找**（用位运算手写 major/minor，Android NDK 的 `sys/sysmacros.h` 不可靠）。

### 2.5 cred 布局 = `atomic_t(4B) usage`
- 三个独立证据才敢定稿：
  1. `prepare_creds` 反汇编：`str w8, [x19]` = **4 字节**写 usage=1，memcpy 大小 0xa8
  2. `init_cred` dump：usage=4@0x00，uid/gid=0@0x04/0x08，caps 满 @0x30/0x38/0x40
  3. fake 对象日志：`hdr[0]>>32=2000`（uid 在 4 字节偏移）
- **结论**：`target.h` 里 `CRED_*_OFF` 全部按 4B-usage 布局重算，**与原 WLZ 头文件不同**。

### 2.6 `.text` 段整体漂移 -0x30，旧记录的 `sig_enforce` 地址是错的
- **现象**：`SIG_ENFORCE_IMAGE = 0xffffffc013e834858`（旧记录）→ 写进去读回也不对。
- **实际**：vmlinux nm 权威 `sig_enforce @ 0x03834858`（image offset），即 `0xffffffc013834858`。
  LIO 的 .text 整体比 WLZ 漂移 **-0x30**。
- **教训**：**符号地址一律 nm 重新取**；旧工程的 target.h 只当线索，不当事实。

### 2.7 ★ `get_selinux_enforcing` 是硬编码常量，写 enforcing 变量无效
- **现象**：想绕过 hvc3，直接写 `selinux_state.enforcing = 0`，发现根本没这个变量。
- **反汇编**：
  ```
  get_selinux_enforcing:
      mov w0, #0x1
      ret
  ```
  **华为把 enforcing 编译期写死为 1**，没有可写变量。
- **结论**：要 permissive **只能走 fake policydb（permissive_map）路线**，这也是 IonStack 的设计原因。
- **坑中坑**：别浪费时间找 "selinux_state.enforcing 偏移"。

---

## 3. fake policydb / hvc3 坑（本轮终极根因集中地）

> hvc3 做的事：把 `selinux_state.policy` 指向一块自造的 `struct selinux_policy`（fake），
> 里面 sidtab 用真的、policydb 用真 policydb 头部副本，只把 `permissive_map` 改成"全 1 节点链表"。
> 内核照常做真实类型转换，但每个 domain 计算权限时都走 permissive。

### 3.1 ★ 旧布局：sidtab 置 NULL + policydb 错位 8 字节
- **现象**：`SVC_PERM_ONLY` 下 permissive "生效"了，但随后 `kernel_panic,bug`。
- **根因**：
  - 结构是 `struct selinux_policy { struct sidtab *sidtab; struct policydb policydb; }`
  - 旧代码把 `fake+0` 清 0（sidtab=NULL），policydb 从 `fake+8` 开始写 → **整体错位 8 字节**。
  - permissive 检查只用 policydb，所以"看起来生效"；但 `sid → context` 路径（`/proc/self/attr/current`、audit、`context_struct_to_string`）会做 `sidtab_search(NULL, sid)` → 空指针崩溃。
- **修复**：`fake+0 = 真 sidtab`，`fake+8 = pdb+8`（按真实布局对齐复制）。
- **教训**：**"生效了"和"正确"是两件事**；permissive 生效不代表 fake 结构自洽。

### 3.2 ★★★ 终极根因：redirect 写 `fake+8`（本该写 `fake`）
- **现象**（最关键的一组观察）：
  - `hvc3: redirect live (nprim=3816 nodes=10 ALL permissive)` 打印成功
  - 紧接着 **任何 fork 都崩**：keeper 的 `fork()` 崩（`keeper: [K1] before fork` 之后就没了）、`system()` 的 fork 崩
  - 不 fork 时（`NO_KEEPER=1` + 不加载 KSU）能走完 `exploit completed`，但**过几秒设备仍会异步崩**（系统里 adbd/init 的 AVC miss）
  - 崩点每次不同：sidtab scan / r1 后 / hvc3 node / redirect 后 —— 极像"并发/设备不稳"
- **根因**：
  ```
  内核把 state.policy 当 struct selinux_policy*：
    avc_compute_av:        sidtab_search(&policydb->sidtab, ssid)       -> policy + 0
    security_compute_av:   context_struct_compute_av(&policy->policydb)  -> policy + 8
  旧代码写 state.policy = fake + 8
    -> 内核读 policy->sidtab = *(fake+8) = policydb 的第一个字段（mls_enabled, int）
    -> sidtab 指针变成垃圾（如 0x1 或 0xee8）
    -> 任何 AVC miss（fork/exec/open）-> sidtab_search(垃圾) -> 崩
  ```
  而 permissive 检查本身只用 `policy->policydb.permissive_map`（= `fake+8+0x230` = `fake+0x238`），
  所以 **AVC 缓存命中时不崩、miss 时崩**，表现为"随机/异步崩溃"。
- **修复**：`uint64_t fk = fake;`（写 fake，不是 fake+8）。
- **验证**：修复后 `redirect live` → `exploit completed` → 设备持续 **6 分钟+ 无崩溃**。
- **教训**（最重要的一条）：
  > **"permissive 生效后一切 fork/异步崩" = fake policy 语义不自洽，不是并发问题。**
  > 判定标准：写指针前，先反汇编确认内核把这个字段当什么类型、读它的哪个偏移。
  > IonStack 注释里"policydb is embedded at +8"是对的（指 fake 内部布局），但 **redirect 的目标应该是 selinux_policy 起点**，两者混淆了整整一天。

### 3.3 AVC/audit 必须**先 flush 再 redirect**
- **现象**：redirect 写完立刻崩（比 3.2 更早，`[S4]` 之后无输出）。
- **根因**：redirect 瞬间 AVC 缓存里还留着旧 policy 算出的条目，且 audit 还开着。
- **修复**：把 `audit_initialized/audit_enabled 清零` + `avc_cache_threshold=0x0f000000` + `slots 清 0` + `active_nodes=0` **全部移到 redirect 之前**。
- **教训**：**改全局指针前，先把它依赖的缓存/审计子系统静音**。

### 3.4 ★ scratch 选页用了 WLZ 的偏移（在 LIO 上是 .data）
- **现象**：fk3 之后 hvc3 的 node 写入在 **node[5]/[6]/[7] 随机点** panic；而 `SVC_PERM_ONLY`（不跑 fk3）100% 稳定。
- **根因**：`scr_prefer[] = {0x42da000, 0x42d1000, 0x41ac000, ...}` 是 **WLZ 的 .bss padding 偏移**；
  readelf 实测 **LIO 的 .bss 是 `[0x13c7f008, 0x142eff58]`**，这些偏移落在 LIO 的 **.data** → 写入破坏活对象 → 随机点崩。
- **修复**：LIO 禁用 `scr_prefer`。
- **教训**：**"padding 页"是机型/链接布局相关的，跨机型必须重新扫**。

### 3.5 .bss 尾扫会选到"未初始化的活对象"
- **现象**：禁用 prefer 后仍崩。
- **根因**：尾扫按"读两次都是 0"判断 padding，但 .bss 里的活对象（如 `hkip_uid_root_bits @0x42b0000`）在 boot 初期**恰好也是 0** → 误判 → 写入 → 破坏 HKIP 位图 → 崩。
- **修复（最终）**：**彻底不用 .bss**，`hvc3_scratch()` 直接返回 0，让调用方走 **payload 页** fallback。
- **教训**：**"内容是 0"不等于"没人用"**。

### 3.6 ★ fake 放在 `page_base + 0x4000`（第 5 页）—— 该页没被 payload hold
- **现象**：node 全写完后，`[S1] write fake sidtab` 立刻崩。
- **根因**：payload 通过 64KB skb 分散写入**泄漏块的若干页**，只有被 skb frag 捕获的页被 hold；
  `base+0x4000` 恰好没被捕获 → 页已回 buddy → 写它就崩。
  而 `fobj @+0x2200`、`tsec @+0x2400` 所在页**必然**被 payload 填充 → 一定 hold。
- **修复**：`fake = page_base + 0x2500`（与 fobj/tsec 同页）。
  排布核对：`fake+0x000..0x7ff` 放 sidtab+policydb，`fake+0x808..0xa88` 放 ebitmap nodes → **正好在 0x2000~0x2fff 页内，不跨页**。
- **教训**：**任何"自己的假结构"都要放进已被自己 pin 住的页**，并算清跨页边界。

### 3.7 oracle 诊断本身成为崩溃源
- **现象**：ENOTTY 轮里想用 boot_id oracle 读 `misc_fops` 真实值 → 诊断代码又跑一次 exp64 → 设备崩。
- **修复**：移除该调用。ENOTTY 直接 poison + 跨重启重试。
- **教训**：**诊断代码必须比被测路径更保守**。

---

## 4. HKIP 坑（华为的 EL2 级内核校验）

> HKIP = 华为在 EL2（hypervisor）里做的完整性校验。它在内核关键路径插检查，
> 校验失败会让内核执行 `brk #0x800`（BUG）而不是返回错误码 —— 表现就是 panic。

### 4.1 HKIP 只有 3 个检查点（反汇编确认）
```
copy_process       -> hkip_check_xid_root（fork 时查当前进程）
prepare_creds      -> hkip_check_xid_root（分配 cred 时查）
generic_permission -> hkip_check_gid_root（文件访问时查 gid）
```
- 位已设 → 直接 ret（跳过）；
- uid/gid == 0 且位未设 → printk + `brk #0x800`。

### 4.2 `hkip_update_xid_root` 只在 uid==0 时才调 HVC
- **关键**：`unshare(CLONE_NEWUSER)` 时 uid 变 65534 → 期望位 = 0 → **根本不调 HVC → 位永远不设**。
- 反汇编：期望位 = `(uid==0 || euid==0 || suid==0)`；只有"期望位 ≠ 当前位"才调 `HVC(0xc6001050, bits, pid, expect)`。

### 4.3 ★ fork 时给 child pid 设位的 HVC 会被 EL2 拒绝 → `brk #0x800`
- **现象**：`kernel_panic,init`，日志停在 `fk3: worker go uid=0 ..., forking relay` 附近，随机点。
- **反汇编证据**：
  ```asm
  hkip_init_task:
    ... 读 child cred 的 uid/euid/suid 计算期望位
    bl  hkip_hvc            ; HVC(0xc6001050, uid_root_bits, child_pid, 1)
    cbnz w0, +0x2a4         ; EL2 拒绝 ->
  0xc80: brk #0x800         ; BUG -> panic
  ```
- **结论**：**LIO 上 uid=0 进程一 fork 就 BUG**（WLZ 上不会）；这解释了 relay/proof 里每个 fork 都踩雷。
- **修复 A（enroll，已验证）**：fork 前先做一次 `setresuid(0,0,0)`（uid 已经是 0 也强制走 commit）：
  `commit_creds -> hkip_update_xid_root -> 对【当前 pid】HVC 设位` —— 当前 pid 的 HVC 是 EL2 接受的。
- **修复 B（safe_fork，备用）**：fork 前临时降权 `setresuid(2000,2000,2000)`（child 期望位=0 → 不调 HVC），fork 后恢复；child 需要 root 时自己 `setresuid(0)`。
  注意：**降权本身也会触发一次"清位"HVC**，不是零风险，优先用修复 A。

### 4.4 位图不能直接写（被 EL2 监控）
- 想"把 `hkip_uid_root_bits` 全置 1"让所有检查短路 → **写时就崩**（该地址被 hkip 的 RO/ROWM 机制监控，nm 里能看到 `hkip_register_ro/rowm`）。
- **结论**：hkip 位图路线放弃（保留 `HKIP_BITS=1` 开关但默认关）。

---

## 5. 并发 / 时序坑

### 5.1 ★ relay 主循环是"无 sleep 忙等"，制造 syscall 风暴
- **现象**：relay 起来之后各种奇怪崩；`SVC_PERM_ONLY`（没有 relay）100% 稳定。
- **根因**：
  - `hu_sock_init()` 把监听 socket 设成 **O_NONBLOCK** → `accept()` 立即返回 EAGAIN
  - 主循环每轮还 `open(HU_CTL)`（文件不存在）
  - 整个循环**没有任何 sleep** → ~10µs 周期制造 waitpid+accept+open 风暴
  - 与 parent 的 configfs 写在 8 核负载 40+ 的 LIO 上并发 → 放大竞态
- **修复**：主循环末尾加 `poll(&pfd, 1, 500)`（有连接立即唤醒，无连接安睡）。
- **教训**：**移植别人的 relay/daemon 时，先看主循环有没有睡点**。

### 5.2 fake cred_jar 的暴露窗口：`usleep(100)` 不可控
- **现象**：arm fake cred_jar 后 worker 的 `setresuid` 偶尔读到坏 freelist。
- **根因**：LIO 常态 loadavg ~40，`usleep(100)` 实际唤醒延迟可能是几百 µs~ms，窗口放大。
- **修复**：轮询从 `usleep(100)` 改 `sched_yield()`（几 µs 返回，不饿死同核）。
- **辅助**：arm 前**读回校验 5 个关键字段**（cpu_slab / object_size / freelist / page / enc 编码），不符就**不碰 cred_jar 直接返回**（实测 100% 匹配 → 证明伪造结构正确，崩溃不在伪造数据）。

### 5.3 ★ `cgroup_escape_self` 写 `cgroup.procs` 会崩
- **现象**：relay 部署阶段，`cgroup_escape_self()` 之后设备 panic。
- **绕过**：`SKIP_CGROUP=1`。**根因未查清**（cgroup 迁移路径与 HKIP 的交互待查），但不影响目标。
- **注意**：跳过 cgroup 后 relay 仍可能被 adbd 的 cgroup kill 波及 → 由 `setsid()` + `SIGHUP ignore` 兜底。

### 5.4 `FINAL_INIT=1` 路径不需要 fork relay
- `rl = init_mode_r ? 0 : fork()` → FINAL_INIT=1 时 **worker 自己当 relay**，绕开了 4.3 的 fork 雷。
- **这也是最终稳定路径选 `SVC_FINAL_INIT=1` 的原因之一**。

---

## 6. 诊断工具坑（华为把常规通道全关了）

### 6.1 `logcat -b kernel` 永远空
- **现象**：以为能抓到内核 BUG 栈，实际 `adb logcat -b kernel -d` 无输出。
- **根因**：华为禁用 klogd 把 printk 送进 logd。
- **只能**：`logcat -b main -b events` 能看到 **auditd 的 SELinux 消息**，看不到内核栈。

### 6.2 `dmesg` 被拒
- `dmesg: klogctl: Operation not permitted`。

### 6.3 pstore / ramoops 参数 root-only，且 panic 后 log_buf 清零
- `/sys/module/ramoops/parameters/*`、`/sys/fs/pstore/` 全部 Permission denied。
- **绕法**：在 exploit 里（拿到 uid=0 之后）读 pstore，dump 到 `/data/local/tmp/pstore_dump.txt`，下一轮拿回来。
- **坑中坑**：worker 是 shell 域时读 `/sys/fs/pstore` **被 SELinux 拒（EACCES）** → 必须在 permissive 生效后读。

### 6.4 `panic_on_oops=0` 并不能阻止所有 panic
- 清零 `panic_on_oops/panic_on_warn` 能让 oops 只杀进程；
- 但 HKIP 用的是 **`brk #0x800`（BUG）**，走 `panic()` 而不是 oops 路径 → **照样重启**。
- **教训**：brk 类 BUG 不受 panic_on_oops 影响。

### 6.5 pstore dump 的时序困境
- dump 要 uid=0 + permissive，而 permissive 一生效系统很快就崩（3.2 未修复时）。
- **修复 3.2 之后**：permissive 稳定，dump 随时可读。

### 6.6 boot_id oracle 只能当"读通道"，不能高频用
- `EXP_TREE_TARGET_IMG/EXP_TREE_VALUE_IMG` 可以把 rb_erase 的写目标改到 `random_table[].data`，再读 `/proc/sys/kernel/random/boot_id` 得到任意 8 字节 —— 不依赖 configfs 的读通道。
- **代价**：每次要做一次完整 exp64，**概率性失败**，且会破坏 boot_id 显示。
- **结论**：只做一次性决定性验证，不做常规诊断。

---

## 7. KernelSU 加载坑

### 7.1 两个符号表文件，loader 编译用的是旧的那个
- `10_ksu_lio/ksu_syms.h` → **189** 个符号（旧）
- `14_ksu_load/ksu_syms_lio.h` → **205** 个符号（新）
- 但 `load_ko_lio.c` 里是 `#include "ksu_syms.h"` → 编译出的 loader 只有 189 表
- **现象**：`UND=205 patched=179 missing=26 (table=189)` → 中止
- **修复**：把 205 表复制成 `ksu_syms.h` 重新编译 loader。

### 7.2 缺失的 26 个符号 vmlinux 里全都有
`param_ops_ullong / kasprintf / kick_all_cpus_sync / __arm64_sys_close / __flush_icache_range / swapper_pg_dir / __arm64_sys_unshare / sort / bsearch / strrchr / strcpy / find_next_bit / strchrnul / kstrtoull / ___ratelimit / strndup_user / tracepoint_probe_register / sidtab_destroy / avc_has_perm / current_is_single_threaded / security_bounded_transition / kmemdup_nul / sidtab_context_to_sid / mls_context_to_sid / policydb_context_isvalid / ebitmap_destroy`
- `aarch64-linux-gnu-nm vmlinux_A.elf` 逐个查到，补进表即可。

### 7.3 `load_ko_lio` 必须带本次 boot 的 slide
- slide 每次 boot 都变（本会话见过 `0x1b5cc80000 / 0x2596c80000 / 0x2aaae80000` ...）。
- 来源：exploit 日志里的 `slide-kaslr-ok ... slide=0x...` 或 `pipe physrw ... slide=...`。
- **坑**：loader 自己会 setresuid/gid 失败（errno=1）、写 `sig_enforce` sysfs 失败（errno=13）—— **都是噪音**；只要 `UND=205 patched=205 missing=0` 且走到 `init_module` 就说明 loader 逻辑没问题。

### 7.4 enforcing 下 `init_module` 必然 EPERM
- **现象**：`[-] load failed: errno=1 (Operation not permitted)`
- **根因**：SELinux module_load 在 shell/init_tmpfs 域下拒绝；`sig_enforce` 那条提示是误导。
- **结论**：**必须等 hvc3 permissive 生效后再加载**。

### 7.5 ★ 在 `system()` 里跑 loader 会死，在 hu 里跑才成功
- exploit 内部用 `system("/data/local/tmp/load_ko_lio ...")` → EPERM + 崩（system 的 fork 也踩 4.3 的雷）
- 改成 `hu -c "load_ko_lio ..."` → **`[+] module loaded OK`**
- 差异：hu 的 shell 是 uid=0 gid=0 + 全 caps + init userns。

### 7.6 ko 是 **LSM 版**，没有 /dev/kernelsu 是正常的
- ko 里的字符串：`KernelSU: lsm_hook ...`、`KernelSU: sys_call_table=0x%lx`、`KernelSU: ksu ioctl: permission denied for cmd=...`
- 说明该版 KSU 走 **sys_call_table patch + ioctl 接口**，不注册 misc 设备。
- **所以**：`/proc/misc` 没有 kernelsu、`/dev/kernelsu` 不存在，**都不是失败**；判据是 `/proc/modules` 有 kernelsu 且 `initstate=live`。

### 7.7 模块加载成功后的稳定判据
```
/proc/modules: kernelsu 196608 0 - Live ... (OE)
/sys/module/kernelsu/initstate: live
持续 5+ 分钟不卡死、root shell 仍可用
```

---

## 8. 设备 / 流程坑

### 8.1 KernelSnitch 泄漏是概率性的
- **现象**：`KernelSnitch mm_struct leak failed`，一跑好几轮失败。
- **根因**：侧信道（时序）在高负载（loadavg 40+）下噪声大；`free3 -1`（buddyinfo 读不到 Normal zone）时 absorb 会吸到 cap（~1366 对 socketpair），内存压力大。
- **对策**：`prepare_kernel_page` 自带 72 次重试 + **跨重启重试**（retry_loop 3~5 轮）。

### 8.2 exp64 写原语的两种失败模式
| 模式 | 日志 | 含义 | 处理 |
|---|---|---|---|
| 未落地 | `cfi misc_fops mismatch ret=0` | rb_erase 没执行（stamp/trigger 失败） | not_hijacked=1 → **同 boot 安全重试** |
| 页坏 | `probe SET_NAME=-1/25` + `ret=-1 ENOTTY` | misc_fops 被改成假表，但 fake_fops 页内容坏 | poison → **必须重启**，不能重试 |

### 8.3 ★ 设备疲劳：连续几十次 panic 后一切成功率都会掉
- **现象**：同样代码，凌晨 2 点能稳定走到 hvc3，凌晨 6 点连 slide 阶段都崩（`oops:_fatal_exception`）。
- **对策**：每轮测试之间**冷却 10~15 分钟**（实测 50°C → 34°C 后恢复正常）；连续失败 3 轮就停手冷却。
- **坑**：loadavg 40+ 是华为设备常态（大量 D 状态线程），**不是我们的锅**。

### 8.4 每次 boot 全变量都变
- boot_id（ashmem 节点名）、slide、sid（shell/init）、`misc_fops` 运行时地址全部每次 boot 不同。
- **对策**：脚本里**不要硬编码任何一个**，全部从当轮日志抓。

### 8.5 reboot 后 adb 必须 kill-server 重连
```powershell
adb kill-server; sleep 5; adb devices
# 再等 getprop sys.boot_completed == 1
```

### 8.6 panic 的 reason 分类会误导
- 见过：`kernel_panic,bug` / `kernel_panic,init` / `kernel_panic,null` / `kernel_panic,oops:_fatal_exception` / `reboot,abnormal` / `reboot,shell`
- **同一根因可以产生不同 reason**，**不要拿 reason 当根因判断依据**。

---

## 9. 方法论（这轮真正起作用的东西）

### 9.1 决定性的三步定位法
1. **二分隔离**：用环境变量逐层剥（`SVC_PERM_ONLY` / `SVC_PERM=0` / `SKIP_CGROUP` / `SKIP_HU` / `RELAY_PAUSE` / `NO_KEEPER` / `KSU_LOAD`）。
   - `SVC_PERM=0 + SKIP_CGROUP=1` 完整成功 → **fk3/relay 本身没问题，问题在 hvc3**
   - `SVC_PERM_ONLY`（无 fk3）稳定 → **hvc3 代码本身没问题，问题在"fk3 之后"**
2. **加节点日志**：每个可疑步骤前后 `pr_info` + `fsync(1)`，让"崩在哪一步"一目了然
   （`[S1]..[S6]`、`[P1]..[P4]`、`[K1]/[K2]`、`relay: [A]/[B]/[C]/[D]`）
3. **静态反汇编定案**：所有"HVC/校验/常量"类问题，objdump 出来看指令，比猜 100 次快
   - `hkip_init_task` 的 `brk #0x800`
   - `get_selinux_enforcing` 的 `mov w0,#1; ret`
   - `hkip_check_xid_root` 的 `printk + brk`

### 9.2 "随机崩溃"的判据表
| 现象 | 大概率根因 | 验证方法 |
|---|---|---|
| 崩点在多个不相关位置随机漂移 | **确定性的布局/指针错误**（不是并发） | 找"所有崩点共同依赖"的结构 |
| 只有某个功能模块存在时崩（relay/hvc3） | 该模块引入的新对象布局错 | 该模块单独跑（perm-only） |
| 时间越久越容易崩 | 概率性残留/异步使用 | 缩短窗口 or 直接修根因 |
| 一动就崩、一停就稳 | 写操作本身的目标非法 | 反汇编/静态核对目标类型 |

### 9.3 假象清单（这轮被自己骗过的地方）
- ❌ "redirect live 打印了 = permissive 生效了 = 一切正常" → 其实只验证了写成功
- ❌ "scratch 选到 .bss 了 = 安全" → 可能是"未初始化的活对象"
- ❌ "编译 BUILD OK = 产物是新的" → 要看时间戳
- ❌ "PROBE SET_NAME=0/0 = 一切好" → 只说明 f_op 没被劫持，不代表写原语正常
- ❌ "kernel_panic,init = init 进程问题" → 只是 panic 上下文标签
- ❌ "sig_enforce 未清 0 提示 = 加载失败原因" → 实际是 SELinux module_load 拒
- ❌ "两次同样崩在 keeper: [K1] before fork = keeper 的 fork 有问题" → 其实任何 fork 都崩（fake policy 语义坏）

---

## 10. 最终稳定流程（可复现）

```bash
# 0) 前置：每轮 boot 后重来，设备冷却过
adb reboot && sleep 20
adb kill-server && sleep 5 && adb devices      # 等 sys.boot_completed=1

adb shell 'rm -f /data/local/tmp/.cve_miscfops_poison /data/local/tmp/exp.log'
adb push cve-2026-43499   /data/local/tmp/cve.so
adb push load_ko_lio      /data/local/tmp/load_ko_lio
adb push kernelsu_lio.ko  /data/local/tmp/kernelsu_lio.ko
adb push hu               /data/local/tmp/hu
adb shell chmod 755 /data/local/tmp/load_ko_lio /data/local/tmp/hu

# 1) 提权（fk3 + hvc3 permissive）
adb shell 'LD_PRELOAD=/data/local/tmp/cve.so EXP_LOG=1 \
  ROOTSVC=1 SVC_SID=73 SVC_FINAL_INIT=1 SVC_CTX_NAME=off EXPLOIT_ATTEMPTS=8 \
  SVC_PERM=1 SKIP_CGROUP=1 SKIP_HU=1 NO_KEEPER=1 /system/bin/true 2>&1'
# 期望：hvc3: redirect live -> pipe physrw root=1 -> exploit completed（设备稳定）

# 2) root shell 验证
adb shell '/data/local/tmp/hu -c id'
# uid=0(root) gid=0(root) ...

# 3) KSU 加载（slide 从 1) 的日志抓）
adb shell '/data/local/tmp/hu -c "/data/local/tmp/load_ko_lio /data/local/tmp/kernelsu_lio.ko 0x<slide>"'
# [+] module loaded OK ; /proc/modules 出现 kernelsu ; initstate=live
```

**关键环境变量一览**

| 变量 | 作用 | 稳定路径取值 |
|---|---|---|
| `ROOTSVC` | 走 rootsvc（tsec/gid0/hvc3/relay） | `1` |
| `SVC_SID` | 覆盖 svc sid（App 传 73=init） | `73` 或不传（用扫描的 shell sid） |
| `SVC_FINAL_INIT` | 最终保持 sid、worker 自任 relay（不 fork） | `1` |
| `SVC_PERM` | 是否做 hvc3 permissive | `1`（0 = 只提权不 permissive） |
| `SKIP_CGROUP` | 跳过 cgroup 逃逸（会崩） | `1` |
| `SKIP_HU` | 跳过 hu 文件部署（enforcing 下必失败） | `1` |
| `NO_KEEPER` | 跳过 stability keeper fork | `1` |
| `KSU_LOAD` | exploit 内嵌 KSU 加载（system 路径，会崩） | 不传 |
| `HKIP_BITS` | 写 hkip 位图（写崩） | 不传 |
| `HKIP_SAFEFORK` | fork 前降权（备用方案） | 不传 |
| `RELAY_PAUSE` | hvc3 期间让 worker 静止（诊断用） | 不传 |
| `PSTORE_DUMP` | redirect 后 dump pstore | 调试时传 `1` |

---

## 11. 遗留 / 待查

| 项 | 状态 | 备注 |
|---|---|---|
| `cgroup_escape_self` 写 `cgroup.procs` 为何崩 | 未查清 | 已绕过（SKIP_CGROUP），可能影响 relay 抗 adbd 清理 |
| hvc3 后 `SVC_CTX_NAME=on`（自定义 context 显示） | 未启用 | 稳定路径用 off |
| Hagisk App 端到端（libhu.so + suu daemon） | 待做 | APK 已下载，hu socket 已验证可用 |
| KSU 管理器连接（ioctl 接口） | 待做 | 需 KernelSU 管理器 APK 验证 |
| 每次 boot 需重跑 | 待做 | 可做开机自启/持久化 |
| KSU 模块与 Hagisk 共存策略 | 待定 | 两套 root 体系 |

---

## 附：本轮修复清单（按因果顺序，方便回看 diff）

1. `ASHMEM_NAME_PREFIX_LEN` 11 → **0**；`configfs_read_once/write_once` 显式写 count
2. `init_ashmem_path` → 按 `rdev(10,117)` 扫 /dev
3. sidtab scan 加 16MB 块尾截断
4. `svc_sid` 810 → **scan 出来的 shell sid**
5. cred 布局按 **atomic_t(4B) usage** 重算（target.h）
6. `sig_enforce` 用 nm 权威值 `0x03834858`
7. fake policy 布局：`fake+0 = 真 sidtab`、`fake+8 = pdb+8`
8. **`redirect 写 fake（不是 fake+8）`** ← 终极
9. AVC/audit **pre-flush 移到 redirect 之前**
10. `scr_prefer` 禁用（WLZ 偏移）→ 再彻底禁用 .bss → 用 payload 页
11. `fake = page_base + 0x2500`（被 payload hold 的页内）
12. HKIP：fork 前 `setresuid(0,0,0)` enroll；`hkip_safe_fork` 备用
13. relay 主循环 `poll(500ms)`
14. `arm` 前读回校验 5 字段
15. `usleep` → `sched_yield`
16. 移除 oracle 诊断调用
17. KSU：`ksu_syms.h` 换 205 表 + 重编 `load_ko_lio`
