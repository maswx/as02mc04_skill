# AS02MC04 FPGA 开发流程

从含 `lab.py` 的目录运行。用 `python3 lab.py guide 主题` 单独读取下表中的一节。列出主题可省略参数。
文中的 `build/` 路径均相对于当前工作区。新工作区和安装目录的区别见[快速开始](quickstart.md)。

| 主题 | 本阶段要解决的问题 | 留给下一阶段的依据 |
|---|---|---|
| `plan` | 改哪一层，能否复用现有镜像 | 工程类型、数据格式、验收向量 |
| `rtl` | 谁在何时接收数据，何时复位 | 接口、时钟、寄存器或帧定义 |
| `sim` | RTL 与参考模型是否相符 | 仿真日志、错误向量或原始回传 |
| `build` | 哪些文件参与综合、实现 | 本次构建目录、检查点与镜像 |
| `signoff` | 是否满足时序、布线、兼容性要求 | 签核报告与镜像身份 |
| `deploy` | 如何装载并独立验证结果 | 设备、功能实测与驻留状态 |
| `debug` | 哪个环节最先出现异常 | 定位证据和恢复入口 |

## 选择工程和交付边界

先确定输入从哪里来、每次传多少、输出如何判对，再选择工程。以下命令在工作区根目录执行。

| 改动 | 最少需要做的工作 |
|---|---|
| 已有 masw Stage 1，开发 H2C、C2H、AXI-Lite 或用户 MSI | 从 [Stage 2 指南](../field/README.md) 和 `guide stage2` 开始，导入部署基线，复用静态区 |
| 只读已有报告、调幅调频、改网页 | 读已有报告或在线调参无需重建。修改 `examples/pcie_fft/host/` 后运行主机测试，若改了 HTML 模板则重新生成报告并重启读取它的服务 |
| 已有 golden，接口适合少量 32 位寄存器 | 改 `ip/`，用预置的静态检查点构建局部模块。只测试内置 ADD/XOR/SUB/MUL 时连局部编译也可跳过 |
| 改 DFX 静态逻辑、VPD ROM、分区边界或时钟 | 改 `platform/`，新建平台，重建配套模块。原 `lab.py` 仍固定校验发行版 |
| 需要独立整片 AXI4-Lite 从设备 | 改 `examples/pcie_axi/`。此工程独立生成完整 bit，DMA 流端口空闲 |
| 独立工程的主机 RAM 大块双向搬运 | 从 `examples/pcie_fft/` 的 AXI-Stream 工程派生。选单镜像或 Tandem，修改数据通路后重新实现所选工程 |

把接口约定写在 RTL 端口旁或测试中。记录数据位宽、符号、字节序、定点缩放、延迟或完成条件、帧尾和允许误差。
例如 FFT 验收可以用 37 kHz 整频点检验峰值，用 183.25 kHz 检验泄漏与全部复数频点。只看峰值会漏掉相位、符号和输出顺序错误。

离线文件核验用 `python3 lab.py verify`。检查工具可用性用 `command -v vivado xvlog xelab xsim` 和 `vivado -version`。
预编译 DFX 的主机测试无需 Vivado。生成工程和编译在可写工作区完成，`init` 只复制当时的源码，旧工作区的本地修改应先对比再同步。

## 设计接口与约束

masw 用户分区按 `guide stage2-rtl` 实现。BAR0 从 0 开始，H2C、C2H 和 MSI 均直接进入 user_top。

**DFX 寄存器。** 从 [user_top 模板](starter/rtl/user_top.sv) 出发，在工作区编辑 `ip/rtl/`，以 [user_stub.sv](rtl/user_stub.sv) 为分区端口约定。
`clk` 为 250 MHz，`resetn` 同步低有效。隔离时逻辑被复位，解除隔离后不要依赖上一模块的状态。
`addr` 是相对 BAR0 0x100 的字节偏移。按 4 字节对齐，偏移 0 返回只读 32 位模块 ID，保持 RTL、构建参数和 `ip/check.py` 一致。
写入在 `wr` 有效沿按 `wstrb` 更新各字节，组合 `rdata` 在读脉冲结束时被采样。长运算先寄存输出。

例如可变延迟 IP 可把参数放在 0x04/08，结果放在 0x0c，控制和状态放在 0x10/14。
定义 start 如何锁存输入、busy 时重复启动如何处理、done 如何清除。主机写参数后启动，带超时等本次 done，再读结果。
相邻测试的结果可能相同，不能只等结果值变化。上述偏移为设计示例，现有 MUL1 只有 ID、参数和结果。

**原生 AXI4-Lite。** 从 [axi_lite_regs.sv](../examples/pcie_axi/rtl/axi_lite_regs.sv) 替换从设备。
AW 和 W 要能任意先后到达，接齐再提交一次写入。B/R 在背压期间保持响应和数据。同步更新地址白名单、C 工具和仿真。
实际板卡上不主动发非法 MMIO，错误响应在仿真中检查。

**AXI-Stream。** [顶层](../examples/pcie_fft/rtl/pcie_fft_top.sv)连接 XDMA，[帧逻辑](../examples/pcie_fft/rtl/fft_stream.sv)实现收帧、配置、送数和回传。
仅在 `TVALID && TREADY` 时前进，停顿期间保持数据、TKEEP、TLAST。FFT 每帧输入 128 拍、输出 256 拍，每拍 32 字节。
先缓存整帧，允许主机阻塞写完成后再提交读。若改成边收边发，应一并设计接收描述符提交顺序和缓冲容量，防止两个方向互相等待。
更改点数或位宽时同步修改 `fft.tcl`、计数器和 RAM、拆包与符号扩展、测试台、主机读写长度、参考模型和网页的频轴与归一化。

**时钟和管脚。** 共享 [板级 XDC](../examples/pcie_axi/constraints/as02mc04.xdc) 把 T7/T6 作为 100 MHz 差分参考时钟，A9 为 PERST#。
用户逻辑取 XDMA 输出时钟和复位，按 4 ns 检查。Tandem 版移除了 LED 管脚并约束 Stage 1 复位缓冲。
增加时钟、管脚或 CDC 时先核对[引脚表](../as02mc04/1.0/part0_pins.xml)、时钟关系和复位释放，再检查同步器或异步 FIFO。不要用宽泛的 false path 隐藏未处理的跨域路径。

## 仿真和参考模型

masw Stage 2 用 `guide stage2-sim` 和 `make -C field sim-user`，显式指定 RTL、测试台和宏。

按改动范围选择命令，先跑便宜的主机和接口测试。下列命令都不访问板卡。

| 验证对象 | 工作区命令 | 关注结果 |
|---|---|---|
| 平台主机程序 | `python3 -m unittest discover -s platform/host` | 清单、错误路径、模拟 MMIO、启动镜像 |
| DFX 用户 IP | `bash ip/sim.sh` | `build/ip-sim.*/result.log` 的 PASS 与首个失败向量 |
| 静态区 | `bash platform/sim/run.sh` | `build/dfx_sim/` 下 ADD、XOR、SUB、ICAP、VPD 各自的 result.log |
| 独立 AXI | `make -C examples/pcie_axi sim host` | 从设备握手、字节写、背压、BRAM、复位及 C 工具编译 |
| FFT 主机与回放 | `make -C examples/pcie_fft test replay` | 主机单测及已存 XSim 数据，只验证回放路径 |
| FFT RTL + XFFT | `make -C examples/pcie_fft sim` | `build/fft_sim/vivado.log` 的 `PASS: FFT AXIS` 和两帧数值比对 |

自定义 IP 的 `ip/tb.sv` 保持顶层为 `tb`，正常结束输出行首 PASS，错误用 `$fatal`，为握手和整场测试设超时。
先测复位、零值、最大值、符号边界、部分写入，再测连续输入和等待。仿真与主机采用同样的截断、舍入和溢出约定，给随机向量固定种子。
流测试还需检查 TKEEP、短帧、超长帧和首尾背压。异常帧被丢弃时，测试台应验证下一合法帧能恢复。

默认 `lab.py build` 会在综合后用同一测试台跑功能网表，单独重放用 `bash ip/sim.sh build/dfx/模块名/user_funcsim.v`。
这是功能检查，时序看布线后的报告。外部 `--rtl` 目录和直接调用 `platform/build.py module` 都不自动跑模板网表测试。
FFT 的 `preview` 只算 CPU 参考，`replay` 只读已有数据，修改 RTL 后要用 `sim` 重新生成原始结果。

## 综合与实现

只执行选定工程。Vivado 2025.2 需安装 Kintex UltraScale+ 器件支持。脚本调用 Vivado 时可按案例设置 `VIVADO_BIN`，直接运行 XSim 的脚本还需工具在 PATH。
从工作区根目录操作，给每版保留独立输出。原目录有同名工程时优先新建工作区，避免混用旧 DCP、报告或 bit。

| 工程 | 命令或入口 | 数据依赖与产物 |
|---|---|---|
| 预置 DFX 的新模块 | `python3 lab.py build mul_v1 0x4d554c31` 适用于原 MUL1 模板 | `build/dfx/mul_v1/`。自定义 IP 换名称和 ID |
| 新 DFX 平台 | `python3 platform/build.py --out build/new-shell demo` | 新目录，含 ADD 基线和独立实现的 XOR。只生成基线用 `base` |
| 独立 AXI | `python3 lab.py guide axi` 查看 Vivado Tcl 顺序 | `build/pcie_axi/` 下的实现运行和 `build/reports/` |
| FFT 单镜像 | `make -C examples/pcie_fft bit` | `build/pcie_fft/pcie_fft.runs/impl_1/pcie_fft_top.bit` |
| masw Stage 2 | `guide stage2-build`，导入基线后用 `make -C field module` | `build/field/模块名/masw_tandem2.bit` 和 `module.sha256` |
| FFT Tandem | `make -C examples/pcie_fft tandem` | `build/tandem/fft_tandem1.bit` 和同次实现的 `fft_tandem2.bit` |

**DFX 编译链。** [Vivado DFX 编译与局部加载](dfx-flow.md)按实际脚本顺序解释每个检查点。首次实现静态区查 `guide dfx-base`，只改用户模块查 `guide dfx-rm`，打包和兼容性检查查 `guide dfx-check`。
完整基线 `base.dcp` 供比较，锁定静态区 `locked.dcp` 供新模块实现，不要互换。

**FFT 编译链。** 两种设计共享 XFFT 9.1 和 XDMA 4.2。单镜像使用 Vivado 工程运行。[Tandem 逐级加载](../examples/pcie_fft/tandem/sequence.md)的构建依次运行 `tandem/ip.tcl`、`synth.tcl`、`route.tcl`，可按 `top.dcp → opt.dcp → placed.dcp → routed.dcp` 定位最后完成阶段。
构建会成对生成两个阶段。能否只传 Stage 2 取决于板上 Stage 1 与本次构建配套及 MCAP 状态。勿把重新生成的一对镜像拆开与旧版本混用。

## 签核和时序收敛

用 `python3 lab.py report build/tandem` 查看本次实现的原始摘要。masw Stage 2 换成 `build/field/模块名`，DFX 用户模块换成 `build/dfx/模块名`，新平台基线换成 `build/new-shell`，FFT 单镜像用 `build/pcie_fft`，独立 AXI 用 `build/reports`。
摘要只提取对应目录的报告和常用日志，缺失或未知项需回到原报告核查。命令成功仅表示完成提取。随包预编译文件不含实现报告，查[发行版验证记录](golden-validation.md)并核对 `lab.py verify`。

1. **先核对运行。** 检查构建进程退出状态、工具版本、顶层、目标料号、生成时间和本次文件路径。遇错误先看最早失败阶段的 ERROR 或 CRITICAL WARNING，不能以旧 bit 或旧 PASS 代替当前结果。
2. **时序。** 在 `timing.rpt` 或 `timing_summary.rpt` 查 WNS、WHS、WPWS 与失败端点。要求 setup、hold、脉宽无负裕量、失败端点为 0。检查 `no_clock` 和 `unconstrained_internal_endpoints` 为 0，逐项解释例外和 I/O 延时。共享 XDC 对 PERST# 设了例外，不能据此忽略新接口的约束。
3. **布线和资源。** `route.rpt` 中 fully routed 与 routable 数量一致、routing errors 为 0。查 `utilization.rpt` 中的 LUT、FF、BRAM、DSP，DFX 模块还要核对分区可用资源。芯片总余量不能代表分区余量。
4. **DRC。** 查 `drc.rpt` 严重级别与受影响实例。Checks found 包含 Warning 和 Advisory。要求无 Error，审查严重警告及其余异常。对 RAM 写模式提示核对同址同时读写的可达性与预期值。
5. **镜像。** DFX 替换模块要求 `module.log` 的 ROUTE_PASS、PR_VERIFY_PASS，`images.log` 的 IMAGE_PASS 和对应 .json/.bin。基线查 `base.log` 和 `add/images.log`。独立 AXI 查 IMPLEMENTATION_PASS，FFT 查 ROUTE_PASS 和最终 bit，Tandem 保存两个 bit 的配套摘要。

若有时序违例，在新的 Vivado Tcl 会话打开本次 `routed.dcp` 或使用已打开的实现设计，缩小到最差路径。

```tcl
report_clocks
report_timing -delay_type max -max_paths 3
report_timing -delay_type min -max_paths 3
report_clock_interaction
report_cdc -summary
```

先核对起止时钟、跨域同步和时序例外，再看逻辑级数、扇出与布线占比。长组合运算加流水并同步更新 valid 和测试延迟。
分区边界拥塞先缩短组合读路径、核对 Pblock 资源。改接口或静态约束后回到平台构建。修改后重跑受影响的仿真和实现，记录同一目标下的新旧裕量。

## 部署与验收

只在任务包含上板时执行对应分支。先在目标主机核对 `lspci -Dnn`、`lspci -Dnnk -s "$BDF"` 和实际插槽或直通映射。
确认目标独占、已知恢复镜像可用。设备地址、线缆序列号和网页 IP 都只对当次环境有效。下表的主题用 `python3 lab.py guide 主题` 获取。

| 当前状态和目标 | 下一步 | 通过依据 |
|---|---|---|
| 已运行随包 DFX，切换用户逻辑 | `status`，再选 `demo` 或 `load`。通过 BAR0 → ICAPE3 传局部 .bin，保持 PCIe 枚举 | 0x44465831、匹配 shell ID、链路及 ICAP 就绪、无隔离或错误，加载后核对字数、模块 ID 和主机向量 |
| 新装 DFX 或恢复静态平台 | `jtag`，使用本版完整 `add/boot.bit` 临时加载 SRAM | 重扫后确认地址，复核平台 ID 和初始 ADD。自建平台用 `platform/host/dfx.py` 和对应清单 |
| 独立 BAR 示例 | `axi-board`，用该工程的完整 bit 和 C 工具 | BAR0 签名 0x41303450，独占后做寄存器和 RAM 自检。与 DFX 可共用 PCI ID |
| FFT 单镜像 | `dma`，JTAG 加载完整 `pcie_fft_top.bit` | 核对下载记录、XDMA 驱动、收发节点所属 BDF 和每帧结果 |
| masw Stage 2 | `guide stage2-load` 和 `guide stage2-test`，仅在等待接管时发送一次 | 应用 ID、寄存器、按算法比对的输出、IRQ 和 events_0 |
| FFT Tandem | `tandem`，确认匹配的 Stage 1 等待配置，再用 MCAP 发送配套 Stage 2，切换后按 `xdma` 核实通道 | MCAP 成功、Design Switch、FFT1 标识和实测回传。已有可运行 FFT 时可直接测试 |
| 持久化 DFX | `flash`，仅限明确授权写入，核对器件、JEDEC、双备份、SRAM 实测和 MCS | 写后全片比对，重载、重扫、核对身份并复测。冷启动枚举另测 |

完整重配置会中断 PCIe。先停止演示、进程和驱动访问，保存目标与上游桥快照，按对应流程移除、下载和重扫。
`examples/pcie_axi/host/pci_device.py` 只接受未绑定驱动的 10ee:a004 和已确认的旧映射 dabc:1017，不能拿它移除原生 10ee:9048。不要绕过设备检查。
BAR 方案要求目标端点未被驱动占用。DMA 方案在应用配置完成后使用 XDMA 驱动。

验收时分别给出输入、实际输出、参考值和误差。FFT 记录 `source=xdma`、BDF、样本数、收发长度、峰值和全频点校验，网页帧率只衡量逐帧演示。
交接保留工程路径、版本、关键报告、镜像配对信息、测试范围、未通过项、当前模块和服务状态。只做仿真时明确未上板。

## 按现象定位故障

masw 先查 `guide stage2-debug`，区分静态区配对、MCAP、帧格式和中断传递。

从第一处失败开始查。保留对应构建目录、命令、退出码、首条诊断及相邻几行。以下路径从工作区根目录计算。

| 现象 | 最小检查与下一步 |
|---|---|
| `verify` 文件或平台摘要不匹配 | 检查安装包 `assets/golden/` 或工作区 `build/dfx/`。另建同版工作区比较，不更改发行版摘要来跳过检查 |
| XSim 仿真未到 PASS | 先区分编译、展开、运行。查 `xvlog.log`、`xelab.log`、`result.log` 或案例的 `transcript.txt`。仅网表失败时核对全局复位、时钟和仿真库 |
| 综合或实现失败 | `python3 lab.py report 构建目录`，再查对应阶段的日志。工程模式下进一步查看失败运行的 `runme.log`，核对源文件顺序、IP 版本和约束 |
| DFX `pr_verify` 失败 | 核对原始 `base.dcp`、`locked.dcp`、`platform.json` 和分区端口是否同源。不要打包或加载失败的实现 |
| PCI ID 相同但签名不符，或 VMware 仍显示旧 ID | 停止写入，按编程记录、真实插槽、驱动与 BAR 布局复核。仅已确认的旧 DFX 映射可用 `--allow-legacy-id`，该选项不启用 DMA |
| 局部加载中断、隔离、PRERROR | 保留状态，停止加载，见 `guide recover`。先查失败原因，必要时用配套完整镜像恢复 |
| MCAP 不可见或设计已切换 | 核对当前镜像、能力链、Stage 1 来源和直通情况。不要对普通 DFX 或已接管的 Tandem 设计反复发送 Stage 2 |
| DMA 超时或短帧 | 停止请求，检查通道独占、节点与 BDF、驱动日志、输入 4096 B、输出 8192 B 及 TKEEP/TLAST。上一帧未读完会阻止下一帧 |
| 主峰正确但复数误差过大 | 对比 `input.bin`、`output.bin` 与参考值，查端序、实虚部、27 位符号扩展、FFT 方向、缩放和自然序 |
| 网页不刷新 | 检查是否在 `/live` 前台、服务是否启用设备、同源地址和 `/frame` 响应。暂停或失败会保留最后一帧。静态报告不能触发 DMA |

例如只找首条实现错误，可在 Bash 用 `grep -n -m1 -A5 -E '^(ERROR:|CRITICAL WARNING:)' build/tandem/route.log`。
编译未结束时通过进程和日志时间判断进度，避免对同一输出目录重复发起构建。
