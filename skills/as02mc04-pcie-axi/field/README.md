# 在 masw Stage 1 上开发 Stage 2

目标板为 AS02MC04 / XCKU3P-FFVB676-2-E，使用 Vivado 2025.2、XDMA 4.2 和 Tandem PCIe with Field Updates。以下 Bash 命令从含 `lab.py` 的工作区根目录运行，按节执行。`python3 lab.py guide stage2` 可在终端读第一节，其他主题见下表。

## 选择 Stage 2 和导入基线

先确认板上的启动方式。masw Field Updates 用同一份 Stage 1 配合多份经验证的 Stage 2。若任务是普通 FFT Tandem 的 `fft_tandem2.bit`，查 `python3 lab.py guide fft-stage2`。若任务是旧 DFX Golden 的 `ip/rtl/`、ICAP 或局部 .bin，查 `guide dfx-flow`。三者的镜像不能混用。

| 已有条件 | 下一步 |
|---|---|
| 只想写 RTL 或仿真 | 可直接从 `stage2-rtl` 和 `stage2-sim` 开始，无需板卡或 DCP |
| 已有板卡对应的开发包 | 导入基线，跟随 `stage2-rtl → stage2-sim → stage2-build` |
| 已有签核过的模块且本次刚启动 Stage 1 | 按 `stage2-load` 核对并发送一次，再看 `stage2-test` |
| 已经在跑应用 | 读 `stage2-test`，异常查 `stage2-debug`。开发其他模块可以离线进行 |
| 只有板卡或 .bit，缺少配套 DCP | 先找原构建的 `base.sha256` 和所列文件。可先仿真，暂不能生成可确认兼容的镜像 |

**用户只改 `user_top` 分区。** Stage 1 负责建立 PCIe 链路，暴露 MSI 能力、MCAP 和 masw 标识。Stage 2 完成 XDMA 与用户设计配置。锁定设计固定了通道、引脚、时钟、BAR 和分区端口。可接入 FFT、滤波、协议处理、MUX 或寄存器运算等逻辑。更改 PCIe 规格或分区接口需另建平台。

### 新项目

已有工作区且包含 `field/` 时跳过初始化，在工作区根目录先单独设置 `export KIT=/实际绝对路径/masw-field-kit`。否则从本仓库根目录运行以下命令。独立安装时可用 `python3 ~/.codex/skills/as02mc04-pcie-axi/lab.py init ./ip-lab`。目标目录须是新目录，放在技能目录外。

```bash
export KIT="$PWD/local/masw-field-kit"
python3 skills/as02mc04-pcie-axi/lab.py init ./ip-lab
cd ip-lab
```

`KIT` 是当前部署的开发包绝对路径，位于本机仓库的 `local/`，不随 Git 或 `lab.py init` 分发。异机需从可信构建取回同一份包并重新设置 `KIT`。`lab.py verify` 仅校验随附 DFX Golden。下列命令单独核验 Field Updates 基线，并复制必需文件到新目录 `build/field/`，后续编译不会改动原包。

```bash
sha256sum "$KIT/base.sha256"
# 对照烧写记录中的基线清单摘要，确认一致后再导入
make -C field import-base KIT="$KIT"
```

本机 2026-12-26 部署的 `base.sha256` 摘要为 `2f5bedae47dacb2f9c01188673376a5e18c524694f515fa3a13cb867f60059b9`。其他部署用各自记录。已有工作区可用 `(cd build/field && sha256sum -c base.sha256)` 复核。导入只复制基线清单及这五个文件，原包中已经编译的 sub、mux 等应用不自动复制。要验证包内现有模块，在工作区执行 `make -C field verify-module OUT="$KIT" NAME=sub` 并使用同一目录的镜像。下文的构建和加载示例均指向工作区新编译的 xor_v1。

检查内容包括 `locked.dcp`、`add/routed.dcp`、初始两阶段 .bit 和 `add/stage1.mcs`。`add` 是初始实现目录名，Flash 仅使用其 Stage 1，所以上电时没有加法应用在运行。

## 实现用户逻辑

**先跑通一个可修改的工程。** 在工作区复制样例和测试台，一次即可。后续只改 `myip/`。顶层名保留 `user_top`，端口用 `` `include "ports.svh" ``。定义见 [ports.svh](rtl/ports.svh)，可运行示例见 [user_top.sv](examples/user_top.sv)。测试台放在 RTL 目录外，避免被综合。

```bash
mkdir -p myip/rtl
cp -n field/examples/user_top.sv myip/rtl/
cp -n field/sim/tb.sv myip/
```

### 从流式 XOR 改成自己的运算

编译宏 `STREAM_XOR` 选择 XOR1 路径。主机往 BAR0+0x10 写 32 位掩码。每拍 H2C 有 8 个小端 32 位字，分别与同一掩码异或后经 C2H 返回。每帧开始前设置掩码，在该帧输出完成前保持不变。例如掩码 `0x01220344` 与输入 `0x11223344` 得到 `0x10003000`。报文长度和字节有效标记保持不变。

```systemverilog
assign h2c_ready = resetn && (!valid || c2h_ready);
always @(posedge clk) begin
    if (!resetn) valid <= 0;
    else if (h2c_ready) begin
        valid <= h2c_valid;
        data  <= h2c_data ^ {8{operand}};
        keep  <= h2c_keep;
        last  <= h2c_last;
    end
end
```

这是单拍缓存。当下游停止接收且缓存有数据时，整拍保持稳定。可把赋给 `data` 的表达式改成其他单拍运算。改功能时同步改模块 ID、寄存器定义、测试台期望值和主机参考模型。自有设计去掉条件编译后，仿真和综合都显式传 `DEFINE=`。

| 接口 | 用户逻辑要实现的行为 |
|---|---|
| `clk/resetn` | 250 MHz，时钟周期 4 ns。复位低有效，清除输出 valid、待处理的请求和状态。增加其他时钟时补充约束和跨时钟域处理 |
| `h2c_*` | FPGA 接收主机数据。仅在 valid 与 ready 同时有效时消费，keep[0] 对应 data[7:0]，last 随最后一个有效拍传递 |
| `c2h_*` | FPGA 发送结果。保持 valid、data、keep、last 直到握手。满拍 keep 全 1，最后不足 32 字节时只使能实际字节 |
| AXI4-Lite | BAR0 窗口为 64 KiB，使用字节地址低 16 位，32 位数据，按 4 字节对齐。独立接收 AW/W，按 wstrb 更新，保持 B/R 响应直到握手。BAR2 属于 XDMA |
| `irq_req/irq_ack` | 用户 IRQ0。示例仅在 msi_enable=1 时触发，保持请求，分别记住硬件 ACK 和软件已服务，两者齐备后撤销。连续事件需排队或计数，以免合并 |

### 样例 BAR0 契约

| 偏移 | 访问 | 定义 |
|---|---|---|
| 0x00 | R | `0x6d617377`，masw |
| 0x04 | R | bit 0 至 3 依次为 link_up、msi_enable、请求有效、上次请求已收到 ACK |
| 0x08 | W | 写 1 触发，写 2 表示软件已服务。请求有效期间不会接收第二次触发 |
| 0x0c | R | 硬件 ACK 累计次数，32 位回绕 |
| 0x10 | RW | 操作数或异或掩码，支持字节写 |
| 0x14 | R | ADD 加一、SUB 减一、MUX 按 bit 31 选 [30:16] 或 [14:0]、XOR 返回掩码按位取反 |
| 0x18 | R | ADD1、SUB1、MUX1、XOR1 的 32 位 ASCII 模块 ID，例如 XOR1 为 `0x584f5231` |

上表适用于本目录示例。自定义应用可以另定寄存器布局。旧 DFX 的 BAR0+0x100 起始偏移在此不适用。

### 换成多拍 IP

- 只做寄存器运算时保留 AXI-Lite 应答，未用的 C2H valid 和 IRQ 拉低，主机跳过 DMA 测试。未实现 H2C 接收时拉低 ready，禁止主机发包。
- FFT 等多拍运算需要按 IP 的输入接受能力驱动 ready。流水线不能停顿时，在接收数据之前预留足够的输出缓存。输出大小变化时按输出长度重新产生 keep 和 last。例如每帧输入 1024 个 32 位字、每个结果 64 位，主机发送 4096 B 并准备接收 8192 B。先提交接收，再发输入。
- 若把示例的软件触发改成完成中断，定义清楚完成条件，例如最后一拍 C2H 传输握手。握手发生在 FPGA 接口，主机使用数据前仍须确认 DMA 已完成。为每帧保留序号或完成计数。

## 仿真用户 RTL

从工作区根目录运行，先按 `guide stage2-rtl` 准备 `myip/rtl/user_top.sv` 和 `myip/tb.sv`。参考测试台使用 VCS，顶层名 `tb`。仿真无需基线或硬件。若准备导入现有基线，建议先导入，或把仿真输出单独放在下列目录。

```bash
make -C field sim-user OUT="$PWD/build/field-sim" NAME=xor_v1 \
    RTL="$PWD/myip/rtl" TB="$PWD/myip/tb.sv" DEFINE=STREAM_XOR
grep '^PASS ' build/field-sim/sim_xor_v1/sim.log
```

- `sim-user` 使用指定 RTL 与测试台。RTL 目录仅放可综合的 .sv、.v 和被 include 的头文件。测试台用 `$fatal` 终止失败案例，完成全部断言后打印以 `PASS ` 开头的行。检查本次日志的输入路径、宏定义和 PASS。`make -C field sim OUT="$PWD/build/field-sim"` 只跑原始 ADD、SUB、MUX 回归。
- 没有板卡时，可用 `python3 -B field/test_field.py` 离线测试小端字节参考值、MCAP 状态门槛和镜像摘要校验。
- XOR1 版本写入并按字节修改掩码，检查寄存器读回、AW/W 两种顺序、B/R 背压、64 拍数据与尾拍 16 字节、下游暂停、MSI 关闭和软硬件应答先后顺序。查看 [tb.sv](sim/tb.sv) 中的 `wr`、`rd` 及逐拍比较。把运算改为自有算法后，用独立参考模型替换期望值，加入连续满速、随机背压、复位中断和边界长度。
- VCS 和 Vivado 读取 RTL 目录第一层的 .sv 和 .v，额外搜索 `field/rtl/` 与用户 RTL 目录。包的编译次序、第三方 IP、额外 XDC 和仿真模型需要在项目中显式接入。综合入口为 [user.tcl](tcl/user.tcl)。`DEFINE` 示例只传一个宏名。仿真与综合须使用相同源码、宏和参数。

## 构建与签核

从工作区根目录运行。须先按 `guide stage2` 导入可信的 `build/field/`，并做好 `stage2-sim`。每次使用新 NAME，以字母开头，只含字母、数字或下划线。`add` 是初始实现保留名。用绝对路径传 RTL，避免 `make -C field` 改变相对路径的含义。

```bash
make -C field module NAME=xor_v1 RTL="$PWD/myip/rtl" DEFINE=STREAM_XOR
python3 lab.py report build/field/xor_v1
make -C field verify-module NAME=xor_v1
```

自己的 `user_top` 不使用示例宏时，换一个名字并传 `DEFINE=`。验证原始 SUB、MUX 时可直接用 `make -C field module NAME=sub` 或 `NAME=mux`。`lab.py build` 面向旧 DFX。`make -C field base` 则生成一套全新的平台，只在确实要重建 Stage 1 时使用独立空路径，例如 `make -C field base OUT="$PWD/build/field-new"`。

[implement.tcl](tcl/implement.tcl) 将 `user.dcp` 严格插入 `locked.dcp` 的 `xdma_app_i`，完成布局布线和时序检查，再与 `add/routed.dcp` 运行 `pr_verify -full_check`。[images.tcl](tcl/images.tcl) 检查 PCIe 能力和 masw 标识并生成镜像。使用报告定位问题，逐项签核。

| 检查项 | 验收方法 |
|---|---|
| `user.log`、`impl.log` | 核对顶层、宏、器件、实际源文件。排查 Error、Critical Warning 和意外裁剪。新模块须出现 ROUTE_PASS、PR_VERIFY_PASS 和 CAP_CHECK |
| `timing.rpt` | setup、hold 均满足，检查脉宽、未约束路径和时钟。对新增时钟、跨域例外逐一解释 |
| `route.rpt`、`drc.rpt` | 可布线网络全部完成，路由错误为 0，无 DRC Error。审查其余警告 |
| `module.sha256` | `verify-module` 重新计算基线文件和模块文件的完整清单。记录基线与 Stage 2 摘要，核对可信部署记录。校验成功只能确认文件相符 |

本机这份基线的初始 ADD 与本指南的 XOR1 实现均报告 22 条 `REQP-1858`，位于 PCIe 桥的 BRAM。检查 `drc.rpt` 中每条警告的实例路径，确认有无新增项。两份 `timing.rpt` 均有 1 个带 false path 约束的输入缺少 input delay，未约束内部端点为 0。更改时钟或 IO 后须重新审查，不能沿用旧结果。

| 输出 | 应当如何使用 |
|---|---|
| `build/field/xor_v1/masw_tandem2.bit` | 本轮上电后首次接管的唯一输入。保留目录名及校验记录 |
| `build/field/xor_v1/update.bit` | 专供已运行设计的局部更新，需要停流、隔离与独立验证。这里没有验证热更新 |
| 用户目录中生成的 `masw_tandem1.bit` | 构建副产物。不得据此替换现有 Flash 基线 |

异机交付时保留版本、RTL、宏、寄存器约定、主机测试、日志、报告、模块目录和基线清单。上述 `verify-module` 需要同一基线文件及 `module.sha256` 所列文件。若只有 Stage 2 而缺少可核对的来源，停止上板。

## 通过 MCAP 首次加载

以下仅适用于已获上板授权、独占设备、使用原生 `10ee:9048` 的 Linux 环境。软件工具不会替你判定板上实际基线。先根据物理插槽、启动记录和 `base.sha256` 证明配对。**板上已有运行中的 Stage 2 时，不能再次发送 tandem2。** 首次接管和运行期更新不同。更换应用时若没有经过验证的热更新流程，安排停流、释放驱动并按该板维护流程重新从配套 Stage 1 启动。来宾重扫或重启进程不能替代这一步。

### 1. 只读检查

从工作区根目录执行。用实际目标的完整 BDF 替换示例地址。禁止在隔离阶段绑定 XDMA 或读写 BAR。若节点已绑定或有人正在用，先核对其状态和所有者。

```bash
lspci -Dnn -d 10ee:9048
BDF=0000:13:00.0
lspci -Dnnk -s "$BDF"
sudo python3 field/host/status.py --bdf "$BDF"
```

`0x35c=0x6d617377` 表示 masw 系列。KU3P IDCODE 正常为 `04a63093`，首次申请 MCAP 访问前可能为 0。单凭标识无法判断基线。Design Switch=1 时只检查已运行模块。若为 0，须同时确认本次启动无失败、中止或重复传输。MCAP 错误、溢出或状态不明时停止。

### 2. 准备 XVSEC 并核对

要用与内核匹配的 [XVSEC 和 xvsecctl](https://github.com/Xilinx/dma_ip_drivers/tree/a918c5196a09f95756af244a607d543d9dce5bfb/XVSEC/linux-kernel)。驱动不随技能分发。下例假设模块已安装，且操作不会影响其他端点。已加载时先核实设备节点，无需全局卸载。保持同一 Bash 会话。`-b` 取十六进制总线号，`-F` 取设备号。该工具按总线和设备定位，遇到跨域重号、多功能歧义或无法唯一匹配时停下。

```bash
NAME=xor_v1
unset xv target
if [[ $BDF =~ ^0000:([0-9a-f]{2}):([01][0-9a-f])[.]0$ ]]; then
    xv=(-b "0x${BASH_REMATCH[1]}" -F "0x${BASH_REMATCH[2]}")
    sudo python3 field/host/status.py --bdf "$BDF" --expect waiting &&
        sudo modprobe xvsec && sudo udevadm settle &&
        sudo xvsecctl "${xv[@]}" -l &&
        sudo xvsecctl "${xv[@]}" -c 0x1 -d &&
        target="$BDF/$NAME"
fi
```

检查支持 MCAP v1、VSEC ID 1、无占用、Error 和 FIFO Overflow 均为 0、Design Switch=0。若 ID 尚未锁存，需有可靠的板卡映射及启动记录。`status.py` 只读，不会申请 MCAP 或修改配置空间。

### 3. 只发送一次

确认选定模块与上一步一致、已签核、设备仍然空闲且本次启动尚未发过 Stage 2，才执行下块。任一步失败均停止，不重发。若目标变更，回到只读检查。

```bash
checked=${target:-}
unset target
(
    set -eo pipefail
    test -n "$BDF" && test "$checked" = "$BDF/$NAME" && test "${#xv[@]}" -eq 4 || exit 1
    test "${BDF#*:}" = "${xv[1]#0x}:${xv[3]#0x}.0"
    make -C field verify-module NAME="$NAME"
    log=$(mktemp "$PWD/build/field/$NAME/mcap-XXXXXXXX.log")
    sudo python3 field/host/status.py --bdf "$BDF" --expect waiting
    sudo xvsecctl "${xv[@]}" -c 0x1 -p "$PWD/build/field/$NAME/masw_tandem2.bit" 2>&1 | tee "$log"
    grep -q 'FPGA configuration successful' "$log"
    sudo xvsecctl "${xv[@]}" -c 0x1 -d
    sudo python3 field/host/status.py --bdf "$BDF" --expect running
)
```

检查退出码、完整日志、Design Switch 从 0 到 1 和错误位。若返回不确定，先只读查状态并保留现场。成功后关闭配置访问，确认无冲突并按 `guide stage2-test` 接管。

## 验证 AXI-Lite、DMA 和 MSI

仅在已确认 Stage 2 正确接管、设备可独占、用户寄存器布局已知的情况下执行。以下假设保留了上节的 `BDF`，在工作区根目录操作。用户设计若更改了接口，先适配 [check.py](host/check.py) 中的 ID、寄存器、帧长、参考模型和事件协议。

### 绑定并确认设备

需要匹配运行内核的 [XDMA Linux 驱动](https://github.com/Xilinx/dma_ip_drivers/tree/a918c5196a09f95756af244a607d543d9dce5bfb/XDMA/linux-kernel)。先检查 `lspci -Dnnk -s "$BDF"` 和模块占用。在单卡环境中，若已安装驱动、尚未加载，且加载不会接管其他设备，可以执行下列命令。已绑定时跳过加载，不卸载其他任务正在使用的全局模块。

```bash
sudo python3 field/host/status.py --bdf "$BDF" --expect running &&
    sudo modprobe xdma interrupt_mode=1 poll_mode=0 &&
    sudo udevadm settle
```

`interrupt_mode=1` 指定 MSI，`poll_mode=0` 让 DMA 完成走中断。检查现有参数，已加载的模块不会因为重复 modprobe 自动换模式。核对 `/dev/xdmaN` 到实际 BDF 的映射，以下 0 为示例。

```bash
lspci -Dnnk -s "$BDF"
cat /sys/module/xdma/parameters/{interrupt_mode,poll_mode}
ls -l /sys/class/xdma/
device=/dev/xdma0
for s in user control h2c_0 c2h_0 events_0; do
    readlink -e "/sys/class/xdma/${device##*/}_$s/device"
done
```

### 运行所选应用的验收

`--confirm-image xor` 只对应本指南的 STREAM_XOR。已运行 ADD、SUB 或 MUX 时按实际模块选 `add`、`sub` 或 `mux`。示例工具会先校验设备、驱动、masw 和模块 ID。不要用其他模块的身份绕过检查。三项按顺序运行，遇错即停。

```bash
args=(--bdf "$BDF" --device "$device" --confirm-image xor)
sudo python3 field/host/check.py "${args[@]}" registers &&
    sudo python3 field/host/check.py "${args[@]}" dma &&
    sudo python3 field/host/check.py "${args[@]}" msi --count 100
```

1. 寄存器测试写入边界值，读回运算结果，再恢复原操作数。确认 BAR0 为用户区、BAR2 为 XDMA 控制区。VPD 产品名 `masw FPGA Accelerator` 在接管后可读，来宾是否显示该名称还受枚举时机和 PCI ID 库影响。
2. DMA 测试并发收发 4096 字节，先提交 C2H 读取，防止环回缓存受背压堵住 H2C。ADD、SUB、MUX 逐字节回环。XOR1 设置掩码 `0x01220344`，主机按小端字节序生成参考结果并恢复掩码。对新算法至少校验输出长度、内容、包尾和重复运行。要证明 DMA 中断可达，可在 `poll_mode=0` 时比较单独执行 dma 前后的 `grep xdma /proc/interrupts`。两通道可能共用一次中断。
3. 用户中断测试在每次触发前读 ACK 和本设备的 Linux IRQ 累计值。每次须收到一个 `events_0` 事件，硬件 ACK 加一，IRQ 递增，软件服务后请求撤销。驱动可能重用或变更 IRQ 编号，按 `/sys/bus/pci/devices/$BDF/msi_irqs/` 查。用户测试期间不要并发做其他传输。

## 按现象排查

| 现象 | 首先检查 |
|---|---|
| 找不到 locked.dcp、基线不符 | 用可信的 `KIT` 重新导入空的构建目录。检查是否误把 `build/dfx`、普通 FFT 或另一个部署的 DCP 当成本平台 |
| 仿真通过但功能没变 | 检查是否跑了默认 `sim`、是否仍在综合 examples、宏名是否相同、宿主程序检查的 ID 是否过期。新版本用新 NAME |
| 端口链接失败、PR 检查失败 | 对照 ports.svh 和 locked.dcp，复核分区名、方向、宽度、静态区、Vivado 版本。保留第一条错误，不跳过 PR 验证 |
| MCAP ID 为 0、VPD 为 0 | 先查启动记录、MCAP 能力和 masw 标识。申请 MCAP 前 ID 可能未锁存，接管前应用仍隔离。不要用 BAR 验活 |
| Design Switch 已为 1、传输中止或返回异常 | 停止重发，保留状态和日志。确认应用后走验证，状态不明时先恢复已知的 Stage 1 |
| DMA 卡住或字节数不对 | 检查驱动和通道模式、C2H 是否已提交、ready/valid、帧尾 keep/last、收发长度与缓冲容量。不要只增大超时 |
| 没有硬件 ACK | 核对 link_up、msi_enable、XDMA 用户中断使能、请求保持和复位。检查 ACK 是否被跨时钟域丢失 |
| ACK 增加但 IRQ 不变 | 核对单 MSI 分配、设备与驱动映射、物理与虚拟 PCI 身份及 BAR。`poll_mode=1` 可暂时隔离 DMA 完成中断，用户 IRQ 仍走内核 |
| IRQ 增加但无事件 | 排除同时发生的 DMA 中断，检查 IRQ0 请求与 pending、应用是否过早撤销、events_0 是否被其他进程消费 |

**ESXi 实测。** 物理配置头为 `10ee:9048`，来宾仍是 `dabc:1017`、BAR0 为 2 KiB 时，FPGA ACK 递增但 Linux IRQ 不变。经管理员维护重启，来宾识别为 `10ee:9048`，BAR0 和 BAR2 各 64 KiB。同一 ADD 应用累计 1300 次用户中断全部收到，DMA 中断模式回环通过。该记录支持优先检查直通枚举和资源分配，未确定 ESXi 内部具体失效项。

ESXi 8.0 U3 可用 `lspci -n`、`lspci -n -d | grep -i -A 17 '85:00.0'` 和 `esxcli hardware pci list | grep -i -A 36 'Address: 0000:85:00.0'` 核对，地址按物理插槽替换。仅在确有旧映射时安排维护，确认新设备和直通分配。无需为常规 Stage 2 开发重启宿主或改动中断重映射。

进一步阅读 [AMD UG909 的 Tandem 与 DFX](https://docs.amd.com/r/2024.1-English/ug909-vivado-partial-reconfiguration/Tandem-Configuration-and-Dynamic-Function-eXchange) 和 [PG213 的 Stage 2 加载要求](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Loading-Stage-2-Through-PCI-Express)。
