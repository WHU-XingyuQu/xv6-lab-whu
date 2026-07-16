# xv6 的裁剪与拼接交付文档

## 1. 交付目标

本次交付完成《操作系统课程设计》任务书第三部分“xv6 的裁剪与拼接”的最终阶段效果：系统可以启动到命令行界面，支持通过精简 `sh` 执行用户程序，并保留测试所需的进程、系统调用、用户堆、磁盘块读写、日志层、inode 层和 `exec()` 能力。

最终启动后，虚拟磁盘根目录包含：

- `README`
- `init`
- `sh`
- `test`
- `execchild1`
- `execchild2`

其中 `test` 会通过 `exec()` 启动 `execchild1` 和 `execchild2`，覆盖磁盘块读写、用户堆分配、进程调度、`sleep()`、`kill()`、`wait()` 等功能。由于没有实现普通应用的文件打开读写能力，所以不提供 `ls/cat/grep` 等完整 xv6 用户程序；验收时可以直接输入 `test` 或 `execchild2`。

## 2. 当前仓库的版本适配说明

任务书中的文字基于较早版本 xv6，当前工作区使用的是较新的 xv6-riscv 代码。为保证实现正确并能在本仓库中运行，做了两处必要适配：

1. 首进程启动方式不同。
   任务书描述的是把 `initcode[]` 编译进 `proc.c`，由 `initcode` 再 `exec("init")`。当前仓库没有传统 `initcode[]` 路线，而是在 `proc.c:forkret()` 中首次进入进程上下文后直接执行 `kexec("/init", ...)`。这与任务书“启动 init，再启动 sh”的效果一致，并且符合当前 xv6 代码结构。

2. README 数据块号不同。
   任务书旧布局中 README 首块写作 47。当前 `mkfs.c` 使用 `nlog = LOGBLOCKS + 1`，把 log header 也计入日志区，因此元数据块数量为 47，47 号块是根目录数据块，README 的首个数据块是 48。`sys_write(fd == 3)` 的块测试因此读取 48 号块。验证时能看到 README 正文，而不是目录项二进制内容。

## 3. 最终代码变更总览

### Makefile

文件：`Makefile`

主要修改：

- `UPROGS` 裁剪为最终阶段需要的用户程序：
  `init`、`sh`、`test`、`execchild1`、`execchild2`。
- `fs.img` 只打包上述程序和 `README`。
- `clean` 增强为删除所有 `user/_*`，避免旧版完整 xv6 的 `_cat/_ls/_grep` 等残留二进制混入工作区。

### 用户程序

文件：

- `user/init.c`
- `user/sh.c`
- `user/test.c`
- `user/execchild1.c`
- `user/execchild2.c`
- `user/user.h`
- `user/usys.pl`
- `user/ulib.c`

主要修改：

- `init.c` 删除原 xv6 中打开 `/console`、`dup()` 标准输入输出的逻辑。因为本设计中控制台不再通过文件系统挂载，`read()` 和 `write()` 直接对接控制台。
- `sh.c` 使用老师给出的精简 shell：保留普通命令和 `cd`，禁用重定向、管道、列表、后台命令和括号命令。
- `test.c` 来自第 8 阶段老师提供的 `initcode.c`，改为普通用户程序，末尾不再死循环，而是 `exit(0)`。
- `execchild1.c` 执行 `write(3, 0, 0)`，触发内核中的磁盘块测试，之后死循环，等待 `test` 中第三个子进程 `kill()`。
- `execchild2.c` 执行用户堆 `malloc/free` 测试，间接测试 `sbrk()`。
- `user/usys.pl` 只生成最终需要的系统调用桩：`fork/exit/wait/read/write/kill/exec/chdir/getpid/sbrk/sleep/uptime`。
- `user/ulib.c` 删除依赖 `open/fstat/close` 的 `stat()`，删除当前仓库前序实验中的 lazy sbrk 包装，使用户库与最终裁剪版系统调用集合一致。

### 系统调用

文件：

- `kernel/syscall.h`
- `kernel/syscall.c`
- `kernel/sysproc.c`
- `kernel/sysfile.c`

主要修改：

- 系统调用表只保留最终阶段需要的系统调用。
- `sys_sbrk()` 恢复为任务书所需的一参数版本，调用 `growproc(n)` 实际分配或释放用户页。
- `sys_sleep()` 对接内核 ticks，进程在 `ticks` 上睡眠并由时钟中断唤醒。
- `sys_read()` 不再经过文件描述符表和 `fileread()`，而是直接调用 `consoleread(1, p, n)`。
- `sys_write()` 不再经过 `filewrite()`：
  - `fd < 3` 时调用 `consolewrite(1, p, n)`；
  - `fd == 3` 时执行 `blocktest()`；
  - 其他 fd 返回 0。
- `blocktest()` 读取 super block，打印文件系统元信息；读取 README 首块，打印内容；清除 README 首段之后的数据并写回；再次读取确认写入。

### 控制台

文件：

- `kernel/console.c`
- `kernel/defs.h`

主要修改：

- `consoleinit()` 只初始化控制台锁和 UART，不再设置 `devsw[CONSOLE].read/write`。
- 在 `defs.h` 中声明 `consoleread()` 和 `consolewrite()`，供 `sysfile.c` 直接调用。
- 控制台输入仍由 UART 中断进入 `consoleintr()`，遇到换行后唤醒等待输入的 shell。

## 4. 九个阶段实现说明

### 阶段 1：启动至 S 模式

目标：系统从 RISC-V M 模式启动，完成必要 CSR 设置后进入 S 模式，并能通过 UART 输出启动信息。

关键点：

- `entry.S` 是内核入口，必须在链接结果最前面。
- `start.c` 完成 M 模式下的中断委托、PMP、时钟等基础设置，然后 `mret` 到 S 模式。
- `main.c` 是 S 模式的主入口。
- 最小输出路径使用 `printf.c -> uartputc_sync()`，不依赖完整控制台和文件系统。

验收可讲：

- “第一阶段只证明内核能启动到 S 模式，并能安全输出。此时没有页表、进程、文件系统。”

### 阶段 2：物理内存管理及内核页表

目标：引入页分配器和内核页表，所有 CPU 开启分页后仍能正常运行。

关键点：

- `kalloc.c` 把 `end` 之后的物理内存按页组织成空闲链表。
- `vm.c` 建立内核页表，映射 UART、PLIC、virtio MMIO、内核代码、内核数据和可用物理内存。
- `kvminithart()` 把根页表写入 `satp` 并刷新 TLB。

验收可讲：

- “页表启用后启动信息仍正常输出，说明虚拟地址到物理地址的映射正确。”

### 阶段 3：内核态下的中断处理

目标：支持定时器中断和 UART 外部中断。

关键点：

- `trap.c` 中 `kerneltrap()` 和 `devintr()` 分发中断。
- `plic.c` 初始化外部中断控制器，允许 UART 和 virtio 中断进入 CPU。
- `uartintr()` 处理键盘输入，并交给 `consoleintr()`。
- `clockintr()` 更新 ticks，并唤醒睡眠在 ticks 上的进程。

验收可讲：

- “定时器中断负责进程睡眠和调度时机，UART 中断负责 shell 的键盘输入。”

### 阶段 4：启动首个进程

目标：从只有内核的系统扩展到能进入用户态进程。

关键点：

- `proc.c` 维护进程表、内核栈、trapframe、用户页表。
- `trampoline.S` 完成用户态和内核态之间的切换。
- `swtch.S` 完成内核线程上下文切换。
- 当前仓库使用新版 xv6 路线：`userinit()` 创建首个进程，首次调度到该进程时在 `forkret()` 中执行 `kexec("/init", ...)`。

验收可讲：

- “首进程不是普通从磁盘读出来的应用最开始自己运行，而是内核先构造一个进程上下文，再在进程上下文中 exec init。”

### 阶段 5：系统调用机制和用户堆管理

目标：恢复完整的系统调用分发框架，实现 `sbrk()`，让用户程序能动态扩展堆。

关键点：

- `syscall.c` 通过 `a7` 中的系统调用号索引系统调用表，把返回值写回 `a0`。
- `argint/argaddr/argstr` 从 trapframe 中取参数。
- `sys_sbrk()` 调用 `growproc()`。
- `growproc()` 调用 `uvmalloc()` 或 `uvmdealloc()` 修改用户地址空间。
- 用户态 `malloc/free` 位于 `user/umalloc.c`，不直接管理页表，只在堆不够时调用 `sbrk()`。

验收可讲：

- “内核只管理堆顶边界和页映射，用户库自己管理堆内空闲块。”

### 阶段 6：进程状态与多进程调度

目标：恢复多进程状态、调度器和基础进程系统调用。

关键点：

- `struct proc` 恢复 `state/chan/killed/xstate/parent/ofile/cwd` 等成员。
- `scheduler()` 循环寻找 `RUNNABLE` 进程并通过 `swtch()` 切换。
- `sleep()` 设置进程为 `SLEEPING` 并让出 CPU；`wakeup()` 将匹配 channel 的进程改为 `RUNNABLE`。
- `fork/exit/wait/kill/sleep/uptime/getpid` 在 `sysproc.c` 中实现。
- 时钟中断返回用户态前触发 `yield()`，形成时间片轮转。

验收可讲：

- “`kill()` 不直接杀死正在运行的进程，而是设置 killed 标志，进程再次陷入内核时检查标志并退出。”

### 阶段 7：磁盘盘块读写

目标：接入 virtio 磁盘、缓冲缓存层和 `fs.img`。

关键点：

- `virtio_disk.c` 是 QEMU virtio 块设备驱动。
- `bio.c` 提供 `bread/bwrite/brelse`，用 `struct buf` 做缓存和缓冲。
- `mkfs/mkfs.c` 在宿主机上生成 `fs.img`，不是运行在 xv6 内的程序。
- `sys_write(fd == 3)` 被扩展为块读写测试入口。
- 当前仓库 README 首块为 48，原因见第 2 节版本适配。

验收可讲：

- “`write(3,0,0)` 是测试约定，不是普通文件写。普通 fd 0/1/2 仍然写控制台。”

### 阶段 8：log 层、inode 层与 exec()

目标：在块设备和缓存之上恢复日志事务层、inode 层，并实现 `exec()`。

关键点：

- `log.c` 用 begin/end 事务保证文件系统元数据一致性。
- `fs.c` 实现 inode、目录项、路径查找、`readi/writei` 等。
- `exec.c` 读取 ELF，创建新用户页表，加载程序段，准备用户栈和参数。
- `sys_exec()` 从用户空间取 path 和 argv，调用 `kexec()`。
- `forkret()` 第一次执行时先 `fsinit(ROOTDEV)`，因为文件系统初始化可能睡眠，必须在进程上下文中执行。

验收可讲：

- “`exec()` 不创建新进程，而是把当前进程的用户地址空间替换成新程序。”

### 阶段 9：sh

目标：实现最终交互界面。

关键点：

- `init` 不再打开 `/console`，直接 fork/exec `sh`。
- `sh` 读取控制台输入，解析普通命令，fork 子进程并 exec。
- `cd` 必须由 shell 父进程自己执行，因为子进程改变当前目录不会影响父进程。
- 不支持重定向、管道、后台、列表和括号命令，遇到这些会报“不支持”。
- `read()` 和 `write()` 直接对接控制台，应用程序不具备普通文件打开读写能力。

验收可讲：

- “最终版离完整 xv6 只差普通文件访问系统调用和完整 shell 功能；课程设计故意停在这里，因为再补齐就接近完整 xv6 了。”

## 5. 闭环验证记录

### 构建验证

执行：

```sh
make clean
make fs.img
make kernel/kernel
```

结果：

- `kernel/kernel` 成功生成。
- `fs.img` 成功生成。
- `mkfs` 输出显示虚拟磁盘布局：
  - `nmeta 47`
  - `blocks 1953`
  - `total 2000`
- `fs.img` 中只打包了 `README user/_init user/_sh user/_test user/_execchild1 user/_execchild2`。

### 启动验证

执行：

```sh
make qemu
```

预期现象：

```text
xv6 kernel is booting
hart 1 starting
hart 2 starting
init: starting sh
$
```

说明：

- 多 CPU 启动正常。
- `init` 成功启动。
- `init` 成功 `exec("sh")`。
- shell 能读取键盘输入并打印 `$`。

### 用户堆和 exec 验证

在 shell 中输入：

```text
execchild2
```

预期关键输出：

```text
[pid: ...] sbrk test over! uptime: ...
$
```

说明：

- shell 能 fork/exec 独立程序。
- `execchild2` 的 `malloc/free` 能工作。
- `sbrk()` 能正确扩展用户堆。

### 综合验证

在 shell 中输入：

```text
test
```

预期关键输出包含：

```text
Super Block info:
  magic: 10203040
  size: 2000
  nblocks: 1953
  ninodes: 200
  nlog: 31
  logstart: 2
  inodestart: 33
  bmapstart: 46

README (1KB):
xv6 is a re-implementation ...

README (modified):
xv6 is a re-implementation ...

[pid: ...] sbrk test over! uptime: ...
[pid: ...] sleep test - 1s. uptime: ...
[pid: ...] sleep test - 2s. uptime: ...
[pid: ...] sleep test - 3s. uptime: ...
[pid: ...] wait - pid: ... - exit code: ...
```

说明：

- `execchild1` 通过 `write(3,0,0)` 触发块读写测试。
- super block 信息正确。
- README 首块能读出正文，说明块号适配正确。
- README 修改后再次读取能看到只保留首段，说明 `bwrite()` 生效。
- `execchild2` 覆盖 `sbrk()` 和用户堆。
- 第三个子进程覆盖 `sleep()` 和 `kill()`。
- 父进程覆盖 `wait()` 和子进程退出状态回收。

注意：

- `test` 内部多个子进程并发执行，UART 输出可能交错。例如 README 输出中间可能插入另一个进程的 pid 信息。这是时间片调度和 UART 异步输出导致的，不代表错误。验收时看关键标志是否都出现即可。

### 裁剪结果验证

在 shell 中输入：

```text
ls
```

预期输出：

```text
exec ls failed
$
```

说明：

- `ls` 没有放入 `fs.img`。
- 最终系统不是完整 xv6，而是任务书要求的裁剪版交互系统。

## 6. 验收时建议演示流程

1. 执行 `make clean && make fs.img && make kernel/kernel`，说明能从干净状态构建。
2. 执行 `make qemu`，等待 `$`。
3. 输入 `execchild2`，展示 sbrk/malloc 测试。
4. 输入 `test`，展示 super block、README、sleep/wait/kill 输出。
5. 输入 `ls`，展示 `exec ls failed`，说明未实现完整文件访问和完整用户程序集合。
6. 退出 QEMU：先按 `Ctrl-A`，再按 `x`。

## 7. 常见提问与回答

### Q1：为什么最终还保留 `fs.c/log.c/exec.c`，不是完全去掉文件系统？

因为第 8、9 阶段需要从虚拟磁盘上通过 `exec()` 加载 `init/sh/test/execchild1/execchild2`。`exec()` 需要路径查找、inode 读取、ELF 加载，所以必须保留 log 层和 inode 层。但普通应用的 `open/read/write/close` 文件访问能力被裁掉了。

### Q2：为什么 `read()` 和 `write()` 不走文件描述符表？

任务书第 9 阶段明确要求解除控制台与文件系统的对接。最终路径是：

- `gets()` -> `read()` -> `sys_read()` -> `consoleread()`
- `printf()` -> `write()` -> `sys_write()` -> `consolewrite()`

这样 shell 可以交互，但不需要 `/console` 设备文件，也不需要 `open()`。

### Q3：为什么 `init.c` 删除了打开 console 的代码？

原 xv6 的 `init` 会创建或打开 `/console` 并执行两次 `dup()`，让 0/1/2 号文件描述符指向控制台。本设计中没有通过文件系统挂载控制台，`sys_read/sys_write` 已直接对接控制台，所以这段代码必须删除。

### Q4：为什么 shell 不支持管道和重定向？

管道需要 `pipe/close/dup` 和文件描述符语义；重定向需要 `open/close/dup` 和普通文件读写。本系统没有实现这些用户态文件访问能力，所以精简 shell 只保留普通命令执行和 `cd`。

### Q5：为什么 `cd` 要在 shell 父进程中执行？

当前目录 `cwd` 是进程自己的状态。如果 fork 子进程执行 `chdir()`，改变的是子进程的 `cwd`，父 shell 的目录不会变。因此 `cd` 必须由 shell 进程本身执行。

### Q6：`exec()` 的核心流程是什么？

`sys_exec()` 先从用户空间复制 path 和 argv，再调用 `kexec()`。`kexec()` 查找 inode，读取 ELF header 和 program header，为新程序建立页表，加载程序段，准备用户栈和 argv，最后替换当前进程的页表、大小和 trapframe 中的入口地址。

### Q7：`fork()` 和 `exec()` 有什么区别？

`fork()` 创建一个新进程，复制父进程的用户地址空间和 trapframe；`exec()` 不创建新进程，而是把当前进程替换成另一个程序。shell 的普通命令执行通常是 fork 子进程，然后子进程 exec。

### Q8：`sbrk()` 为什么能支持 `malloc()`？

用户态 `malloc()` 管理堆内的空闲块。堆空间不足时，`malloc()` 调用 `sbrk()` 请求内核把进程大小 `p->sz` 增大，并建立新的页映射。释放时，用户库先在自己的空闲链表中合并块，必要时可以收缩堆。

### Q9：为什么 `write(3,0,0)` 能测试磁盘？

这是课程设计中的约定：`sys_write()` 检查第一个参数 fd，fd 小于 3 表示控制台输出，fd 等于 3 表示执行 `blocktest()`。它不是完整文件写入语义。

### Q10：为什么 README 块号是 48？

当前仓库 `mkfs.c` 生成的布局是：

- 0：boot block
- 1：super block
- 2 到 32：log 区，共 31 块
- 33 到 45：inode 区，共 13 块
- 46：bitmap
- 47：根目录数据块
- 48：README 首块

所以 `blocktest()` 读取 48。

### Q11：为什么 `test` 输出会交错？

`test` 同时运行多个子进程：一个做磁盘块测试，一个做堆测试，一个 sleep 后输出并 kill 第一个。多进程调度和 UART 异步输出会让字符级输出交错。这正好也说明时间片调度在工作。

### Q12：最终系统离完整 xv6 还差什么？

主要差普通应用的文件访问功能和完整 shell 功能。比如 `open/close/dup/pipe/fstat/link/unlink/mkdir/mknod` 没有暴露给用户态，`sh` 也不支持管道、重定向和后台执行。

## 8. 可交付物清单

建议提交：

- 完整源码目录。
- 本文档：`docs/xv6裁剪与拼接交付文档.md`。
- 最终打包文件：`deliverables/xv6-crop-splice-final.tar.gz`。

提交前可再次执行：

```sh
make clean
make fs.img
make kernel/kernel
make qemu
```

进入 shell 后运行：

```text
execchild2
test
ls
```

看到本文第 5 节中的关键输出，即可认为构建和运行闭环通过。
