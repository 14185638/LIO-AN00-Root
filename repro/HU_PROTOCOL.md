# hu 协议说明（想自己写客户端时看）

`hu` 是一个**极薄的客户端**，它只做一件事：把命令丢给 kernel 里常驻的 relay，
拿回输出。真正的 root 能力在 relay 进程里（它持有 uid=0 的 cred）。

所以：**只要能连上那个 abstract unix socket，任何语言都能写出等价客户端。**

---

## 1. 服务端

| 项 | 值 |
|---|---|
| socket 类型 | `AF_UNIX` + `SOCK_STREAM`，**abstract namespace**（无文件节点） |
| socket 名 | `wlz_hu_v3` |
| 监听进程 | relay（exploit 的 worker，`/proc/<pid>/comm` 类似 `cve-2026-43499`） |
| 权限 | 任何能连 unix socket 的进程都可连（不靠文件权限） |
| 每连接 | 服务端 `fork` 一个子进程处理（子进程是 uid=0） |

> 注意：socket 名里的 `wlz_` 是历史前缀（移植自 WLZ-AN00），LIO 上仍是这个名字。

---

## 2. 协议

### 2.1 命令模式（`C`）—— 最常用

```
client                          server (relay, root)
  |                                   |
  |--- 5 bytes header -------------->|
  |     [0]     = 'C'                 |
  |     [1..4]  = uint32 LE  len      |
  |--- cmd bytes (len) ------------->|
  |--- shutdown(SHUT_WR) ----------->|   (告诉服务端"命令发完了")
  |                                   |--- fork; /system/bin/sh -c "<cmd>"
  |<---- stdout/stderr bytes ---------|
  |<---- ... (直到服务端 close) -----|
  |                                   |
```

- 输出是**原样字节流**（stdout 和 stderr 合并，服务端把两者都 dup 到同一个 pipe）。
- 读完返回 EOF 即结束。
- **没有 exit code**：协议里不带退出码，`hu` 客户端固定返回 0。需要判成功失败时，
  让命令自己打标记，例如 `cmd; echo RC=$?`。

### 2.2 PTY 模式（`T`）—— 交互式 root shell

```
client                                  server
  |--- 5 bytes header ------------------>|
  |     [0]    = 'T'                     |
  |     [1..2] = uint16 LE rows          |
  |     [3..4] = uint16 LE cols          |
  |<--- 1 byte 'R' (ready) --------------|
  |<========== raw bytes 双向 ==========>|   (服务端 fork 一个 /system/bin/sh -i 挂 pty)
```

- 服务端会 `fork` + `setsid` + `TIOCSCTTY`，跑 `/system/bin/sh -i`。
- 之后就是透明的字节转发（客户端本地负责把终端设成 raw）。

### 2.3 服务端先尝试的内建命令

极少量的命令**不走 shell**，由 relay 直接处理（省一次 fork），例如 `id`、`attr`、`ctx`
之类；其余一律 `/system/bin/sh -c`。对客户端完全透明。

---

## 3. 最小客户端示例

### 3.1 Python（3 行核心）

```python
import socket, struct

SOCK_NAME = "wlz_hu_v3"

def hu(cmd: str, timeout: float = 60.0) -> bytes:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect("\0" + SOCK_NAME)          # 注意：abstract namespace 前置 \0
    data = cmd.encode()
    s.sendall(b"C" + struct.pack("<I", len(data)) + data)
    s.shutdown(socket.SHUT_WR)
    out = b""
    while True:
        b = s.recv(65536)
        if not b:
            break
        out += b
    s.close()
    return out

if __name__ == "__main__":
    print(hu("id").decode(errors="replace"))
```

### 3.2 Node.js

```js
const net = require("net");

function hu(cmd, timeoutMs = 60000) {
  return new Promise((resolve, reject) => {
    const s = net.connect({ path: "\\0wlz_hu_v3" });   // abstract namespace
    const chunks = [];
    const timer = setTimeout(() => { s.destroy(); reject(new Error("timeout")); }, timeoutMs);
    s.on("connect", () => {
      const body = Buffer.from(cmd, "utf8");
      const hdr = Buffer.alloc(5);
      hdr[0] = 0x43;                       // 'C'
      hdr.writeUInt32LE(body.length, 1);
      s.write(hdr);
      s.write(body);
      s.end();                             // 等价 shutdown(SHUT_WR)
    });
    s.on("data", (c) => chunks.push(c));
    s.on("end", () => { clearTimeout(timer); resolve(Buffer.concat(chunks)); });
    s.on("error", (e) => { clearTimeout(timer); reject(e); });
  });
}

hu("id").then((b) => console.log(b.toString()));
```

---

## 4. 完全不需要协议的兜底：文件通道

relay 同时保留了一套**文件 IPC**（当 socket 不可用时）：

| 文件 | 方向 | 用途 |
|---|---|---|
| `/dev/.hagisk_dev/su.cmd` | 写入 | 每行一条命令 |
| `/dev/.hagisk_dev/su.out` | 读出 | 对应输出 |
| `/dev/.hagisk_dev/hu.in` / `hu.out` / `hu.ctl` / `hu.win` / `hu.exit` | 双向 | PTY 交互通道 |

但这条路径需要 `/dev/.hagisk_dev` **目录存在**，而 enforcing 下 relay 建不出来，
所以实际稳定路径用 **socket** 就够了（`SKIP_HU=1` 不部署文件也不影响）。

---

## 5. 自己写客户端时的坑

1. **abstract namespace 的 `\0` 前缀**：Python 是 `"\0" + name`，Node 是 `"\\0" + name`（JS 字符串里是 `\0`）。
   漏了这个会 connect 失败/连到错误的 socket。
2. **必须 shutdown(SHUT_WR)**（或 Node 的 `end()`），否则服务端读命令会一直等。
3. **协议没有 exit code**，需要判结果就让命令自己打标记。
4. **服务端每连接 fork 一次**：高频调用（比如每秒几十次）会堆进程；批量任务请用 `-f` / 一次脚本。
5. **输出上限**：服务端用 pipe 回传，没有硬上限，但超大输出（几十 MB）会变慢；
   大文件请写到 `/data/local/tmp` 再用 `adb pull` 拿。
6. **relay 死了就没有 root 通道**：任何连接都会 `ECONNREFUSED`；重跑 `01_exploit`。

---

## 6. hu 客户端自己的用法速查

```bash
hu -c "id"                 # 单条命令
hu -f /data/local/tmp/s.sh  # 执行脚本文件全部内容（多行也没问题）
hu id                       # 等价 -c "id"（多个参数会拼成一条命令）
hu grep Cap /proc/self/status
hu -t                       # 强制交互 pty shell
hu                          # 交互 shell（stdin 是 tty 时）
echo id | hu                # stdin 非 tty：逐行执行
```
