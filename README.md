# AS02MC04 FPGA IP 验证平台

在 XCKU3P 上开发寄存器 IP 或高速数据流应用。DFX 路径复用已布线的 PCIe、XDMA 和 ICAPE3，只编译并在线替换用户逻辑。
[Codex skill](skills/as02mc04-pcie-axi/SKILL.md) 已包含 golden、静态检查点、用户模块、主机工具和示例。
旧 DFX 示例可直接使用随包文件。开发与已部署 masw Stage 1 匹配的 Stage 2 需另外取得该部署的基线。

## 开发 masw Stage 2

板卡已固化通用 Stage 1 时，按 [开发指南](skills/as02mc04-pcie-axi/field/README.md) 导入锁定基线，修改 `user_top`、仿真、构建和验证用户镜像。指南以可编程掩码的流式 XOR 为例，涵盖 H2C、C2H、AXI-Lite 与 MSI。初始化工作区后运行 `python3 lab.py guide stage2` 即可开始。

## 快速开始

从本目录运行。将 `./ip-lab` 换成目标项目中尚未创建的目录。

```bash
python3 skills/as02mc04-pcie-axi/lab.py init ./ip-lab
cd ip-lab
python3 lab.py verify
```

初始化和校验只需 Linux 与 Python 3.6+。板上已有匹配的 DFX golden 时可直接运行 ADD、XOR、SUB 和 MUL 四个预编译模块。
首次部署见[平台说明](skills/as02mc04-pcie-axi/platform/README.md)。
按[IP 验证教程](skills/as02mc04-pcie-axi/platform/quickstart.md)核对设备、切换模块和验证输出。

| 工作区入口 | 用途 |
|---|---|
| `ip/rtl/user_top.sv` | 连接被测 IP，定义寄存器和模块 ID |
| `ip/rtl/multiply_ip.sv` | 可替换的三级流水乘法器 |
| `ip/tb.sv` 和 `ip/check.py` | 仿真和 PCIe 实机验证 |
| `build/dfx/add/boot.bit` | 通过 JTAG 临时部署 golden |
| `build/dfx/add/golden.mcs` | 经授权写入 SPI Flash 的配套文件 |

用 Vivado 2025.2 及 Kintex UltraScale+ 器件支持运行仿真、编译用户分区。

```bash
bash ip/sim.sh
python3 lab.py build mul_v1 0x4d554c31
```

## 按需查看开发流程

[FPGA 开发流程](skills/as02mc04-pcie-axi/platform/development.md)说明怎样选工程、设计接口与约束、准备测试向量、仿真、综合、布局布线、签核、上板和定位故障。
在工作区按主题查看当前步骤，两个查询命令均可离线使用。

```bash
python3 lab.py guide
python3 lab.py guide rtl
python3 lab.py guide signoff
python3 lab.py report build/dfx/mul_v1
```

`report` 指向本次实现报告所在目录。它提取时序、布线、DRC 和关键日志行，不代替签核。
需要自行处理 AW/W 等总线信号时，使用[独立 AXI4-Lite 例程](skills/as02mc04-pcie-axi/examples/pcie_axi/README.md)。

## 加载流程

| 工程 | 按步骤查看 | 场景 |
|---|---|---|
| [masw Field Updates](skills/as02mc04-pcie-axi/field/README.md) | `python3 lab.py guide stage2` | 复用匹配的 Stage 1，开发和加载自定义流、寄存器及用户中断 |
| [Vivado DFX 编译与局部加载](skills/as02mc04-pcie-axi/platform/dfx-flow.md) | `python3 lab.py guide dfx-flow` | 首次实现 ADD 基线，或复用锁定静态区编译、验证并加载用户模块 |
| [Tandem PCIe 逐级加载](skills/as02mc04-pcie-axi/examples/pcie_fft/tandem/sequence.md) | `python3 lab.py guide tandem` | 判断是否需要下载 Stage 1，核对 MCAP，发送配套 Stage 2 并验证 XDMA 回传 |

## PCIe DMA 与 1024 点 FFT

[FFT 案例](skills/as02mc04-pcie-axi/examples/pcie_fft/README.md)在主机内存生成正弦波，经 XDMA H2C
送到板上 AXI-Stream FFT，再由 C2H 回传复数频谱。主机逐点校验并生成离线交互界面。
上板支持独立完整镜像或 Tandem PCIe 两阶段配置，使用 Linux XDMA 驱动，现有 DFX golden 保持不变。
按[局域网演示步骤](skills/as02mc04-pcie-axi/examples/pcie_fft/README.md#局域网演示)启动服务后，
打开 `/live` 自动扫频，关闭扫频可手动调节频率和幅度。每帧频谱来自 FPGA 回传的复数数据。

从仓库根目录回放随附的 XSim 结果，只需 Python 3.6+ 和 Make。

```bash
make -C skills/as02mc04-pcie-axi/examples/pcie_fft replay
```

打开输出的 `file://` 地址查看 37 kHz 主峰、波形和频谱。进入初始化后的工作区时，使用
`make -C examples/pcie_fft replay`。将 `replay` 换为 `sim` 可调用 Vivado 重新仿真。

## 使用 Codex

将 `skills/as02mc04-pcie-axi` 完整复制到 Codex 的技能目录，或让 Codex 读取仓库内的
`SKILL.md`。可以这样开始。

> 使用 $as02mc04-pcie-axi，复用板上 masw Stage 1 对应的基线，开发一个由 AXI-Lite 控制的 H2C 到 C2H 流处理模块。先运行用户 RTL 仿真，生成 Stage 2，检查时序和兼容性，暂不上板。

## 文件与验证范围

- [实板记录](skills/as02mc04-pcie-axi/platform/golden-validation.md)列出平台版本、时序和验证边界。
- [产品信息与 Flash](skills/as02mc04-pcie-axi/platform/golden.md)说明 masw VPD、备份、烧录和重载。
  产品序列号为示例值。随包 DFX golden 未启用 Tandem PCIe，冷启动 BIOS 枚举时序未验证。FFT 的两阶段实现见[独立实板记录](skills/as02mc04-pcie-axi/examples/pcie_fft/README.md#tandem-pcie-实板验证)。
- [构建文件清单](skills/as02mc04-pcie-axi/assets/golden/SHA256SUMS)用于检查内置文件。
  Vivado DCP 原件包含构建路径和主机名，复用无需访问原路径。包内没有原板 Flash 备份或 JTAG 日志。
- 保留[项目许可证](skills/as02mc04-pcie-axi/LICENSE)和[板卡文件许可证](skills/as02mc04-pcie-axi/as02mc04/1.0/LICENSE)。
  AMD 工具及 IP 的使用和分发条件请参照相应许可。
