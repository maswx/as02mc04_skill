# AS02MC04 · PCIe 双向 DMA 与 1024 点 FFT

Linux 主机在内存里生成一帧正弦，AS02MC04 通过 XDMA 的两个 AXI-Stream 端口接收样本、回传复数频谱。
主机把结果与浮点参考逐点比较，输出可离线打开的交互式 HTML。默认采样率 1.024 MS/s，
输入频率 37 kHz，幅度 0.75，频率分辨率 1 kHz。采样率用于合成和标定频轴，传输按握手推进。

```mermaid
flowchart LR
    A[主机内存 4096 B] -->|H2C 0| B[256 位 AXI-Stream]
    B --> C[帧缓存与拆包]
    C -->|32 位| D[XFFT 1024]
    D -->|64 位| E[符号扩展与打包]
    E -->|256 位 C2H 0| F[主机内存 8192 B]
    F --> G[全频点校验与频谱 UI]
```

本例是 XCKU3P 的**独立设计**，默认单镜像关闭用户 AXI-Lite Master。驱动管理 XDMA 控制寄存器，
主机程序只读写流设备。原 golden 的分区端口仅支持寄存器，不能加载本例。请勿用 `lab.py load`、
`bar_access` 或旧 ID 兼容模式运行本例。

## 先看结果

在含 `lab.py` 的目录执行。所有路径都相对该目录。离线回放只需 Python 3.6+ 标准库和 GNU Make。

```bash
make -C examples/pcie_fft test replay
```

在浏览器打开输出的 `file://` 地址。默认选中主峰，移动指针或按左右键查看频率、FS、dBFS 和复数值。
可切换纵轴、检查时域样本。每个输出目录包含 `input.bin`、`output.bin` 和自包含的 `index.html`。
同一目标再次运行会更新该目录。

| 命令目标 | 频谱来源 | 输出目录 |
|---|---|---|
| `replay` | 随附的 [37 kHz XSim 原始回传](sim/sine37_xsim.bin)，固定使用默认参数 | `build/fft_replay` |
| `preview` | CPU 浮点参考取整，仅预览 | `build/fft_preview` |
| `sim` | 本机 XSim 运行 [RTL](rtl/fft_stream.sv) 与 XFFT 仿真模型 | `build/fft_sim` |
| `run` | Linux XDMA 驱动接收的板卡结果 | `build/fft_board` |

`preview`、`sim` 和 `run` 都支持 `FS`、`TONE`（Hz）和 `AMPLITUDE`（0 到 1）。
零相位正弦在直流或 Nyquist 频率的样点全为零。建议选择 0 与 FS/2 之间的频率。
使用矩形窗，非整数频点会有频谱泄漏。

```bash
make -C examples/pcie_fft preview FS=1024000 TONE=183250 AMPLITUDE=1
```

## 仿真和完整构建

需要 Vivado 2025.2、XSim 和 Kintex UltraScale+ 器件支持。将 `vivado` 放入 PATH 或传入
`VIVADO_BIN` 绝对路径。仿真与综合共享 [FFT 配置](fft.tcl)。

```bash
make -C examples/pcie_fft sim
make -C examples/pcie_fft bit
```

- [测试台](sim/tb_fft_stream.sv)从 XDMA 的用户侧接口注入主机样本。检查复位、短帧、长帧、
  TKEEP、随机停顿、首尾拍长时间背压、连续请求和复数冲激。另测 183.25 kHz 满幅正弦，
  报告在 `build/fft_sim/fractional/`。仿真范围从 H2C 到 C2H 的 AXI-Stream，不包含物理链路和驱动。
- [完整工程](create_project.tcl)复用[板级引脚约束](../pcie_axi/constraints/as02mc04.xdc)，
  使用 PCIe Gen3 x8、100 MHz 参考时钟、250 MHz 用户时钟。已有同名工程时先保留并移走
  `build/pcie_fft`，或在新工作区构建。编译不会访问板卡。
- 检查 `ROUTE_PASS`、`build/pcie_fft/{timing,route,drc,utilization}.rpt`。
  确认 setup 和 hold 非负、布线完整、无 DRC 错误。完整镜像为
  `build/pcie_fft/pcie_fft.runs/impl_1/pcie_fft_top.bit`。

## Tandem PCIe 两阶段部署

先读[逐级加载流程](tandem/sequence.md)，或用 `python3 lab.py guide 主题` 只查当前步骤。每次从含 `lab.py` 的工作区根目录开始。
本例的两份 bit 来自同一份布线结果。普通 Tandem PCIe 每次完整配置只发送一次 Stage 2。
已有配套 Stage 1 等待接管时可以跳过 JTAG。改动硬件设计后需要重新生成并更新整对镜像。
参见 [AMD PG213](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Loading-Stage-2-Through-PCI-Express)。

| 顺序 | 查询主题 | 完成条件 |
|---|---|---|
| 0 | [tandem-build](tandem/sequence.md#准备成对镜像) | `make -C examples/pcie_fft tandem` 通过签核，核对两份 bit 和 SHA256SUMS |
| 1 | [stage1](tandem/sequence.md#加载-stage-1) | 需换完整镜像时，保存端点快照、移除目标、JTAG 加载 fft_tandem1.bit，检查 DONE/EOS，重扫父桥 |
| 2 | [mcap](tandem/sequence.md#枚举与检查-mcap) | 核对本次 Stage 1 来源、实际 BDF、MCAP v1 和 Design Switch=0，应用仍隔离 |
| 3 | [fft-stage2](tandem/sequence.md#加载-fft-stage-2) | XVSEC 经 PCIe 配置空间发送 fft_tandem2.bit，Design Switch=1，无错误 |
| 4 | [xdma](tandem/sequence.md#接管与实测) | 核实 FFT1、XDMA 设备和实测回传。FFT 输入输出始终走 AXI-Stream |
| 故障 | [tandem-fault](tandem/sequence.md#异常处理与恢复) | 保留状态，不重复投递。需要时恢复已验证的完整镜像 |

当前 DFX golden 无 MCAP。已有 FFT 应用运行时直接验证，避免重发 Stage 2。下节第 1 步只适用于单镜像。
本例以 JTAG 临时加载第一阶段，未写入 Flash。

## 实板运行

以下第 1 步只适用于单镜像。Tandem 请按 `python3 lab.py guide tandem` 选择步骤，已经接管时用 `python3 lab.py guide xdma`。

1. 确认有权临时替换当前 FPGA 镜像，停止该卡所有访问，核实 PCI 地址、上游桥和 JTAG 序列号。
   完整重配置会断开 PCIe 链路并清除易失状态。按[板级流程](../pcie_axi/README.md#上板)安全移除原 endpoint。
   其中的 `pci_device.py` 仅适用于其支持的原始 ID。此处仅复用 JTAG 编程脚本和重扫方法，
   跳过 BAR 自检与 `enable`。在 Vivado 硬件会话中从工作区根目录执行以下 Tcl，下载到 SRAM。

   ```tcl
   set JTAG_SERIAL {替换为已核实的线缆序列号}
   set BITSTREAM build/pcie_fft/pcie_fft.runs/impl_1/pcie_fft_top.bit
   source examples/pcie_axi/program.tcl
   ```

2. 重新枚举，核对本次编程记录和 `lspci -nnk` 中的 **10ee:9048**。这个 ID 也可被其他 XDMA 工程使用，
   单凭 ID 无法识别 FFT 镜像。如果 VMware 仍显示旧的 `dabc:1017` 或旧 BAR，先刷新宿主机的直通映射
   或在裸机验证。不要强绑旧设备。
3. 按 AMD 的 [Linux XDMA 驱动说明](https://github.com/Xilinx/dma_ip_drivers/tree/master/XDMA/linux-kernel)
   安装并加载与当前内核匹配的驱动。该 ID 在[驱动设备表](https://github.com/Xilinx/dma_ip_drivers/blob/master/XDMA/linux-kernel/xdma/xdma_mod.c)
   中。用 `ls -l /sys/class/xdma/` 核对通道与 PCI 地址的对应关系。确认同一卡的
   `/dev/xdmaN_h2c_0` 可写、`/dev/xdmaN_c2h_0` 可读且独占。官方回环测试的数据格式与本例不同。
4. 将下例设备前缀换成实际值。一次运行发一帧。驱动报错、长度异常、数值不匹配都返回非零，
   不会自动切换到 CPU 预览。仅在本次传输成功后查看对应的报告。

   ```bash
   make -C examples/pcie_fft run DEVICE=/dev/xdma0
   ```

   短传输或超时后先停用通道，检查驱动日志、帧格式和 LED。未读出的结果会阻塞下一帧，
   必要时按上述流程复位设计并重新枚举。测试完成后如果需要恢复 DFX，按相同的完整重配置流程
   加载 `build/dfx/add/boot.bit`，确认驱动已释放并重新核对平台身份。整个案例无需写 Flash。

## 局域网演示

确认实板通道可用，在含 `lab.py` 的目录执行。将示例 IP 192.0.2.10、设备前缀与 PCI 地址替换为实测值。
服务没有登录认证，只在可信局域网内使用。启动前停止其他使用相同 DMA 通道的程序。

```bash
make -C examples/pcie_fft demo DEVICE=/dev/xdma0
b=build/fft_board
python3 examples/pcie_fft/host/serve.py "$b/index.html" "$b/quiet/index.html" \
  "$b/fractional/index.html" "$b/high/index.html" --bind 192.0.2.10 --port 8024 \
  --device /dev/xdma0 --bdf 0000:13:00.0
```

- 打开 `http://192.0.2.10:8024/live` 自动扫频。取消“自动扫频”后可手动设定 1–511999 Hz，
  幅度随时可调，范围为 0–1 FS。页面隐藏时停止采集。“暂停”保留最后一帧。
- 根路径 `/` 先展示已采集样例，可选择单次采集或开始实时演示。按启动参数中的 IP 和端口访问，
  服务只接受同源表单。单次采集通过 `/run` 更新 `build/fft_board/live/`，连续采集通过 `/frame` 在内存中完成。
- 每次请求都核对两个通道的 PCI 地址，发送 1024 点并读取新的 1024 个复数频点。CPU 参考仅用于校验。
  连续采集目标间隔为 80 ms，串行等待实板返回。页面帧率取决于主机、网络与浏览器，不能据此推算 FPGA 吞吐率。
- 关闭演示时先暂停采集，前台运行的服务按 Ctrl+C 退出，检查端口和两个通道已释放。停止服务不改变 FPGA 配置。
- 只展示静态报告时，省略 `--device` 和 `--bdf`，此时浏览器无法触发 DMA。仿真回放可传入
  `build/fft_replay/index.html`。服务启动时读取报告，更新静态文件后需重启服务。

## 流格式和自检

[主机程序](host/fft.py)打开接收通道后用页对齐的内存执行一次阻塞写、一次阻塞读。
[顶层](rtl/pcie_fft_top.sv)直接连接 XDMA 4.2 通道 0。每拍 32 字节，低位先行，小端序，
TKEEP 全为 1，仅最后一拍 TLAST 为 1。

| 方向 | 每点 | 每帧 | 256 位拍数 |
|---|---|---|---|
| H2C | int16 实部，int16 虚部（正弦测试为 0） | 1024 × 4 字节 | 128 |
| C2H | int32 实部，int32 虚部 | 1024 × 8 字节 | 256 |

接收完整合法帧后自动向 XFFT 9.1 发送正变换配置，逐点送数。使用 24 位旋转因子，不缩放，
自然顺序输出，27 位分量各自符号扩展至 32 位。回传最后一拍握手后才接受下一帧。
异常输入丢弃到 TLAST，不产生回复。单镜像版 LED 电平从低位开始为链路、复位释放、忙、粘滞错误、
完成帧计数低三位。复位清除错误标志。

主机比较全部 1024 个频点的复数差模，默认阈值为 512 个未归一化计数，约为满幅单边正弦峰值的
0.0031%。这是针对本例定点舍入误差的回归阈值。界面显示实输入的 513 个非负频点，
幅度按 `|X[k]| / (1024 × 32768)` 计算，除直流和 Nyquist 外再乘 2。

Vivado 2025.2 仿真中，默认正弦主峰为第 37 个频点，约 0.749978 FS、−2.499 dBFS。
默认和非整数频点两帧的最大复数误差分别为 180.410 和 175.861。随附的回放文件来自
`make sim` 的 `build/fft_sim/output.bin`，可用 `cmp` 复核。以上数据均为仿真结果。

## 单镜像验证记录

Vivado 2025.2 在 XCKU3P-FFVB676-2-E 上完成综合。首次布局进程中断，随后从本次工程的
`pcie_fft_top_opt.dcp` 继续布局、物理优化、布线和签核，成功生成完整 bit。该次报告以
`build/pcie_fft` 下的 `routed.dcp` 和报告文件为准，原工程的 `impl_1` 状态可能仍显示中断。

| 项目 | 结果 |
|---|---|
| 用户时钟 | 250 MHz，WNS +0.330 ns，WHS +0.009 ns |
| 布线与约束 | 51,414 / 51,414，布线错误 0，无时钟和未约束内部端点均为 0 |
| 顶层资源 | 23,471 LUT，30,040 FF，54 RAMB36，9 RAMB18，22 DSP |
| DRC | 0 错误，4 条 REQP-1857 和 22 条 REQP-1858 BRAM 写模式警告，4 条 AVAL-155 DSP 提示 |

FFT 独立综合的时钟约束为 10 ns，顶层按 4 ns 做最终时序检查。以上是单次实现结果，重建后需复查。

## Tandem PCIe 实板验证

本次在 `0000:13:00.0` 验证。Vivado 2025.2 完成 51,483 / 51,483 条网络布线，250 MHz 下
WNS +0.323 ns、WHS +0.010 ns，DRC 错误为 0。原 DFX ADD 镜像没有 MCAP，先通过 JTAG
临时加载 `build/tandem/fft_tandem1.bit`，再经 PCIe MCAP 加载配套的 `build/tandem/fft_tandem2.bit`。
配置成功后确认 Design Switch 置位。未写 Flash。

该 VMware 客户机仍显示旧 ID `dabc:1017`。本次已独立核对 JTAG 目标、MCAP VSEC（0x350）和
IDCODE（0x04a63093），使用临时适配设备匹配的 XVSEC 驱动。切换后核对 BAR0 的 FFT1 标识以及
BAR2 的四个 XDMA 模块标识，才临时绑定 XDMA 驱动。不能将本次核验结果用于其他映射或镜像。

实板连续 32 帧通过全频点校验，覆盖 37、91、183.25、411 kHz。37 和 183.25 kHz 两帧原始回传
分别与对应的 XSim 输出逐字节一致。浏览器实测约 12.5 帧/秒，已验证扫频、手动调整和暂停。
