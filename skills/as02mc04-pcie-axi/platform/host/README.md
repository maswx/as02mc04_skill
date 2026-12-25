# Linux 主机工具

在[初始化后的工作区](../quickstart.md)根目录执行。使用 Linux x86 小端主机、Python 3.6+ 和 PCI sysfs。
检查实际 BDF、BAR0、驱动占用情况及 PCI 命令寄存器的 Memory Space Enable 位。
加载前停止所有其他 BAR 访问。本工具使用同一 BDF 的进程锁，只协调本工具的实例。

```bash
printf 'FPGA BDF: '
read -r BDF
dev=(--bdf "$BDF")
tool=platform/host/dfx.py
sudo python3 "$tool" status "${dev[@]}"
sudo python3 "$tool" vpd "${dev[@]}"
sudo python3 "$tool" load "${dev[@]}" --manifest build/dfx/xor/xor.json --timeout 30
sudo python3 "$tool" selftest "${dev[@]}"
sudo python3 "$tool" write "${dev[@]}" 0x104 7
sudo python3 "$tool" write "${dev[@]}" 0x108 3
sudo python3 "$tool" read "${dev[@]}" 0x10c
sudo python3 "$tool" load "${dev[@]}" --manifest build/dfx/add/add.json --timeout 30
```

正常 ID 为 `10ee:a004`。仅限已核实的旧 VMware 映射 `dabc:1017`，在首次调用
工具前执行 `dev+=(--allow-legacy-id)`。两种路径都校验平台签名。只接受
`0x100..0x4fc` 的对齐用户地址，`0x100` 为只读模块 ID。自检临时修改两个操作数
并在结束时恢复。示例使用 7 和 3，ADD 得 10，XOR 得 4。

带 masw VPD 的平台可使用 `vpd` 读取 BAR0 镜像、`vpd --native` 读取 Linux
PCI VPD 节点。若虚拟机隐藏能力链，可按[配置空间读取说明](../golden.md)使用
`vpd --direct`。该操作会向 VPD 地址寄存器提交读请求。

## 镜像约定

`platform/build.py` 自动生成同目录的局部二进制和版本 1 JSON 清单。初始 ADD
来自平台本身，替换模块还须通过与基线的 `pr_verify -full_check`。清单包括
128 位平台 ID、32 位模块 ID、来源、文件名、字节数和 SHA-256。只使用可信构建目录
生成的一对文件。校验和用于发现文件损坏，无法鉴别恶意镜像。保持配置文件和工具
不受非受信用户改写，尤其不要用 root 加载来历不明的文件。

只接受原始局部 `.bin`，大小上限 8 MiB，4 字节对齐，前 4 KiB 有按字对齐的
`AA995566`。主机以大端解释每个配置字，按 32 位提交到 BAR0，硬件反转每个
字节内的位。每 256 字检查一次状态。完成需检查新 PRDONE、无错误、无待提交字、
计数和模块 ID。程序超时无法打断阻塞的内核 MMIO，RTL 对等待 ICAP 就绪另设 128 周期上限。

## 故障处理

发现清单、散列或平台不匹配时不会发起配置。流式传输中断时保留隔离和诊断状态。
释放后 ID 错误时，程序会再次请求隔离。用 `status` 检查实际状态。
若出现 PRERROR、传输中断或超时，应停止业务，记录状态，用匹配的完整 `boot.bit`
恢复平台。工具不自动重试，不重置设备或重扫 PCIe。
