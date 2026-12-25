# 验证记录：2026-12-25

以下为原工程实测记录。验证时已完成构建、仿真、JTAG SRAM 下载及真实 PCIe → AXI4-Lite 读写。
硬件 RAM 自检通过间接窗口完成；新设备枚举和直接 RAM BAR 窗口的限制见下文。

## 环境与实现

| 项目 | 实测值 |
|---|---|
| 板卡 / 芯片 | AS02MC04，JTAG `xcku3p_0`，工程器件 `xcku3p-ffvb676-2-e` |
| Vivado / IP | Vivado 2025.2，XDMA 4.2 |
| FPGA PCIe 实现 | 芯片内置 `PCIE40E4_X0Y0` + GTY；配置 Gen3 x8 |
| 时钟 | PCIe REFCLK 100 MHz，用户 AXI 250 MHz |
| 实测虚拟机 BDF | `0000:13:00.0`，用户确认的直通目标 |
| JTAG | FT232H `0403:6014` |
| 用户 RAM | 一个 RAMB36E2，1024 × 32 位，直接/间接窗口访问同一存储 |
| 最终综合 | 0 errors、0 critical warnings、0 warnings |
| 最终实现 | bitstream 生成成功；0 errors、0 critical warnings |
| 布线后时序 | WNS `+0.344 ns`、TNS `0`；WHS `+0.010 ns`、THS `0` |
| 时序覆盖 | `no_clock=0`，未约束路径表为空，全部指定时序约束满足 |
| 实现检查脚本 | `IMPLEMENTATION_PASS setup_ns=0.344 hold_ns=0.010` |

bitstream：`build/pcie_axi/pcie_axi.runs/impl_1/pcie_axi_top.bit`。
SHA256：

```text
396bc9e1d41f64a6bee73233cab1edb8c9cfa4432fcd9eaf31dffc769ff67969
```

完整时序、DRC、资源报告分别位于 `build/reports/timing_summary.rpt`、`drc.rpt`、
`utilization.rpt`，构建日志位于 `build/pcie_axi/pcie_axi.runs/`。
这些生成文件留在本地 `build/`，不加入源码仓库。

实现日志中保留两项非 critical 告警：IP 自带 XDC 的 `TIMING-54` waiver 对象为空，
以及无实际活动率输入时的功耗估计告警 `Power 33-332`。
DRC 的 BRAM write-first 碰撞 advisory 涉及 IP/存储器；本例不承诺同地址并发读写结果。
这些告警没有被降级或屏蔽。

## 实际执行的验证

1. 通过 ROSS MCP 配置 XDMA，完成综合、布局布线和 bitstream 生成。
2. 在独立目录 `build/reproduce` 从 `create_project.tcl` 重建工程并生成 IP；
   与构建工程的 XCI `component_parameters` 比较，差异为 `{}`。
3. `python3 examples/pcie_axi/sim/run.py` 完成 XSim 自检：
   AW/W 分别先到、WSTRB、读写背压、1024 个 RAM 字、直接/间接窗口交叉验证、
   读写并发、地址解码、只读保护及复位均通过。
4. `make -C examples/pcie_axi host` 使用 `-Wall -Wextra -Werror` 编译通过。
5. 通过 `program.tcl` 下载最终 bitstream，返回 `End of startup status: HIGH`，
   随后 `refresh_hw_device` 确认设备已配置。
6. 重新扫描目标上游桥，在真实 PCIe BAR 上执行以下命令，均退出 0：

```sh
sudo ./build/bar_access 13:00.0 probe
sudo ./build/bar_access 13:00.0 legacy-selftest
```

实际输出：

```text
ID=41303450 VERSION=00010000 SCRATCH=00000000 LED=00 CYCLES=2093084317 LINK=1
PASS: scratch patterns, 5120 RAM comparisons, LED readback, version, link, counter
```

自检测试 5 种 scratch/RAM 数据模式、RAM 全部 1024 个地址、7 个 LED 寄存器位、
版本、链路状态和计数器递增；完成后写回原 scratch、LED、索引及 RAM 内容。
这里的 LED 验证为寄存器读回，没有声称观察了板上灯光。
已核实正常模式拒绝原 ID，错误的 `03:00.0` 也被身份检查拒绝，未访问该网卡 BAR。

## VMware 验证边界

SRAM 重配置、endpoint remove 和上游桥 rescan 后，虚拟 PCI 配置仍是原镜像的
`dabc:1017`，BAR0 2 KiB、BAR2 512 MiB；虚拟 PCIe capability 显示 x32，
不能据此判断物理协商宽度或速度。

新设计在生成 IP 中的配置是 `10ee:a004`、BAR0/BAR2 各 64 KiB、64 位 BAR。
实际 BAR0 读出的新签名、版本和全部 RAM 自检证明当前 MMIO 已到达新逻辑。
`legacy-selftest` 只映射 BAR0 前 32 字节，用 `RAM_INDEX/RAM_DATA` 访问全部 RAM。

尚未在正常新枚举环境中测试：`10ee:a004` 的设备发现、直接 RAM BAR 映射、
实际协商为 Gen3 x8、DMA、MSI、吞吐率、Flash 启动。
直接与间接 RAM 地址的等价关系已通过 RTL 仿真验证。
若要补测新枚举和直接窗口，需要宿主机刷新直通设备配置或使用裸机 Linux。

## 复现说明

验证使用 ROSS Vivado MCP 2026.9.1 和 Vivado 2025.2。构建产物和原机器上的设备配置不随包分发。
[工程说明](README.md)列出了从源码重建的命令。发布版的 `program.tcl` 需要显式设置 `JTAG_SERIAL`。
原测试仅下载 FPGA SRAM，未写 Flash。自检后再次只读确认 scratch 和 LED 均恢复为零、`LINK=1`。
