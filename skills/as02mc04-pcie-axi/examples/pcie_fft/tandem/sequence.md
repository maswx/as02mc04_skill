# AS02MC04 上的 Tandem PCIe 逐级加载

适用于本例 XCKU3P、Vivado 2025.2、XDMA 4.2、Linux x86 和 UltraScale+ MCAP v1。所有 Bash 与 Vivado 会话都从含 `lab.py` 的工作区根目录启动。按阶段逐段执行，检查成功再继续。文中地址、驱动节点和实测值均为示例。

```text
同一份 routed.dcp
 ├─ fft_tandem1.bit → JTAG 临时下载或已配套的启动介质
 │                    ↓ DONE / EOS，PCIe 链路建立，主机枚举
 │                    ↓ 此时由 PCIe 配置空间提供 MCAP，应用仍隔离
 └─ fft_tandem2.bit → xvsecctl → XVSEC → MCAP → FPGA 配置逻辑
                      ↓ Design Switch 0 → 1，应用接管
                      ↓ XDMA 驱动建立 H2C0 和 C2H0
 主机内存 → H2C0 → AXI-Stream → 1024 点 FFT → C2H0 → 主机内存
```

| 已知状态 | 从哪里开始 |
|---|---|
| 新设计或原 DFX golden 驻留 | [准备成对镜像](#准备成对镜像) → [加载 Stage 1](#加载-stage-1) |
| 本次启动已加载配套 Stage 1，尚未传过 Stage 2 | [枚举与检查 MCAP](#枚举与检查-mcap) → [加载 Stage 2](#加载-fft-stage-2) |
| 已有本版 FFT 且切换成功 | [接管与实测](#接管与实测)，无需重复配置 |
| 状态不明、编程中断或旧映射 | [异常处理与恢复](#异常处理与恢复) |

## 准备成对镜像

主题 `tandem-build`。本例是普通 Tandem PCIe，两个阶段从**同一次布线结果**生成。修改 FFT RTL、IP、引脚或约束后重新实现并更新两份镜像。只改正弦参数或主机 UI 不涉及 FPGA 重建。

1. 在新工作区或空的 `build/tandem/` 中运行以下命令。前两行分别检查主机与仿真，最后两行构建并提取报告。已有可信、已签核的成对文件可以直接核验。

   ```bash
   make -C examples/pcie_fft test replay
   make -C examples/pcie_fft sim
   make -C examples/pcie_fft tandem
   python3 lab.py report build/tandem
   ```

2. 核对 [ip.tcl](ip.tcl) 启用 `CONFIG.mcap_enablement Tandem_PCIe`。[synth.tcl](synth.tcl) 定义 `TANDEM_PCIE`，省略与 PERST# 同 Bank 的 LED。[route.tcl](route.tcl) 检查 `HD.TANDEM_BITSTREAMS=Separate`，把 A9 的复位缓冲放入 Stage 1，保留配置 Bank 65 和复位所在 Bank 86。
3. 检查 `ip.log`、`synth.log`、`route.log` 正常结束，`ROUTE_PASS`、时序、约束、布线、DRC 满足 `python3 lab.py guide signoff`。确认生成两份非空 bit 和包含两行记录的清单。

   ```bash
   (cd build/tandem && cat SHA256SUMS && sha256sum -c SHA256SUMS)
   ```

   应分别看到 `fft_tandem1.bit: OK` 与 `fft_tandem2.bit: OK`。保存可信构建记录、清单和两个文件。异机加载需核对传输后的文件。仓库随附的 DFX `boot.bit`、`golden.mcs` 和局部 .bin 均不能代替它们。

4. 建立配对证据。记录构建版本、两份 SHA-256、实际下载的 Stage 1、时间、板卡或插槽、JTAG 序列号和重扫后的 BDF。若由启动介质自动加载，核对该板启动槽位及烧录记录，并确认之后未发生重配置。**本地文件校验无法识别板上镜像**。本文只操作易失配置，不写启动 Flash。

[AMD PG213 的两阶段配对要求](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Loading-Stage-2-Through-PCI-Express)规定普通 Tandem 每次完整配置只交付一次 Stage 2。多版本在线替换需要专门的 Field Updates 设计，本例未实现该功能。

## 加载 Stage 1

主题 `stage1`。仅在需要完整重配置时使用。若已确认本次启动的配套 Stage 1 正在等待，直接查 `python3 lab.py guide mcap`。本步会中断目标 PCIe 链路并清除当前 FPGA 应用状态。

### A. 先把物理板、PCIe 端点和 JTAG 对上

先按 `python3 lab.py guide tandem-build` 核对成对镜像。在有权重配置的专用板卡上准备已签核的 Stage 1 和已知可恢复的完整 bit。确认没有业务、驱动或其他会话仍在访问目标。对于会自动匹配 10ee:9048 的 XDMA 驱动，提前安排在应用接管后再探测此端点，避免隔离阶段访问 BAR。不要为此卸载其他板卡正在使用的驱动。

```bash
lspci -Dnn
lsusb
read -rp '已核实的完整 FPGA BDF: ' BDF
lspci -Dnnk -s "$BDF"
readlink -f "/sys/bus/pci/devices/$BDF"
(cd build/tandem && sha256sum -c SHA256SUMS)
```

以实际插槽、上游桥或直通关系为准。在 Hardware Manager 中先核对 FT232H 序列号、唯一的 `xcku3p_0`、IDCODE 和模式脚，再关闭预检连接。本板记录为 `04A63093` 和 M[2:0]=001。按 [AMD 的 JTAG 加载条件](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Programming-the-Device)，JTAG 加载 Stage 1 后再用 MCAP 时应使用 000、001 或 111。条件不符先停查。

### B. 保存原端点快照，随后只移除这个端点

以下命令适用于**未绑定驱动**的 10ee:a004 或已独立核实的旧直通映射 dabc:1017。已枚举的原生 10ee:9048 见 `guide tandem-fault`。尚无端点时没有可移除对象，应先确认物理插槽、上游桥和维护流程，不要猜测 BDF。

```bash
pci=examples/pcie_axi/host/pci_device.py
snap=$(mktemp -d)/before.json
python3 "$pci" inspect --bdf "$BDF" --snapshot "$snap"
printf '保存重扫所需快照 %s\n' "$snap"
```

核对快照的地址、身份和父桥，保留此 Bash 会话。对已知 DFX 平台可在此时用 `guide status` 核对身份。确认目标可停机、恢复路径可用后才移除。

```bash
sudo python3 "$pci" remove --bdf "$BDF" --snapshot "$snap"
```

### C. 通过 JTAG 下载第一阶段到 SRAM

从工作区根目录启动独立的 `vivado -mode tcl` 会话，下列为 **Tcl**。填入本次核实的线缆序列号。务必先设置 `BITSTREAM`，否则通用脚本默认选择另一个 AXI 示例。

```tcl
set JTAG_SERIAL {替换为本次核实的序列号}
set BITSTREAM [file normalize build/tandem/fft_tandem1.bit]
source examples/pcie_axi/program.tcl
set dev [current_hw_device]
puts "IDCODE=[get_property IDCODE_HEX $dev]"
puts "DONE=[get_property {REGISTER.CONFIG_STATUS.BIT[14]_DONE_PIN} $dev]"
puts "EOS=[get_property {REGISTER.CONFIG_STATUS.BIT[04]_END_OF_STARTUP_(EOS)_STATUS} $dev]"
close_hw_target
disconnect_hw_server
close_hw_manager
```

核对 `PROGRAMMED=` 的真实路径、IDCODE 与预检一致，本板实测 DONE=1、EOS=1。记录结果并释放 JTAG。此时只确认第一阶段启动，FFT 仍不可访问。编程失败先查 `guide tandem-fault`，不要接着发第二阶段。

### D. 在原 Bash 会话重扫保存的父桥

```bash
sudo python3 "$pci" rescan --bdf "$BDF" --snapshot "$snap"
lspci -Dnn
```

这里的 `$BDF` 仍为快照中的旧地址。重扫后重新匹配物理插槽和新地址。脚本末尾的 10ee:a004 提示属于 AXI 示例，Tandem 本例原生目标是 10ee:9048。跳过 AXI 示例的 `enable`、BAR 自检和 DFX `status`，转到 `python3 lab.py guide mcap`。

## 枚举与检查 MCAP

主题 `mcap`。从 JTAG 或配套启动介质进入此步。此时主机通过 **PCIe 扩展配置空间** 访问 MCAP。在切换完成前，用户逻辑处于隔离状态，不能通过 BAR 探测 FFT1、运行 DMA 或使用 `lab.py load`。参见 [PG213 的隔离与切换信号](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Tandem-Configuration-Logic)。

### A. 确认实际枚举结果

```bash
lspci -Dnn
read -rp '重扫后完整 FPGA BDF: ' BDF
lspci -Dnnk -s "$BDF"
sudo lspci -Dvv -s "$BDF"
readlink -f "/sys/bus/pci/devices/$BDF"
```

核对上游桥、链路、配置空间可读性、驱动占用和厂商扩展能力。原生预期 `10ee:9048`，该 ID 无法证明镜像版本。实测 MCAP 位于 0x350，其他实现应从能力链定位。VMware 沿用旧 ID 或隐藏扩展空间时查 `guide tandem-fault`。

### B. 准备 XVSEC

按[所用版本的 XVSEC 说明](https://github.com/Xilinx/dma_ip_drivers/blob/a918c5196a09f95756af244a607d543d9dce5bfb/XVSEC/linux-kernel/docs/README)准备与运行内核匹配的模块、用户库和 `xvsecctl`。从源码构建时在 `XVSEC/linux-kernel/` 运行 `make all`，本技能不分发驱动。已安装时可在枚举完成后加载并检查节点。

```bash
uname -r
command -v xvsecctl
sudo modprobe xvsec
ls -l /dev/xvsec*
```

该版本驱动在初始化时扫描设备。若先加载了驱动而后才枚举新卡，确认目标设备节点对应本次枚举。不要在其他任务使用 XVSEC 时全局卸载模块。

### C. 只读核对，保留本次 Bash 会话

以 `0000:13:00.0` 为例。按[本版工具参数](https://github.com/Xilinx/dma_ip_drivers/blob/a918c5196a09f95756af244a607d543d9dce5bfb/XVSEC/linux-kernel/tools/main.c)，`-b` 为十六进制总线号 13，`-F` 为设备号 00，末尾的功能号 .0 不单独传入。对应节点通常为 `/dev/xvsec1300` 和 `/dev/xvsec1300_mcap`。先确认 PCI 域、设备及功能能唯一定位。以下示例只处理功能 0，直接从完整 BDF 取总线号和设备号。

```bash
unset xv mcap_bdf
if [[ $BDF =~ ^[[:xdigit:]]{4}:([[:xdigit:]]{2}):([01][[:xdigit:]])[.]0$ ]]; then
    mcap_bdf=$BDF
    xv=(-b "0x${BASH_REMATCH[1]}" -F "0x${BASH_REMATCH[2]}")
    sudo xvsecctl "${xv[@]}" -l
    sudo xvsecctl "${xv[@]}" -c 0x1 -d
else
    echo '停止，核对完整 BDF 和功能号'
fi
```

| 核对位置 | 可以继续的依据 |
|---|---|
| `-l` | 找到 MCAP，VSEC ID 0x0001，驱动支持 |
| `-d` 的版本和身份 | MCAP v1。核对 FPGA JTAG ID 与目标 KU3P，若读值不可用先通过可信的 JTAG 记录和映射查证 |
| Status | MCAP Error=0、FIFO Overflow=0，无未完成的其他配置事务 |
| Control | bit 12 MCAP Design Switch=0，仍处于接管前 |
| 下载记录 | 本次启动确实加载了配套 Stage 1，且没有发过 Stage 2 或发生中断 |

Design Switch=0 单独不能证明镜像配对或最近一次传输干净。若为 1，停止编程并核实已驻留应用。全部符合后查 `python3 lab.py guide fft-stage2`。

## 加载 FFT Stage 2

主题 `fft-stage2`。本节仅用于普通 FFT Tandem。已有 masw Field Updates 平台时改查 `python3 lab.py guide stage2-load`。先完成 `python3 lab.py guide mcap`，沿用已核对的 Bash 数组 `xv` 和 `BDF`。如果换了会话或设备状态发生变化，重新核对，禁止直接执行本节命令。本阶段不再移除设备、重扫、调用 JTAG 或加载 XDMA 应用。命令使用 [XVSEC 的 US/US+ Stage 2 接口](https://github.com/Xilinx/dma_ip_drivers/blob/a918c5196a09f95756af244a607d543d9dce5bfb/XVSEC/linux-kernel/docs/README)。

**写入前最后一次检查。** 确认仍是同一物理目标、同一次启动、同一对文件。进入工作区根目录，保留日志。

```bash
declare -p BDF mcap_bdf xv
(cd build/tandem && sha256sum -c SHA256SUMS)
sudo xvsecctl "${xv[@]}" -c 0x1 -d
```

两份文件都应为 OK。核对可信的 Stage 1 加载记录，确认目标唯一、MCAP v1、Design Switch=0、无错误和溢出、没有中断过的传输，且其他进程未使用配置端口。任一条件不成立就停在此处。确认本次需要部署应用后，**只执行一次**下列写入。

```bash
set -o pipefail
log=$(mktemp)
printf 'Stage 2 日志 %s\n' "$log"
test -n "$log" && test "$BDF" = "$mcap_bdf" && test "${#xv[@]}" -eq 4 &&
    test "${BDF#*:}" = "${xv[1]#0x}:${xv[3]#0x}.0" &&
    sudo xvsecctl "${xv[@]}" -c 0x1 -p "$PWD/build/tandem/fft_tandem2.bit" 2>&1 | tee "$log"
```

检查上述命令的退出码为 0 且日志包含 `FPGA configuration successful`。无论成功或异常，下一条只读状态，不要重发。

```bash
sudo xvsecctl "${xv[@]}" -c 0x1 -d
```

| 检查项 | 发送前 | 发送成功后 |
|---|---|---|
| Control +0x14 的 bit 12 | Design Switch=0 | Design Switch=1 |
| Status +0x10 的 bit 0、8 | Error=0、FIFO Overflow=0 | 两项仍为 0 |
| PCIe 应用通路 | 隔离，禁止探测用户 BAR | 可进入 XDMA 和 FFT 身份检查 |

偏移相对 MCAP VSEC 基址。JTAG 的 DONE/EOS、MCAP 状态和应用数据校验属于不同阶段。保留编程前后状态与日志。成功后关闭 XVSEC 工具，结束配置访问，转到 `python3 lab.py guide xdma`。状态不符或中途退出转到 `guide tandem-fault`。

## 接管与实测

主题 `xdma`。适用于已确认 Design Switch=1、MCAP 无错误且确实加载了本例应用的端点。已在运行的 FFT 无需再编程。以下是原生枚举路径，VMware 旧 ID 见 `guide tandem-fault`。

1. 核对同一 BDF 和上游桥。完成 XVSEC 操作后，按[本版 XDMA 驱动说明](https://github.com/Xilinx/dma_ip_drivers/tree/a918c5196a09f95756af244a607d543d9dce5bfb/XDMA/linux-kernel)加载与内核匹配的 XDMA 模块。已绑定正确驱动时跳过加载。已安装模块且目标空闲时可用 `sudo modprobe xdma`。若先前禁止了此端点的自动探测，按原维护记录恢复并仅探测该端点。
2. 按实际枚举结果选择设备前缀。确认 `Kernel driver in use: xdma`，下列四个节点均指向同一目标 BDF，且无其他使用者。不要假设设备序号就是 0。

   ```bash
   read -rp '已确认的 FFT 完整 BDF: ' BDF
   lspci -Dnnk -s "$BDF"
   ls -l /sys/class/xdma/
   device=/dev/xdma0
   for suffix in user control h2c_0 c2h_0; do
       readlink -e "/sys/class/xdma/${device##*/}_$suffix"
   done
   ```

3. 本工程的 BAR0 只读镜像标识为 `0x46465431`（FFT1），BAR2 为 XDMA 控制区。可用配套 [reg_rw](https://github.com/Xilinx/dma_ip_drivers/blob/a918c5196a09f95756af244a607d543d9dce5bfb/XDMA/linux-kernel/tools/reg_rw.c) 做以下 32 位读取。只给节点和偏移，不传写入值。未确认 BAR 布局时禁止套用。

   ```bash
   sudo reg_rw "${device}_user" 0
   for offset in 0 0x1000 0x2000 0x3000; do
       sudo reg_rw "${device}_control" "$offset"
   done
   ```

   后四项的高 16 位依次为 `1fc0 / 1fc1 / 1fc2 / 1fc3`，前两个引擎的 bit 15 应置位，表示使用流接口。FFT1 是设计标识，无法证明具体构建版本。身份或模式不符时停止。
4. 确认 H2C0 可写、C2H0 可读且独占。以普通用户执行单帧验证，再考虑连续采集。

   ```bash
   make -C examples/pcie_fft run DEVICE="$device" FS=1024000 TONE=37000 AMPLITUDE=0.75
   wc -c build/fft_board/input.bin build/fft_board/output.bin
   ```

   本次命令需正常返回，输出 `xdma: ... PASS`。输入 4096 B、输出 8192 B，打开本次 `build/fft_board/index.html` 核对来源、BDF、时间、37 kHz 主峰、约 0.75 FS、全部 1024 个复数频点误差。只显示旧页面不能证明本次成功。需要网页演示时再执行 `python3 lab.py guide live` 中的步骤。
5. 记录两份 bit 的摘要、重扫前后地址、MCAP 状态变化、驱动节点、实测结果和最终驻留应用。关闭网页服务仅停止发帧。易失配置在设备掉电后丢失，下一次启动从实际启动介质重新判断。

## 异常处理与恢复

主题 `tandem-fault`。先停止发送和其他访问，记录失败阶段、BDF、父桥、驱动、成对文件摘要、首次错误和最后一次可读状态。不要将重扫当作重新加载 Stage 1。

| 现象 | 处理 |
|---|---|
| 无配套记录、原 DFX golden、只有 Stage 2 文件 | 找到可信配套记录或重新生成一对文件。普通 DFX 的 ICAPE3 不接受本例 Stage 2 |
| 原端点是 10ee:9048 | `pci_device.py` 仅支持 10ee:a004 和经核实的 dabc:1017。使用主机既有维护流程记录父桥、停止业务并释放目标驱动，再移除确切端点。不要改 ID 或绕过检查 |
| JTAG 失败或 DONE/EOS 异常 | 保留目标离线，核对线缆、启动模式、供电、配置状态与 bit。必要时用已知可用的完整镜像恢复，成功后才重扫 |
| 重扫无设备 | 复核原父桥、PERST#、参考时钟、链路和主机直通状态。定位新 BDF 后再继续，禁止改用相邻设备试写 |
| 无 MCAP、读全 1、旧厂商 ID | 检查是否运行单镜像、是否透传扩展配置空间、XVSEC 是否在本次枚举后识别端点。优先刷新宿主直通映射或使用裸机，不按历史偏移直接写配置 |
| MCAP 写入中断、报错、溢出或状态不确定 | 保存日志和可读状态，停止发送。排除故障后按完整重配置流程重新建立已知 Stage 1，禁止直接清位重传 |
| Design Switch=1 | 当前接管已经完成。需要原有功能时验证身份和实测。需要换设计时按新的成对镜像完整重配，不能重复发送普通 Stage 2 |
| FFT1 不符、节点缺失或 DMA 超时 | 停止 DMA。核对应用、BDF、驱动和两个流通道，再查包长、背压及未读完的回传。驱动问题无需靠重新发送 Stage 2 解决 |

**恢复预置 DFX。** 需要恢复时，先在工作区执行 `python3 lab.py verify`，停用服务、释放驱动并按当前端点类型安全移除。确认目标后通过 JTAG 下载 `build/dfx/add/boot.bit`，重扫同一父桥，再按 `guide status` 核对 shell ID 和 ADD。只有原端点符合工具条件时才直接套用 `guide jtag` 的移除命令。恢复 DFX 后的编译与局部加载见 [Vivado DFX 流程](../../../platform/dfx-flow.md)。

**实测边界。** 本项目曾在 VMware 的 `0000:13:00.0` 上临时加载两阶段，客户机仍报告旧 ID `dabc:1017`。当次核对了线缆、IDCODE、MCAP、FFT1 及 XDMA 模块标识，并临时适配驱动匹配。此记录不能作为其他机器的设备选择依据。详情见[实板记录](../README.md#tandem-pcie-实板验证)。
