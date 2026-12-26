---
name: as02mc04-pcie-axi
description: 在 AS02MC04 / XCKU3P 上开发、仿真和部署 FPGA IP。用于 masw Stage 2 自定义 RTL、XDMA H2C/C2H、AXI-Lite、MSI 调试、Tandem PCIe Field Updates、FFT、DFX、JTAG 和 SPI Flash。
---

# AS02MC04 FPGA 开发

已有工作区直接在含 `lab.py` 的根目录执行。新项目从本目录运行 `python3 lab.py init ../ip-lab`，再进入 `../ip-lab`。目标目录须在安装目录外且尚不存在。Linux + Python 3.6+ 可离线初始化。目标为 `xcku3p-ffvb676-2-e`，实现使用 Vivado 2025.2。Field Updates 示例用 VCS 仿真，其他工程可用 XSim。

## 已有 masw Stage 1 时优先走 Stage 2

- 开发自定义应用时先看 [Stage 2 开发指南](field/README.md) 或 `python3 lab.py guide stage2`。已有部署的配套开发包可能在仓库根目录 `local/masw-field-kit/`，先核对部署记录和 `base.sha256`。只改用户逻辑时复用锁定基线，缺少 DCP 仍可先写 RTL 和仿真。
- 按需查看 `stage2-rtl → stage2-sim → stage2-build`。端口见 [ports.svh](field/rtl/ports.svh)。`make -C field sim-user` 使用用户代码，`make -C field module` 实现分区。不要把 `lab.py build` 的旧 DFX 输出送到 MCAP。
- 上板查 `stage2-load → stage2-test`，故障查 `stage2-debug`。首次接管使用匹配的 `masw_tandem2.bit`。Design Switch=1 时不重发。用户只要求开发、仿真或构建时，不操作硬件或重写 Stage 1。

## 先选数据通路

| 需求 | 入口和边界 | 按需查询的主题 |
|---|---|---|
| 复用通用 Stage 1，自定义流、寄存器和用户 MSI | [masw Field Updates](field/README.md)，使用匹配的 locked.dcp 构建用户分区 | `field/host/status.py`、`field/host/check.py` |
| 旧 DFX Golden 的小批量向量、寄存器、在线替换 IP | [DFX](platform/quickstart.md) 的 `ip/rtl/user_top.sv`，250 MHz，BAR0 用户区从 0x100 起。复用 golden，只编译分区 | `dfx`、`bar`、`status`、`demo`、`load` |
| 改静态区、分区端口或位置 | [重建平台](platform/README.md)，新 shell ID 配一整套局部镜像 | `shell`、`jtag`、`recover` |
| 需要独立整片 AXI4-Lite 从设备 | [独立 BAR 工程](examples/pcie_axi/README.md)，用 C 工具验证 | `axi`、`axi-board` |
| 独立整片 FFT、动态网页 | [独立流工程](examples/pcie_fft/README.md)，XDMA H2C/C2H 连接 256 位 AXI-Stream。现有 golden 无此通路 | `stream`、`fft`、`tandem`、`dma`、`live` |
| 旧 DFX Golden 的产品信息和持久启动 | [masw 和 SPI](platform/golden.md)，Flash 写入须有明确授权及双备份 | `vpd`、`flash` |

## 编译与加载

- [Vivado DFX](platform/dfx-flow.md) 从 `dfx-flow` 选路径。首次建平台查 `dfx-base`，已有锁定静态区查 `dfx-rm`，兼容性检查、打包和 ICAP 加载查 `dfx-check`。
- [Tandem PCIe 逐级加载](examples/pcie_fft/tandem/sequence.md) 从 `tandem` 判断当前状态，按需查 `tandem-build → stage1 → mcap → fft-stage2 → xdma`。异常查 `tandem-fault`。

## 按任务取上下文

- `python3 lab.py guide` 列主题，`python3 lab.py guide sim` 只取一节。[开发流程](platform/development.md)依次为 `plan → rtl → sim → build → signoff → deploy`，遇错查 `debug`。从当前阶段开始，不必通读或重新初始化。
- `python3 lab.py verify` 校验随包文件。已有实现先用 `python3 lab.py report 构建目录` 查摘要，再按文件和行号定位。避免递归读取 `build/`、DCP、完整日志和内嵌数据的 HTML。
- 同一板卡或 Vivado 会话由一个执行者操作。需要并行审查时只分发相关接口和报告片段。
- 上板前核对当前 BDF、映射、驱动占用和镜像身份。DFX 用 ICAP 加载匹配的局部镜像。Tandem 仅在配套 Stage 1 等待接管时通过 MCAP 发送 Stage 2。两者不可混用。
- 交付时标明实际完成的阶段、验证依据、未测项及板卡最终状态。区分 CPU 预览、仿真回放与 FPGA 实测。
