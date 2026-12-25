# 初版 SRAM 平台验证记录

此处是加入 VPD 前的历史结果。当前 golden 版本见[新版验证记录](golden-validation.md)。

2026-12-25，Vivado 2025.2 与 XDMA 4.2，AS02MC04 / XCKU3P-FFVB676-2-E。
本记录仅对应 DFX 平台。基础 BAR 样例的签名、地址表和镜像均不同。

## 构建与仿真

- `bash platform/sim/run.sh` 在 XSim 中分别检查 ADD、XOR 和 SUB，包括分离 AW/W、字节写、
  用户复位、隔离、延迟就绪、128 周期超时和错误保持。另一个仿真用引脚模型检查
  250 MHz 到 62.5 MHz 的交接、CSIB 单周期脉冲、配置字位序和状态同步。
  引脚模型不模拟芯片内部配置解析器。
- `python3 platform/host/test_dfx.py` 通过 11 项离线测试，覆盖两轮往返、
  镜像和清单校验、平台身份、用户地址边界、超时、错误和模块 ID 不匹配。
- 静态区与用户分区之间共有 89 个端口位。第一个候选区域 X1Y2 包含静态 PERST# 和 LED
  引脚，触发 HDPR-6。最终采用 X2Y2。未更改板级引脚。
- 初次布线报告两条 ICAPE3 异步状态到同步器第一级的建立时间违例。按
  [AMD PG187 的 ICAP 状态定义](https://docs.amd.com/r/en-US/pg187-ultrascale-sem/Controller-Constraints)，
  PRDONE、PRERROR 和 AVAIL 经三级同步处理。只在第一级使用 4 ns 的
  `set_max_delay -datapath_only`，没有断开时钟组。测试中在已布线检查点应用该约束并
  重新检查时序，交付脚本在布局前载入同一约束，重新构建须核查本次报告。
- 基线 ADD 所有 39,864 条需布线网络均已布通。静态平台连同 ADD 共使用 18,501 个 LUT、
  22,754 个寄存器和 46 个 RAMB36，ADD 模块使用 73 个 LUT 和 64 个寄存器。

## 注意事项

DRC 提示 REQP-1853，ICAP 分频器串接 XDMA 时钟缓冲，可能引入较大偏斜。
握手与数据路径按同源时钟计时，改变分频或布局后需要重新检查。
REQP-1858 涉及 XDMA 内部 BRAM 的写优先碰撞提示。Constraints 18-5648
提示时钟区域边缘的布线资源受限，扩大动态模块时应检查拥塞。示例模块的读数据
是组合输出，不使用可选的 rd 脉冲，独立综合会有未使用端口告警。

## 布线与静态兼容性

| 用户模块 | WNS | WHS | 用户区 LUT / FF | 静态兼容性 |
|---|---:|---:|---:|---|
| ADD | +0.230 ns | +0.010 ns | 73 / 64 | 初始完整设计 |
| XOR | +0.230 ns | +0.010 ns | 49 / 64 | pr_verify -full_check 通过 |
| SUB | +0.230 ns | +0.010 ns | 73 / 64 | pr_verify -full_check 通过 |

三个配置 TNS 和 THS 均为 0，未约束内部端点和无时钟端点均为 0。
SUB 在仓库外从独立 RTL 目录运行 `build.py module`，平台输入只有 `base.dcp`、
`locked.dcp`、`shell.id` 和 `platform.json`，没有重新综合 XDMA。
重新打开锁定布线的 DCP 时出现全局缓冲器固定位置告警 Constraints 18-4434。
HDPRVerify-38 指出基线检查点本身未锁定。它是初始已布线设计，后继模块均从
`locked.dcp` 生成。两次比较均报告 Vivado 12-3253，确认静态部分兼容。

## 实板验证

通过已确认的 FT232H 和 JTAG 对 `xcku3p_0` 下载一次完整的 `add/boot.bit`，
启动状态为 HIGH。上游桥重扫后 VMware 仍显示 `13:00.0`、`dabc:1017` 和
2 KiB BAR0。使用显式的 `--allow-legacy-id` 和新平台签名验证访问路径。
平台 ID 为 `b9cf6ab5ee75d947b09b3214899cc257`，每次新建平台都会改变。
完整镜像 SHA-256 为 `5547a1135338842acaee5d872e80613396f4742f07ecec122e921dbba9c4c701`。

初次读回 ADD 后通过 BAR0 重新加载 ADD，随后执行以下命令。

```bash
sudo python3 platform/host/swap_test.py --bdf 13:00.0 --allow-legacy-id --cycles 3
```

该命令持有同一个 BAR 映射，共 6 次加载。每次传输 1,411,844 字节，
检查配置字数 352,961，状态均为 0x15（link、available、done），通过模块 ID、
零值、溢出和普通操作数的运算测试。计时范围为主机开始加载到校验模块 ID 返回，
不含文件读取、清单验证及后续算术自检。

| 轮次 | ADD → XOR | XOR → ADD |
|---|---:|---:|
| 1 | 0.4743 s | 0.4748 s |
| 2 | 0.4751 s | 0.4760 s |
| 3 | 0.4752 s | 0.4755 s |

随后在另一个保持打开的 BAR 映射上依次加载仓库外构建的 SUB、XOR、ADD。
除通用自检外，对同一组输入 11 和 6 分别读回 5、13、17，耗时依次为
0.4808、0.4827、0.4806 秒。连同首次 ADD 重载，共有 10 次成功的 PCIe 局部加载。
最后保留 ADD，两个操作数均已清零。全程仅首次完整镜像下载使用 JTAG 和重枚举，
局部加载无需重新打开设备。实测期间未写 Flash，结束后恢复 FTDI 驱动绑定及 USB 权限。

本次未验证 Flash 冷启动、Tandem/MCAP、裸机新 ID 枚举、物理协商宽度或 DMA。
虚拟机中读取的链路标志和加载后寄存器可用性无法替代物理链路分析仪的连续观测。
