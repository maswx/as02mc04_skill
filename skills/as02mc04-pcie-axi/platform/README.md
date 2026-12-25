# KU3P PCIe 在线加载平台

适用于 AS02MC04 的 `xcku3p-ffvb676-2-e`。先按[快速开始](quickstart.md)创建工作区。以下命令在工作区根目录执行。
本平台在完整初始镜像中固定 PCIe 硬核、GTY、XDMA、AXI4-Lite 寄存器、ICAPE3 和时钟复位，
将一个 `user_top` 实例划成可重配置分区。初始用户模块是 ADD。主机可以用同一个
BAR0 映射加载 XOR，再换回 ADD。每次替换都会重置用户状态。

```text
Linux x86 主机 ── PCIe ── XDMA BAR0 ── shell_regs ── 寄存器接口 ── slot (user_top)
                                           │                         │
                                           └─ icap_port ── ICAPE3 ── 局部配置
```

这里使用 DFX 和 BAR0 数据寄存器。无需 VMware 透传 MCAP，也无需安装 XDMA 驱动。
初始镜像 `boot.bit` 包含完整静态区、masw PCI VPD 与 ADD，可下载到 SRAM。
配套的 `golden.mcs` 用于[单片 SPIx4 Flash 启动](golden.md)。本版未启用 Tandem Stage 1。
在线加载仅操作局部镜像，不需要 PCIe remove/rescan、JTAG 或主机重启。

构建前先看[Vivado DFX 逐步流程](dfx-flow.md)。初次构建静态平台、复用静态检查点实现新模块、打包与兼容性检查分别可用
`python3 lab.py guide dfx-base`、`python3 lab.py guide dfx-rm`、`python3 lab.py guide dfx-check` 查看。

## 使用随包平台

工作区已包含配套文件，不需要另找 DFX 包或重建静态区。用 `python3 lab.py verify` 核对哈希、
平台 ID 及完整镜像。初次部署选择下方的 JTAG 流程，板上已有匹配平台时直接使用
[用户 IP 验证流程](quickstart.md)。板卡持久启动流程见[golden 与 Flash](golden.md)。

| 相对于 build/dfx 的产物 | 用途 |
|---|---|
| `add/boot.bit` | 完整镜像，用于 JTAG SRAM 下载或故障恢复 |
| `add/golden.mcs` | 同一镜像的 SPIx4 启动文件，从 Flash 字节地址 0 开始 |
| `base.dcp` | 已布线的完整基线，供 pr_verify 比较 |
| `locked.dcp` | 移除用户逻辑并锁定静态布线后的检查点 |
| `platform.json`、`shell.id` | 记录静态检查点的 SHA-256 及本次平台 ID |
| `add/add.json`、`add/add.bin` | 基线生成的 ADD 局部镜像 |
| `xor/xor.json`、`xor/xor.bin` | 经兼容性检查的替换镜像 |
| `sub/sub.json`、`sub/sub.bin` | 减法模块的局部镜像和清单 |
| `mul/mul.json`、`mul/mul.bin` | 流水乘法器模板的局部镜像和清单 |

预编译包提供[验证摘要](golden-validation.md)。新构建的时序、DRC、布线及资源报告
位于构建目录或对应的模块子目录。完整镜像使用压缩和全局 CRC，局部镜像不压缩且使用逐帧 CRC。

## 首次加载完整镜像

1. 核对 `lspci -nn`、`lsusb`、FT232H 序列号和 Vivado 中的 `xcku3p_0`。
   确认完整镜像、检查报告、JTAG 线缆和恢复方式都可用，停止使用目标设备的进程。
2. 仅在已授权的专用板卡上执行下面的命令。保留快照供恢复，确认设备未绑定驱动。

```bash
printf 'FPGA BDF: '
read -r BDF
pci=examples/pcie_axi/host/pci_device.py
snapshot=build/dfx/before.json
python3 "$pci" inspect --bdf "$BDF" --snapshot "$snapshot"
sudo python3 "$pci" remove --bdf "$BDF" --snapshot "$snapshot"
```

3. 在当前工作目录启动 `vivado -mode tcl`，在空的硬件会话中执行。若用了其他构建目录，
   先将 Tcl 变量 `BITSTREAM` 设为对应的 `add/boot.bit` 绝对路径。

```tcl
set JTAG_SERIAL {替换为已核实的线缆序列号}
source platform/tcl/boot.tcl
```

4. 检查 `PROGRAMMED=` 和启动成功标志，回到原 Bash 会话重新扫描保存的上游桥。
   下载失败时先用已知可用的完整镜像恢复板卡，再重扫。

```bash
sudo python3 "$pci" rescan --bdf "$BDF" --snapshot "$snapshot"
lspci -nn
```

5. 如 BDF 变化，更新变量。正常枚举 ID 为 `10ee:a004`。若未启用 Memory Space，
   使用 `sudo python3 "$pci" enable --bdf "$BDF" --snapshot "$snapshot"`。
   仅限已核实的 VMware 旧映射 `dabc:1017`，在以下 `dev=(...)` 行后追加
   `dev+=(--allow-legacy-id)`。旧映射仍必须允许内存访问并通过平台签名检查。

## 在线验证

```bash
dev=(--bdf "$BDF")
sudo python3 platform/host/dfx.py status "${dev[@]}"
sudo python3 platform/host/swap_test.py "${dev[@]}" --cycles 2
```

预期初始模块为 `0x41444431`，`link` 和 `icap_available` 为真，且无隔离、忙或错误。
`swap_test.py` 使用同一个打开的 BAR，先检查两对文件和当前平台 ID，再反复切换
ADD → XOR → ADD。每次切换校验模块 ID、32 位运算、配置字数和硬件状态。
独立加载、自检、读写及故障恢复见[主机工具](host/README.md)。

## 接入新的用户逻辑

优先编辑工作区的 `ip/`，也可复制 [ADD](rm/add/user_top.sv) 到独立目录。保持顶层模块名和[接口](rtl/user_stub.sv)。
为模块分配新的只读 ID，修改实现和对应的软件测试。仅编译新模块时可以单独保留
`base.dcp`、`locked.dcp`、`platform.json` 和 `shell.id` 四个文件作为平台输入。
使用与基础平台相同版本的 Vivado。以下示例可直接用随包附带的 SUB 源码验证此流程。
内置模块名已占用，重编示例使用新名称 `sub_v2`。

```bash
python3 platform/build.py module sub_v2 0x53554231 platform/rm/sub
sudo python3 platform/host/dfx.py load "${dev[@]}" --manifest build/dfx/sub_v2/sub_v2.json
sudo python3 platform/host/dfx.py selftest "${dev[@]}"
```

命令读取给定目录顶层的 `.sv` 和 `.v`，按文件名排序，采用 SystemVerilog 解析。
每个新输出目录使用不同名字。附加的 IP、跨时钟域、外部引脚及动态区自有时钟
不在此接口内。分区固定在 `CLOCKREGION_X2Y2`，实际资源以 Vivado 的 Pblock 报告为准。
本版把 DMA Stream 通道置为空闲，用户接口面向寄存器和小数据量控制。

| 信号 | 相对于 user_top 的方向及含义 |
|---|---|
| `clk`、`resetn` | 输入，250 MHz，上升沿同步低有效复位。隔离期间保持复位 |
| `addr[9:0]` | 输入，用户区内的字节偏移，已减去 0x100 |
| `wr`、`wdata[31:0]`、`wstrb[3:0]` | 输入，单周期写请求，每个字节独立使能 |
| `rd`、`rdata[31:0]` | 输入读脉冲和组合读出值，静态区在读脉冲结束的上升沿采样 |
| `led[6:0]` | 输出，隔离时由静态逻辑强制为 0 |

读写在用户侧按单端口处理。需要多周期计算时应提供启动、状态、结果寄存器，
由软件轮询完成状态。不要把耗时运算串入组合读路径。地址 0 必须返回模块 ID。
外部 AXI4-Lite、独立 AW/W 接收和背压全部由静态逻辑处理。

## BAR0 寄存器

| 偏移 | 属性 | 功能 |
|---|---|---|
| 0x00 | R | 签名 0x44465831 |
| 0x04 | R | bit 0..5 依次为 link、isolated、ICAP AVAIL、单字 busy、done、error |
| 0x08 | R/W | 写 1 隔离并清除计数和历史状态，写 2 请求释放。读 bit 0 返回隔离状态 |
| 0x0c | W | 一次提交一个完整 32 位配置字，硬件握手和背压 |
| 0x10 | R | 已接收的配置字数 |
| 0x14 | R | 250 MHz 自由运行计数器，准备加载时清零，32 位回绕 |
| 0x20..0x2c | R | 平台 ID，低 32 位在前 |
| 0x40..0x8c | R | 只读的 PCI VPD 数据镜像，共 80 字节，尾部两字节为 0xff |
| 0x100 | R | 用户模块 ID，ADD 为 0x41444431，XOR 为 0x584f5231，SUB 为 0x53554231，MUL 为 0x4d554c31 |
| 0x104、0x108 | R/W | 示例的两个操作数 |
| 0x10c | R | 示例的 32 位结果 |
| 0x110..0x4fc | 用户定义 | 扩展寄存器区 |

写入配置期间切断用户读写，复位用户逻辑并屏蔽 LED。静态区继续处理管理事务。
配置端口使用 62.5 MHz 同源分频，主机提交大端配置字，硬件对每字节执行位反转。
传输结束需要新的 PRDONE 上升沿。硬件记录 PRERROR，主机另行检查文件长度和字数。
`busy` 表示一个配置字正跨时钟传输，整次加载的隔离状态由 `isolated` 指示。

参考 AMD [UG909 动态功能交换](https://docs.amd.com/r/en-US/ug909-vivado-partial-reconfiguration)、
[UG570 ICAPE3](https://docs.amd.com/r/en-US/ug570-ultrascale-configuration/ICAPE3)
及[位序说明](https://docs.amd.com/r/en-US/ug570-ultrascale-configuration/Bit-Swapping)。

## 仅在修改静态平台时全量重建

需要 Vivado 2025.2、Kintex UltraScale+ 器件支持、XDMA 4.2、XSim、Python 3.6+ 和 Bash。
新建独立输出目录，不覆盖内置平台。无需安装 board_files 或 ROSS。

```bash
bash platform/sim/run.sh
python3 platform/host/test_dfx.py
python3 platform/host/test_golden.py
python3 platform/build.py --out build/new-shell demo
```

`demo` 新建基础平台并独立实现 XOR，每次新建平台都生成不同的 128 位 ID。
检查基线及各替换模块的 `ROUTE_PASS`、时序、布线和 DRC，替换模块还须有 `PR_VERIFY_PASS`。
若更换静态 RTL、XDMA、分区位置或分区接口，需要重新编译全部局部镜像。
新版本应成套使用 `build/new-shell` 的文件。JTAG 加载前设置 Tcl 变量
`set BITSTREAM [file normalize build/new-shell/add/boot.bit]`，主机侧使用
`platform/host/swap_test.py --root build/new-shell` 加上设备参数。
新模块使用 `platform/build.py --out build/new-shell module` 和相应清单加载。
`lab.py` 固定校验随包版本，只用于原始 golden 平台。

## 复制和维护

内置文件清单与 `lab.py` 的校验值对应同一版本。校验和可以发现损坏，不能代替可信来源。
DCP 为 Vivado 生成的原件，内部保留生成环境的绝对路径和主机名。独立构建已验证无需访问原工程。
分发时保留项目和板卡文件的许可证，另行留意 AMD 工具及 IP 的许可条件。切勿把原板 Flash
备份和硬件连接日志放进发布目录。
