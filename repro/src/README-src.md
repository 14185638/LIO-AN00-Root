# src/ -- 可复用的源码

这些是**独立、可读、可直接改**的源码（相比 exploit 本体只有几百行，便于二次开发）。

| 文件 | 行数 | 作用 | 编译方式 |
|---|---|---|---|
| `hu.c` | ~520 | **root 客户端**：连 abstract socket `wlz_hu_v3`，支持 `-c` / `-f` / `-t` / 多参数拼接 / stdin 逐行 | 见下 |
| `load_ko_lio.c` | ~260 | **KSU 模块加载器**：ELF 解析 + UND 符号改 SHN_ABS(+slide) + 清 `__versions` + `init_module(flags=0)` | 见下 |
| `build_all.bat` | — | exploit 三件套的构建脚本（exp64 / hu / preload） | `build_all.bat` |

## 编译 hu（独立，不依赖 exploit 工程）

```bash
# Windows（NDK r29）
"E:\android-ndk-r29\toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe" \
  --target=aarch64-linux-android31 -static -O2 -o hu hu.c

# Linux / macOS（任意 aarch64 android clang 均可）
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang \
  --target=aarch64-linux-android31 -static -O2 -o hu hu.c
```

> 新版 NDK 里 **没有** `aarch64-linux-android31-clang` wrapper，直接用 `clang --target=`。

## 编译 load_ko_lio

它依赖符号表头文件 `ksu_syms.h`（必须用 **205 符号**那份，即 `../14_ksu_load/ksu_syms_lio.h`）：

```bash
cp ../14_ksu_load/ksu_syms_lio.h ./ksu_syms.h
clang --target=aarch64-linux-android31 -static -O2 -o load_ko_lio load_ko_lio.c
```

## hu.c 的结构（想改成别的语言/加功能时看这里）

```
connect_abstract_sock()   -> socket(AF_UNIX) + connect("\0wlz_hu_v3")
run_socket_cmd(fd, cmd)   -> 发 ['C'][u32 len][cmd] + shutdown(WR)，然后读到 EOF
run_socket_tty(fd)        -> 发 ['T'][u16 rows][u16 cols]，等 'R'，然后双向转发
run_file_cmd/cmd_file     -> socket 不可用时的文件 IPC 兜底(/dev/.hagisk_dev/su.cmd 等)
main()                    -> -c / -f / -t / 无参(pty) / 无参+非tty(stdin 逐行) / 多参数拼接
```

协议细节见 `../HU_PROTOCOL.md`（含 Python / Node 最小客户端）。
