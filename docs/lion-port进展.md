# lion-port 进展（2026-11-29 00:50）

## 本轮新增突破

### 1. sidtab 扫描 panic 修复 ★
**根因**：`scan_sidtab` 每个 leaf 读 4096 字节，但 configfs 原语以 16MB 为块粒度
（`page = va & ~0xffffff`，`pos = va & 0xffffff`）。当 `pos + 4096 > 16MB` 时
`copy_to_user` 读到块外未映射页 → oops。

**修复**：读前把长度截断到块尾 `min(4096, 0x1000000 - pos)`。

**证据**（修复后）：49 个 leaf 全部 `read=4096 errno=0`，随后
`rootsvc: sidtab scan: shell=1921 shell_exec=1078 block=515 data_root=68 data=835 tmpfs=28 sys=60 vendor=67`
`rootsvc: service sid=810 installed (uid=0, relay+worker)`

### 2. configfs 任意读写稳定化
- `init_ashmem_path` 改为按 **(10,117)** 设备号扫描 `/dev`（不再依赖 /dev/ashmem 存在）
- 加 ioctl 探针（SET_NAME/GET_NAME）区分「未劫持」与「劫持但表坏」

### 3. 完整链路状态

| 环节 | 状态 |
|---|---|
| KASLR 泄漏 | ✅ |
| exp64 stamp/trigger | ✅ |
| ashmem 路径解析 | ✅ `path=/dev/ashmem<boot_id>` |
| configfs write/read | ✅ `ret=35` |
| fake_fops 表 | ✅ `repair llseek ok=1` |
| 内核读 ADB_VERIFY | ✅ `comm="swapper/0"`, `cred==init_cred` |
| boot_id 读/写/还原 | ✅ |
| fk3 cred_jar 劫持 | ✅ `swap=8 unshare=0` |
| worker uid=0 | ✅ `worker go uid=0 gid=2000` |
| hvc3 scratch | ✅ `scratch=...a000` |
| tsec 伪造 | ✅ `tsec=...b40 immortal_usage=0x40000000` |
| sidtab 扫描 | ✅ **49 leaf 全成功** |
| service sid 安装 | ✅ `sid=810 installed` |
| cred_jar recommit (r1/r2) | ❌ panic |
| hvc3 permissive | ❌ 未到 |

## 当前阻塞：cred_jar recommit

`rootsvc: arm=1 real_jar=... orig_sec=...` 之后 panic（worker 的 r1 `setresuid`）。
worker r1 会 `prepare_creds()` → `kmem_cache_alloc(cred_jar=fake_cache)`。

### 已核对的伪造 cache 布局（应正确）
从 vmlinux 反汇编 `kmem_cache_alloc @ 0x1042f124`：
```
ldr w24, [x0, #28]   ; s->object_size @ 0x1c  （我们写 0xa8 ✓）
```
`gid0_arm_fake_jar` 写：
```
fcache+0x00 = fcpu - __per_cpu_offset[cpu]   ; cpu_slab
fcache+0x1c = 0xa8                           ; object_size
fcpu+0x00  = fobj                            ; freelist
fcpu+0x10  = fcpu                            ; page
fobj+0x00  = bswap64(fobj)                   ; freelist 混淆 (random=0)
```
与 5.10 `struct kmem_cache` / `kmem_cache_cpu` 布局一致。

### 下一步排查方向
1. `CONFIG_SLAB_FREELIST_HARDENED` 的 `s->random` 偏移是否真为 0（我们全 0 memset）
2. `s->offset`（freepointer offset）—— 若不为 0，`bswap(fobj)` 的 ptr_addr 应改
3. `kmem_cache_cpu.tid` 的 cmpxchg_double 前置值
4. 用 pstore（需 root）或 worker 侧 `gid0_dbg` 落盘日志定位确切指令

## 关键教训
- **slab 对象不能直接 configfs 读写**（HARDENED_USERCOPY）→ 必须 fk3
- configfs 原语有 **16MB 块边界**限制，任何 >4KB 的读都要截断

## 文件
- `lion-port/logs/` — 所有运行日志
- `lion-port/src/ashmem_selftest.c` — ashmem ioctl 自检
