# AS02MC04 PCIe → AXI4-Lite 基础工程

目标器件为 `xcku3p-ffvb676-2-e`。采用 Vivado 2025.2 的
XDMA 4.2 IP，配置为 PCIe Gen3 x8、100 MHz 参考时钟、250 MHz 用户 AXI 时钟。
PCIe 协议使用芯片内置 `PCIE40E4` 硬核，串行收发使用 GTY；用户 AXI 从设备在 PL 中。

```mermaid
flowchart LR
    H[Linux 主机 BAR0 MMIO] --> P[KU3P PCIe 硬核和 GTY]
    P --> X[XDMA PCIe → AXI4-Lite Master]
    X --> U[axi_lite_regs]
    U --> R[版本 / scratch / LED / 计数器]
    U --> B[4 KiB BRAM]
```

这是寄存器访问样例：CPU 发出 PCIe Memory Read/Write，XDMA 将其转换成
32 位 AXI4-Lite 事务。无需 XDMA 内核驱动。IP 保留一对默认 DMA Stream 通道，
顶层将它们固定为空闲；本样例不测试 DMA，不能用这些通道搬运数据。

## 地址映射

PCIe ID 为 `10ee:a004`。本配置的 BAR0 是 64 KiB、64 位、非预取的 AXI4-Lite
窗口，BAR2 是 XDMA 内部控制窗口。主机工具仅映射 BAR0 前 8 KiB。
BAR0 偏移原样传递到 `m_axil_*addr`，内部 AXI 基地址为零。

| BAR0 字节偏移 | 类型 | 含义 |
|---|---|---|
| `0x0000` | RO | 签名 `0x41303450` |
| `0x0004` | RO | 版本 `0x00010000` |
| `0x0008` | RW | scratch，支持 AXI WSTRB |
| `0x000c` | RW | LED 位 `[6:0]`，电平与管脚一致 |
| `0x0010` | RO | 250 MHz 自由运行计数器，32 位回绕 |
| `0x0014` | RO | bit 0 = PCIe link up |
| `0x0018` | RW | 间接 RAM 字索引 `[9:0]`，范围 0–1023 |
| `0x001c` | RW | 当前索引的 RAM 数据，不自动递增 |
| `0x1000–0x1fff` | RW | 1024 × 32 位 BRAM，支持字节写使能 |

全部访问需 4 字节对齐。未实现地址、不对齐访问及写只读寄存器返回 AXI SLVERR；
不要在主机上通过非法 MMIO 试探地址，以免触发 PCIe 错误。
RAM 不复位，使用前先写；并发读写同一 RAM 地址的数据结果不作约定。
用户逻辑每个方向支持一个在途事务，独立接收 AW/W，背压期间保持响应稳定。

## 构建

以下命令均从含有 `lab.py` 的工作区根目录执行。
需要 Vivado 2025.2、Kintex UltraScale+ 器件支持和 XDMA 4.2。仿真使用 XSim、Python 3.6+
和 GNU Make，主机工具使用 Linux x86 上的 C11 编译器。

从该目录启动 `vivado -mode tcl`，或将 ROSS Vivado MCP 会话的工作目录设为该目录。
在空工程会话中执行以下 Tcl。

```tcl
source examples/pcie_axi/create_project.tcl
```

按顺序逐条执行以下 Tcl。使用 MCP 时，每条命令单独调用 `vivado_execute`。

```tcl
launch_runs synth_1 -jobs 4
wait_on_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
source examples/pcie_axi/check_implementation.tcl
```

耗时调用返回 running 时，用 `vivado_status` 等待结束，再发送下一条 Tcl。
检查脚本应输出 `IMPLEMENTATION_PASS`，完整时序、布线、DRC 和资源报告保存在 `build/reports`。
输出工程为 `build/pcie_axi/pcie_axi.xpr`，bitstream 为
`build/pcie_axi/pcie_axi.runs/impl_1/pcie_axi_top.bit`。
现存同名工程需先关闭并保留/移走构建目录，脚本不会覆盖。
约束来自 `as02mc04/1.0/part0_pins.xml`；本例无需向 Vivado 安装 board_files。

## 仿真与主机工具

在包含 `lab.py` 的目录执行以下命令。

```sh
make -C examples/pcie_axi sim
make -C examples/pcie_axi host
```

仿真使用 PATH 上 Vivado 的 XSim，可通过 `VIVADO_BIN` 指定 Vivado 可执行文件。
成功必须出现 `PASS: AXI-Lite ...`。覆盖 AW/W 任意先后、WSTRB、读写背压、
1024 个 RAM 字、并发、非法地址和复位。该仿真验证用户 AXI 从设备，
PCIe IP 与板级链路需通过上板补充验证。

## 上板

先确认真实 BDF、线缆序列号、芯片型号，检查目标没有绑定驱动。
先用 `lspci -nn` 和 `lsusb` 核对目标。验证环境使用 FT232H `0403:6014`。
以下命令中的 `BDF` 取自当前主机，验证时使用的是 `13:00.0`。
在 Vivado Hardware Manager 中核对线缆序列号和器件，确认 bitstream 文件存在后再移除 endpoint。

1. 使用 `pci_device.py inspect` 保存目标和上游桥信息。
2. bitstream 生成且时序/DRC 通过后，使用 `remove` 移除该 endpoint。
3. 通过 Vivado Hardware Manager/JTAG 将 bitstream 下载到 FPGA SRAM。
4. 使用 `rescan` 扫描保存的上游桥，重新确认 BDF、ID、BAR、链路状态。
5. 使用 `enable` 开启目标 Memory Space，然后运行 BAR 自检。

```sh
printf 'FPGA BDF: '
read -r BDF
python3 examples/pcie_axi/host/pci_device.py inspect --bdf "$BDF" --snapshot build/hardware-before.json
sudo python3 examples/pcie_axi/host/pci_device.py remove --bdf "$BDF" --snapshot build/hardware-before.json
```

在空的 Vivado 硬件会话中执行以下 Tcl，只编程 SRAM，不写 Flash。
若自定义了工程位置，请在当前会话中设置同一个 `PCIE_AXI_BUILD_DIR`。
如已设置 `BITSTREAM`，脚本优先使用该变量指定的文件。

```tcl
set JTAG_SERIAL {替换为已核实的线缆序列号}
source examples/pcie_axi/program.tcl
```

```sh
sudo python3 examples/pcie_axi/host/pci_device.py rescan --bdf "$BDF" --snapshot build/hardware-before.json
lspci -nn
```

若 BDF 改变，先将 `BDF` 更新为新值。若仍显示旧 ID `dabc:1017`，直接转到下方 VMware 章节。
仅在确认新 ID 为 `10ee:a004` 且 BAR0 已分配 64 KiB 后，执行以下命令。

```sh
sudo python3 examples/pcie_axi/host/pci_device.py enable --bdf "$BDF" --snapshot build/hardware-before.json
sudo ./build/bar_access "$BDF" info
sudo ./build/bar_access "$BDF" selftest
sudo ./build/bar_access "$BDF" write 0x8 0x12345678
sudo ./build/bar_access "$BDF" read 0x8
```

工具仅接受本样例的 ID 和已实现地址；有绑定驱动时拒绝访问。
`selftest` 会暂时改写 scratch、LED 和全部 RAM，完成后恢复原值，需独占使用设备。
主机 MMIO 工具只支持 Linux x86 的小端和设备内存访问顺序。

### 本次 VMware 直通环境

FPGA SRAM 重配置后，虚拟机重新扫描仍保留原镜像的 `dabc:1017`、BAR0 2 KiB /
BAR2 512 MiB，PCIe 配置空间报告的 x32 也不是本板的物理链路宽度。
只读 `probe` 已能读到本样例签名和 `LINK=1`；不要把虚拟配置当成芯片实际配置。

仅在已确认目标为原镜像直通设备时运行 `probe`。核实签名为 `41303450`、版本为 `00010000` 且 `LINK=1` 后，再运行 `legacy-selftest`。

```sh
sudo ./build/bar_access "$BDF" probe
sudo ./build/bar_access "$BDF" legacy-selftest
```

`probe` 只映射前 24 字节并验证签名；`legacy-selftest` 只映射前 32 字节，
验证签名后通过 `0x18/0x1c` 间接窗口测试全部 RAM。两者仅额外接受明确的原镜像 ID
`dabc:1017`，正常 `info/read/write/selftest` 仍要求 `10ee:a004`。
在旧虚拟配置下不执行 `enable`，也不要映射超出虚拟 BAR0 的地址。
完整的新 ID/BAR 枚举及直接 RAM 窗口需要宿主机刷新 PCI 直通配置或使用裸机 Linux 验证。

FT232H 的 `ftdi_sio` 绑定会阻止 Vivado 独占 JTAG；需要给当前用户 USB 节点写权限，
并仅解绑对应 USB 接口。重插后权限和绑定可能恢复；应以当前 sysfs 信息为准，
不要在其他线缆上套用本次接口编号。

## 迁移到其他 FPGA 工程

保留 XDMA、参考时钟缓冲、PERST# 和板级 PCIe 约束，将 `user_axi` 替换为自己的
AXI4-Lite 从设备，或在中间加入 AXI Interconnect/SmartConnect 分配多个地址段。
所有用户逻辑使用 XDMA 输出的 `axi_aclk` 和 `axi_aresetn`；跨域外设需额外 CDC。
需要 DMA 数据流时，参考[独立的 AXI-Stream FFT 工程](../pcie_fft/README.md)。
若需要 AXI4 内存映射突发访问，应更改 XDMA 接口配置并补充独立验证。

参考 AMD [PG195 AXI4-Lite Master](https://docs.amd.com/r/4.1-English/pg195-pcie-dma/AXI4-Lite-Master)
及 [PCIe BAR 配置](https://docs.amd.com/r/4.1-English/pg195-pcie-dma/PCIe-BARs-Tab)。
BAR 排列取决于实际配置，迁移时以生成 IP 和硬件枚举结果为准。
