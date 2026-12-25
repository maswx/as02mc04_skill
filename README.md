# AS02MC04 FPGA IP 验证平台

在 XCKU3P 上保留 PCIe、XDMA 和 ICAPE3，只编译并在线替换用户逻辑。
[Codex skill](skills/as02mc04-pcie-axi/SKILL.md) 已包含 golden、静态检查点、用户模块、主机工具和示例。
可以复制整个 `skills/as02mc04-pcie-axi` 目录单独使用，无需额外下载硬件包。

## 快速开始

从本目录运行。将 `./ip-lab` 换成目标项目中尚未创建的目录。

```bash
python3 skills/as02mc04-pcie-axi/lab.py init ./ip-lab
cd ip-lab
python3 lab.py verify
```

初始化和校验只需 Linux 与 Python 3.6+。板上已有匹配的 golden 时可直接运行 ADD、XOR、SUB 和 MUL 四个预编译模块。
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

## 使用 Codex

将 `skills/as02mc04-pcie-axi` 完整复制到 Codex 的技能目录，或让 Codex 读取仓库内的
`SKILL.md`。可以这样开始。

> 使用 $as02mc04-pcie-axi，把当前项目里的 RTL 接入预置 golden。先建立独立工作区，
> 根据我的参考模型生成仿真和主机测试，完成局部编译并检查时序。

## 文件与验证范围

- [实板记录](skills/as02mc04-pcie-axi/platform/golden-validation.md)列出平台版本、时序和验证边界。
- [产品信息与 Flash](skills/as02mc04-pcie-axi/platform/golden.md)说明 masw VPD、备份、烧录和重载。
  产品序列号为示例值。未启用 Tandem PCIe，也未验证冷启动时 BIOS 的枚举时序。
- [构建文件清单](skills/as02mc04-pcie-axi/assets/golden/SHA256SUMS)用于检查内置文件。
  Vivado DCP 原件包含构建路径和主机名，复用无需访问原路径。包内没有原板 Flash 备份或 JTAG 日志。
- 保留[项目许可证](skills/as02mc04-pcie-axi/LICENSE)和[板卡文件许可证](skills/as02mc04-pcie-axi/as02mc04/1.0/LICENSE)。
  AMD 工具及 IP 的使用和分发条件请参照相应许可。
