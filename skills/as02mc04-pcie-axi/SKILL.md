---
name: as02mc04-pcie-axi
description: 在 AS02MC04 / XCKU3P FPGA 上快速验证其他项目的 Verilog 或 SystemVerilog IP。使用内置 golden bit、布线检查点、寄存器模板和 Linux 主机工具，独立编译 DFX 用户模块并通过 PCIe 在线加载。也适用于 XDMA BAR0 到 AXI4-Lite 访问、masw VPD、JTAG 临时部署及板载 SPI Flash 启动。
---

# AS02MC04 上的 IP 验证

默认复用已布线的 PCIe 平台。将目标 IP 接到固定的 `user_top` 寄存器接口，先仿真，再编译和验证用户分区。
板卡型号为 AS02MC04，器件为 `xcku3p-ffvb676-2-e`。适合 250 MHz 同步逻辑、控制寄存器和小批量测试向量。
DMA 数据流、板外引脚、其他时钟及裸 AXI 从端口需要单独适配。先确认目标 IP 的端口、时序和参考输出。

## 快速开始

从本文件所在目录运行，或把 `lab.py` 换成它的绝对路径。已有工作区时直接复用。
在目标项目选择新的子目录，避免修改安装目录。以下示例在 skill 的同级创建工作区。

```bash
python3 lab.py init ../ip-lab
cd ../ip-lab
python3 lab.py verify
```

初始化只需 Linux 和 Python 3.6+ 标准库。它会校验并复制[内置 golden](assets/golden/SHA256SUMS)、
检查点和主机工具，创建可编辑的 `ip/`。工作区可独立移动，安装目录可只读。
已有对应平台的板卡可直接运行预编译示例，无需 Vivado、JTAG 或 XDMA 内核驱动。
无板卡时可以先跑主机单测，有 XSim 时继续跑模板仿真。

```bash
python3 -m unittest discover -s platform/host -p 'test_*.py'
bash ip/sim.sh
```

## 按任务选择路径

1. **确认硬件**。核对实际 PCI 地址、板卡和驱动占用。不要从示例推断 BDF。按[快速验证流程](platform/quickstart.md)
   运行 `lab.py status` 检查平台 ID。若尚未安装 golden，按[首次部署](platform/README.md)使用
   `build/dfx/add/boot.bit` 临时加载到 SRAM。常规 IP 测试无需改写 Flash。
2. **跑通示例**。有权切换用户区且当前为 ADD 时，执行 `lab.py demo`，验证 ADD → XOR → ADD。
   免编译测试 IP 可执行 `lab.py load mul`、`ip/check.py` 并切回 ADD，每条命令都需要指定 BDF。
   切换会重置用户状态。只需排查状态时停在只读检查。仅对确认过的 VMware 旧映射添加 `--allow-legacy-id`。
3. **接入目标 IP**。从[模板](platform/starter/rtl/user_top.sv)出发，修改工作区 `ip/rtl`、`ip/tb.sv` 和
   `ip/check.py`。保留分区端口、字节写使能和偏移 0 的只读模块 ID。用项目的参考模型或已知向量校验实际输出。
   在工作区执行 `bash ip/sim.sh` 及 `python3 lab.py build 模块名 模块ID`。每轮使用新的输出名。默认模板会在布局前复用同一测试平台检查综合后网表。
4. **上线并验证**。确认时序、DRC、布线和 `pr_verify` 通过。按[快速验证流程](platform/quickstart.md)执行
   `lab.py load` 和 IP 自检。区分仿真、上板传输和功能结果。报告平台 ID、模块 ID、测试覆盖和最终驻留模块。
   看到隔离、忙或错误时按[主机故障处理](platform/host/README.md)保留诊断，停止继续加载。

## 需要其他功能时

- [平台接口、BAR0 地址与全量构建](platform/README.md)适用于自定义分区或静态逻辑。全量重建会更换平台 ID，
  需要成套更换平台和局部镜像。不要将完整 bit 当作局部镜像加载。
- [masw VPD 和 Flash 流程](platform/golden.md)说明原生枚举、配置空间读取、备份、写入和重载。
  只有用户授权持久写入时才操作 Flash。先核实线缆、启动模式、JEDEC、双份完整备份和 SRAM 功能。
- [基础 PCIe 到 AXI4-Lite 样例](examples/pcie_axi/README.md)适用于验证原生 AXI 从设备。
  它使用另一份完整设计和 C 主机工具，签名与 DFX 不同。参考[引脚表](as02mc04/1.0/part0_pins.xml)和[样例验证记录](examples/pcie_axi/validation.md)。
- [实板验证记录](platform/golden-validation.md)说明已测范围和虚拟化限制。

调用本 skill 时尽量启用子代理，优先选择 `gpt-6.1-sol`，不可用时使用默认模型。
可并行审查接口、仿真和时序。由主代理统一协调同一块板卡和同一 Vivado 会话。
