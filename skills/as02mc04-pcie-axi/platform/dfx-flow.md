# Vivado DFX 编译与局部加载

本章逐步对应 [build.py](build.py) 与 [Tcl 脚本](tcl/)。在工作区根目录用 Bash 执行，目标器件 `xcku3p-ffvb676-2-e`，与随包检查点一致的 Vivado 2025.2。Python 为每个阶段启动独立 Vivado 批处理进程，DCP（设计检查点）在阶段之间传递设计。文中的 Tcl 摘录说明脚本行为，无需手工重放。

## 选择 DFX 编译路径

主题 `dfx-flow`。先区分物理分区、可替换模块和静态平台。静态区固定 PCIe、GT、XDMA、时钟复位、BAR0 寄存器、VPD、隔离和 ICAPE3。可重配置分区（RP）是 [platform_top](rtl/platform_top.sv) 内的实例 `slot`。各可重配置模块（RM）均实现相同的 `user_top` 端口。一次只能在 `slot` 里放一个实现。

| 目标 | Vivado 流程 | 上板方式 |
|---|---|---|
| 编译新 DFX 平台 | 实现静态区和 ADD，导出 `base.dcp` 和 `locked.dcp` | 完整 `add/boot.bit` 经 JTAG 配置 SRAM，恢复 PCIe 枚举 |
| 替换 DFX 用户 IP | 复用锁定静态区，独立综合 RM，装入 `slot`、实现并运行 `pr_verify` | 通过 BAR0 → ICAPE3 发送局部 .bin，PCIe 保持在线 |
| 本例的 Tandem PCIe FFT | 从一份布线结果生成 Stage 1 和 Stage 2。该工程没有 DFX `slot` | 先建立 PCIe，再经 MCAP 加载 Stage 2，见[逐级加载](../examples/pcie_fft/tandem/sequence.md) |

```text
首次平台构建
  XDMA + 静态 RTL + user_top 黑盒 → top.dcp ──┐
  ADD 单独综合 → add/user.dcp ────────────────┴→ 绑定 slot、划 Pblock → linked.dcp
       → 优化、布局、物理优化、布线、签核 → base.dcp ──→ 完整启动镜像 + ADD 局部镜像
                                            └─→ 清空 slot、锁静态布线 → locked.dcp
每个新 RM
  user_top + IP → 独立综合 → user.dcp ──┐
  locked.dcp ────────────────────────────┴→ 填入 slot、实现与签核 → RM/routed.dcp
       → 与 base.dcp 做 pr_verify → 写 slot 局部镜像 → .bin + .json
```

- 只改用户区内部逻辑、寄存器或流水线，端口、资源范围、时钟和静态约束不变，选 `guide dfx-rm`。已有预编译模块且版本匹配时可跳到 `guide dfx-check`。
- 改动静态区、PCIe 配置、分区端口或位置、板级管脚或时钟，选 `guide dfx-base`，重新实现所有需要的 RM。每次新建平台都会产生新 shell ID。
- 现有 RP 只有寄存器接口。需要主机内存高速流时用 `guide tandem` 或独立流工程。当前 FFT 镜像不能接收 DFX 局部包，当前 DFX golden 也不能接收 FFT Stage 2。

## 首次构建 DFX 静态平台

主题 `dfx-base`。使用随包 golden 且只改 RM 时跳过本节。新建平台前，检查 [固定分区接口](rtl/user_stub.sv)、[静态顶层](rtl/platform_top.sv) 和 [XDC](../examples/pcie_axi/constraints/as02mc04.xdc)。如果修改了分区端口，同步调整 ADD 基线、其他 RM 和测试台，避免基线就无法链接。

### 1. 仿真与编译入口

```bash
bash platform/sim/run.sh
python3 -m unittest discover -s platform/host
python3 platform/build.py --out build/new-shell demo
```

`--out` 指向尚未创建的目录。上面 `demo` 是离线构建 ADD 基线并另行实现 XOR。若只需要基线，将最后一个参数改为 `base`，两者选其一。`python3 lab.py demo` 是在线切换测试，会改变板上状态。下文所有相对产物路径从 `build/new-shell/` 算起。

### 2. 分开综合，再合并成初始配置

| 顺序 | 脚本与关键操作 | 产物与检查点 |
|---|---|---|
| 1 | [build.py](build.py) 新建 128 位 shell ID，作为静态顶层参数 | `shell.id` 是本次平台身份，与 32 位用户模块 ID 分开 |
| 2 | [ip.tcl](tcl/ip.tcl) 建立临时 IP 工程，使用 [bridge.tcl](../examples/pcie_axi/bridge.tcl) 配置 XDMA，启用 VPD 所需接口，等待 IP 综合 | `ip.log`、`core/` 下的 XCI 和综合结果 |
| 3 | [rm.tcl](tcl/rm.tcl) 将 `platform/rm/add/` 单独综合为 `user_top` | `add/rm.log`、`add/user.dcp` |
| 4 | [static.tcl](tcl/static.tcl) 读 XCI、静态 RTL 和板级 XDC，使用空壳 `user_top` 综合 `platform_top` | `static.log`、`top.dcp`，`slot` 此时尚未放入 ADD |
| 5 | [base.tcl](tcl/base.tcl) 打开顶层，处理 VPD，标记 RP，插入 ADD，划分 Pblock 并加载 ICAP 时序约束 | `base.log`、`linked.dcp`，此时初始逻辑已齐全，尚未布线 |

分区的关键 Tcl 如下。约束对象是实例 `slot`。所有 RM 都使用同一个边界和物理区域。

```tcl
set_property HD.RECONFIGURABLE true [get_cells slot]
read_checkpoint -cell slot add/user.dcp
create_pblock pblock_slot
add_cells_to_pblock [get_pblocks pblock_slot] [get_cells slot]
resize_pblock [get_pblocks pblock_slot] -add {CLOCKREGION_X2Y2:CLOCKREGION_X2Y2}
set_property SNAPPING_MODE ON [get_pblocks pblock_slot]
```

[vpd_cap.tcl](tcl/vpd_cap.tcl) 在链接后设置 PCIe 硬核能力链。[icap_status.tcl](tcl/icap_status.tcl) 对 AVAIL、PRDONE、PRERROR 的第一级同步寄存器设置 4 ns 数据路径预算。配置端口的 62.5 MHz 时钟来自 250 MHz 同源分频，数据和握手路径仍参与时序分析。

### 3. 先实现完整基线，再锁定静态区

[route.tcl](tcl/route.tcl) 依次执行 `opt_design → place_design → phys_opt_design → route_design`，保存 `routed.dcp`，再由 [signoff.tcl](tcl/signoff.tcl) 生成时序、资源、布线和 DRC 报告。**存在 routed.dcp 并不代表签核通过**。成功返回后 `base.tcl` 才执行以下操作。

```tcl
write_checkpoint base.dcp
update_design -cells slot -black_box
lock_design -level routing
write_checkpoint locked.dcp
```

- `base.dcp` 保留已布线的静态区和 ADD，供完整镜像生成和后续兼容性比较。
- `locked.dcp` 留空用户分区，锁住已实现的静态布局布线，作为每个新 RM 的起点。它不是可下载的启动镜像。
- `platform.json` 保存 shell ID 以及两份 DCP 的 SHA-256。连同 `shell.id` 一起保存。两份 DCP 的职责不可互换。

### 4. 导出并验收

[images.tcl](tcl/images.tcl) 从 `base.dcp` 核对 VPD，生成完整 `add/boot.bit`、SPIx4 启动文件 `add/golden.mcs` 和 ADD 局部镜像。构建不会给板卡编程。选择 `demo` 时接着在 `xor/` 执行独立 RM 流程。

```bash
python3 lab.py report build/new-shell
grep -E '^(VPD_CHECK|IMAGE_PASS)' build/new-shell/add/images.log
cat build/new-shell/platform.json
```

检查基线 ROUTE_PASS、四条 VPD_CHECK 与 IMAGE_PASS add。若构建了 XOR，另执行 `python3 lab.py report build/new-shell/xor` 并检查 PR_VERIFY_PASS。签核标准见 `guide signoff`。保留新平台的文件集，后续继续使用同一个 `--out`。不要覆盖发行版的 `build/dfx`。

## 复用静态区编译 DFX 用户模块

主题 `dfx-rm`。以下用工作区原始 MUL1 模板举例。只编译用户模块时，Vivado 仍会打开含静态区的完整设计，在锁定静态布线的条件下实现新配置，并检查整个设计的时序。

### 1. 在工作区选择一条路径

**随包平台。** 编辑 `ip/rtl/`、`ip/tb.sv` 和 `ip/check.py`。保持 `user_top` 端口不变，局部偏移 0 的只读模块 ID、构建参数和主机检查值一致。示例测试台适用于原始 MUL1。

```bash
python3 lab.py verify
bash ip/sim.sh
python3 lab.py build mul_v1 0x4d554c31
python3 lab.py report build/dfx/mul_v1
```

**自建平台。** 用生成该平台时的同一输出根目录。以下命令将 SUB 编译进 `build/new-shell/sub_v1/`，需先完成该平台构建和对应仿真。

```bash
python3 platform/build.py --out build/new-shell module sub_v1 0x53554231 platform/rm/sub
python3 lab.py report build/new-shell/sub_v1
```

每版使用新目录名，保留失败现场。名称不使用保留的 add、core，用户 ID 不得占用 ADD 的 0x41444431。以下以 `build/dfx/mul_v1/` 为当前 Vivado 运行目录。Bash 命令仍从工作区根目录执行。

### 2. 独立综合用户逻辑

[build.py](build.py) 核对父目录 `platform.json` 与 `shell.id`、`base.dcp`、`locked.dcp` 的一致性。随包 `lab.py` 路径还会检查固定发行版。随后 [rm.tcl](tcl/rm.tcl) 按文件名读入 RTL 目录顶层的 .sv 和 .v 文件。

```tcl
synth_design -mode out_of_context -top user_top -part xcku3p-ffvb676-2-e -include_dirs $sources
write_checkpoint user.dcp
```

独立综合（OOC）只建立模块网表，无需重新综合 XDMA。检查 `rm.log` 中的黑盒、端口、截断、锁存和资源推断。嵌套目录、.xci、额外时钟与约束需自行接入流程。
例如原始 MUL1 的 `rdata` 按地址组合读出，由静态区在读脉冲结束时采样。综合可能提示 `rd` 无负载。确认接口仍保留且没有依赖读脉冲的副作用，再判断此提示是否符合设计。

默认 `ip/rtl` 还导出 `user_funcsim.v`，在实现前以同一 `ip/tb.sv` 检查综合网表。失败时停止，单独重放用 `bash ip/sim.sh build/dfx/mul_v1/user_funcsim.v`。外部 `--rtl` 目录与 `platform/build.py module` 跳过这一自动步骤，需要单独安排对应测试。功能网表验证不包含布线延迟。

### 3. 将网表装入 RP，完成实现和兼容性检查

[module.tcl](tcl/module.tcl) 的实际顺序如下。每个新模块都从同一 `locked.dcp` 开始，不从上一个 RM 的实现继续修改。

```tcl
open_checkpoint ../locked.dcp
read_checkpoint -cell slot user.dcp
source $src/tcl/route.tcl
close_design
pr_verify -full_check ../base.dcp routed.dcp
```

- `read_checkpoint -cell slot` 将新网表插入空分区。接口不匹配时核对模块名、引脚名、方向和位宽。
- [route.tcl](tcl/route.tcl) 执行优化、布局、物理优化和布线，保存本模块的 `routed.dcp`。检查 Pblock 局部资源和跨分区路径，按 250 MHz 用户时钟与其余时钟共同签核。若日志报告 Pblock 上下边缘受布线限制，检查工具推断的 PROHIBIT 区域和分区利用率。不要在单个 RM 中移动锁定静态区或重划边界。
- `pr_verify -full_check` 比较含 ADD 的完整基线和含新 RM 的已布线配置，检查两种配置的静态实现兼容性。比较对象必须是 `base.dcp` 和本次 `routed.dcp`。它不验证算法结果。参考 [AMD UG909 的兼容性检查](https://docs.amd.com/r/en-US/ug909-vivado-partial-reconfiguration/Design-Compatibility-Checks-in-Vivado-Software)。
- 只有 `module.log` 出现 ROUTE_PASS 与 PR_VERIFY_PASS、进程成功且无阻断性诊断，才进入 `images.tcl`。打包和上板见 `python3 lab.py guide dfx-check`。

**如何判断 HDPRVerify-38。** 本例 `base.tcl` 在锁定之前保存完整 `base.dcp`，所以比较时可能出现 `unlocked static: ../base.dcp` 的 INFO。检查消息所指的文件、替换配置确实从 `locked.dcp` 实现、最终 Vivado 报告两个检查点 compatible 并输出 PR_VERIFY_PASS。若未锁定的是替换配置、报告存在静态差异或没有兼容结论，先停止打包和上板，回查实现来源。

## DFX 签核、打包与在线加载

主题 `dfx-check`。先区分新生成的设计和预编译发布包。随包平台可用 `python3 lab.py verify` 检查 14 个文件及 BIT/MCS 一致性，历史签核见[验证记录](golden-validation.md)。它不会给后续新编译的用户模块做兼容性签核，也不会读取板卡。

### 1. 核对本次构建证据

以下命令针对新编译的 MUL1。自建平台和其他模块替换为实际路径与名称。

```bash
python3 lab.py report build/dfx/mul_v1
cat build/dfx/mul_v1/mul_v1.json
sha256sum build/dfx/mul_v1/mul_v1.bin
wc -c build/dfx/mul_v1/mul_v1.bin
```

| 证据 | 验收条件 | 失败时先查 |
|---|---|---|
| `rm.log` 和模板网表仿真 | 综合成功，模板网表通过与 RTL 相同的预期结果 | 端口、源文件顺序、推断逻辑、复位及流水线延迟 |
| `module.log`、`timing.rpt`、`route.rpt`、`drc.rpt` | ROUTE_PASS，setup、hold 和脉宽通过，无缺失时钟或未约束内部端点，全部布通，无 DRC 错误 | `guide signoff`，先查违例路径与分区内资源 |
| `module.log` | 替换模块必须有 PR_VERIFY_PASS | 两个父 DCP 是否同源、`slot` 接口是否改变、静态布线是否锁定 |
| `images.log`、同名 .bin/.json | IMAGE_PASS、打包进程成功、文件名、字节数、摘要、shell ID 和模块 ID 匹配 | 先确认原始实现成功，再查打包，不手工修改清单绕过检查 |

[build.py](build.py) 对 Vivado 非零退出、行首 ERROR 或 CRITICAL WARNING 中止。每个阶段只在前一阶段成功后运行。查看最新失败阶段日志，不要把单个 PASS 或目录中遗留的 bit 当作全部流程完成。

**怎样读一次报告。** 以 [MUL1 验证记录](golden-validation.md) 为例，250 MHz 下 WNS +0.334 ns、WHS +0.010 ns，40,327 条可布线网络全部完成。共享 XDC 对 PERST# 和 7 路 LED 设置了例外，所以本例可能显示 `no_input_delay=1`、`no_output_delay=7`。应展开对应条目核对路径和例外，同时确认 `no_clock=0`、`unconstrained_internal_endpoints=0`。不同平台或新增 I/O 必须重新检查，不能照抄这些计数。

### 2. 分清三个下载文件

[images.tcl](tcl/images.tcl) 在基线打开 `base.dcp`，在替换模块打开它自己的 `routed.dcp`。检查 `slot` 仍为可重配置分区。完整启动文件只从 ADD 基线导出。

| 产物 | 生成方式与去向 |
|---|---|
| `add/boot.bit` | 压缩、关闭逐帧 CRC，以 `write_bitstream -no_partial_bitfile` 导出完整静态区与 ADD，供 JTAG SRAM 加载 |
| `add/golden.mcs` | 从完整 boot.bit 生成的 SPIx4 启动文件。持久写入另按 `guide flash` 执行 |
| `模块名.bin` 配 `模块名.json` | 关闭压缩、打开逐帧 CRC，`write_bitstream -cell slot -bin_file` 同时生成局部 .bit 和 .bin。主机工具只发送原始局部 .bin |

[主机打包工具](host/dfx.py) 记录 128 位 shell ID、32 位模块 ID、长度与 SHA-256。基线 ADD 标为 `origin=baseline`，其余替换镜像为 `origin=pr_verify` 且 `pr_verified=true`。模块 ID 来自构建参数，工具不会从 RTL 推导它。传到上板机时保持 .bin 与 .json 同目录并保留可信来源及相应自检脚本。

### 3. 确认运行的是正确的 DFX 平台

板卡需已运行匹配的完整 DFX 镜像。若当前是 Tandem FFT，先按 `guide tandem-fault` 的恢复流程完成整卡切换。对已知的 DFX 端点核验 BDF、驱动空闲、BAR0 已启用、签名 0x44465831、板上 shell ID 与本次平台一致、链路和 ICAP 可用且没有隔离、忙或错误。

- 随包平台按 `python3 lab.py guide status` 只读检查，按 `python3 lab.py guide load` 使用 `lab.py load mul_v1` 和 `ip/check.py`。先跑检查，再决定是否切换。每次切换都会清空用户区状态。
- 自建平台用本次完整的 `build/new-shell/add/boot.bit` 和本次清单。下列以自建 SUB 为例，先用实际 BDF 检查平台。随包 `lab.py` 仍只接受原始 golden。

```bash
read -rp '已核实的完整 DFX BDF: ' BDF
cat build/new-shell/shell.id
sudo python3 platform/host/dfx.py status --bdf "$BDF"
```

确认身份匹配且可以重置当前用户区后，再执行加载与功能检查。

```bash
sudo python3 platform/host/dfx.py load --bdf "$BDF" --manifest build/new-shell/sub_v1/sub_v1.json --timeout 30
sudo python3 platform/host/dfx.py selftest --bdf "$BDF"
```

### 4. 主机与 FPGA 如何完成局部重配置

1. 主机检查清单与板上身份，向 BAR0 0x08 写 1。静态区隔离并复位 `slot`，清计数和历史状态，PCIe 保持枚举。
2. 主机把 .bin 按大端 32 位字提交到 0x0c，每 256 字复查状态。[icap_port.sv](rtl/icap_port.sv) 逐字握手，按字节反转位序，经 62.5 MHz ICAPE3 送入配置逻辑。
3. 等待本次新的 PRDONE 上升沿，无 PRERROR、无挂起配置字。核对 0x10 计数为二进制长度除以 4，才向 0x08 写 2 请求解除隔离。
4. 读取 0x100 核对模块 ID，再用该 IP 的主机向量验证功能。传输成功、身份匹配和算法正确各自都要验证。保留最终驻留模块记录。

配置中断、超时或解除隔离后身份不符时保存状态和日志，停止继续加载。按 `guide recover` 处理，避免清掉粘滞错误。若需恢复自建 ADD，使用同一新平台的 `add/add.json`，不能混用发行版 ADD。
